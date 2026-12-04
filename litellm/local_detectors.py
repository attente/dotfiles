"""Local Gitleaks scanning and request-wide Presidio placeholders."""

import asyncio
import hashlib
import html
import unicodedata
from functools import lru_cache
from pathlib import Path
import json
import os
import re
import subprocess
from collections import Counter
from itertools import count
from time import monotonic

from fastapi import HTTPException
from litellm.integrations.custom_guardrail import CustomGuardrail
from litellm.litellm_core_utils.core_helpers import get_metadata_variable_name_from_kwargs
from litellm.proxy.guardrails.guardrail_hooks.presidio import _OPTIONAL_PresidioPIIMasking


@lru_cache(maxsize=1)
def bip39_words():
    words = Path(__file__).with_name("bip39-english.txt").read_text(encoding="ascii").splitlines()
    if len(words) != 2048 or len(set(words)) != 2048:
        raise ValueError("Invalid BIP-39 wordlist")
    return {word: index for index, word in enumerate(words)}


def contains_bip39(text, words):
    normalized = unicodedata.normalize("NFKD", text).lower()
    run = []
    end = 0
    for match in re.finditer(r"\b[a-z]+\b", normalized):
        if not normalized[end:match.start()].isspace():
            run.clear()
        end = match.end()
        index = words.get(match.group())
        if index is None:
            run.clear()
            continue
        run.append(index)
        if len(run) > 24:
            del run[0]
        for length in (12, 15, 18, 21, 24):
            if len(run) < length:
                break
            packed = 0
            for value in run[-length:]:
                packed = (packed << 11) | value
            checksum_bits = length // 3
            entropy = (packed >> checksum_bits).to_bytes(length * 4 // 3, "big")
            checksum = hashlib.sha256(entropy).digest()[0] >> (8 - checksum_bits)
            if packed & ((1 << checksum_bits) - 1) == checksum:
                return True
    return False


def mask_secrets(text, secret_ids, masked_counts):
    result = subprocess.run(
        [
            os.environ["GITLEAKS_BIN"], "stdin", "--no-banner", "--log-level", "error",
            "--report-format", "json", "--report-path", "/dev/stdout", "--exit-code", "10",
        ],
        input=text.encode("utf-8"), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        env={}, cwd="/", timeout=10, check=False,
    )
    if result.returncode not in (0, 10):
        raise ValueError("Gitleaks failed")
    findings = json.loads(result.stdout)
    if not isinstance(findings, list) or bool(findings) != (result.returncode == 10):
        raise ValueError("Invalid Gitleaks report")
    secrets = {(finding["Secret"], finding["RuleID"]) for finding in findings}
    if any(not secret or secret not in text for secret, _ in secrets):
        raise ValueError("Gitleaks finding does not match input")

    spans = []
    for secret, rule in secrets:
        start = text.find(secret)
        while start != -1:
            spans.append((start, start + len(secret), rule))
            start = text.find(secret, start + 1)

    def replacement(_start, _end, rule):
        masked_counts[rule] += 1
        return f"<SECRET_{next(secret_ids)}>"

    return replace_spans(text, merge_spans(spans), replacement)


def merge_spans(spans):
    merged = []
    for start, end, label in sorted(spans, key=lambda span: (span[0], -span[1], span[2])):
        if merged and start < merged[-1][1]:
            prev_start, prev_end, prev_label = merged[-1]
            merged[-1] = (prev_start, max(end, prev_end), prev_label)
        else:
            merged.append((start, end, label))
    return merged


def replace_spans(text, spans, replacement):
    parts = []
    cursor = 0
    for start, end, label in spans:
        parts.extend((text[cursor:start], replacement(start, end, label)))
        cursor = end
    parts.append(text[cursor:])
    return "".join(parts)


_last_notification = float("-inf")


def redacted_sentences(texts, markers, has_secrets):
    patterns = [re.escape(marker) for marker in markers]
    if has_secrets:
        patterns.append(r"<SECRET_[0-9]+>")
    if not patterns:
        return []
    mask = re.compile("|".join(patterns))
    previews = []
    for text in texts:
        for sentence in re.split(r"(?<=[.!?])[^\S\n]+|\n+", text):
            if mask.search(sentence):
                if len(previews) == 6:
                    return previews + ["(More affected sentences omitted.)"]
                preview = sentence.strip()
                previews.append(html.escape(preview[:240] + ("..." if len(preview) > 240 else "")))
    return previews


def redaction_notice(request_data, texts):
    global _last_notification
    metadata_key = get_metadata_variable_name_from_kwargs(request_data)
    metadata = request_data.get(metadata_key) or {}
    buckets = {"gitleaks": Counter(), "local-redaction": Counter()}
    for entry in metadata.get("standard_logging_guardrail_information", []):
        name = entry.get("guardrail_name")
        if name in buckets:
            buckets[name].update(entry.get("masked_entity_count") or {})
    pii_tokens = (request_data.get("metadata") or {}).get("pii_tokens", {})
    pii_counts = Counter(token[1:-1].rsplit("_", 1)[0] for token in pii_tokens)
    lines = []
    for label, counts in (
        ("Gitleaks", buckets["gitleaks"]),
        ("LiteLLM", buckets["local-redaction"]),
        ("Presidio", pii_counts),
    ):
        summary = ", ".join(f"{kind}: {total}" for kind, total in sorted(counts.items()) if total > 0)
        if summary:
            lines.append(f"{label}: {summary}")
    if not lines or monotonic() - _last_notification < 10:
        return None
    _last_notification = monotonic()
    markers = set(pii_tokens)
    markers.update(f"<{kind.upper()}>" for kind, total in buckets["local-redaction"].items() if total > 0)
    previews = redacted_sentences(texts, markers, bool(buckets["gitleaks"]))
    if previews:
        lines.extend(["", *(f"- {preview}" for preview in previews)])
    return "\n".join(lines)


def send_notification(message):
    subprocess.run(
        [os.environ["NOTIFY_SEND_BIN"], "--app-name=LiteLLM", "LiteLLM redaction", message],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        timeout=2, check=False,
    )


class Gitleaks(CustomGuardrail):
    async def apply_guardrail(self, inputs, request_data, input_type, logging_obj=None):
        try:
            words = bip39_words()
            blocked = any(contains_bip39(text, words) for text in inputs.get("texts", []))
        except Exception:
            raise HTTPException(503, "Local BIP-39 scan failed; request not forwarded") from None
        if blocked:
            message = "Possible BIP-39 recovery phrase; request not forwarded"
            try:
                await asyncio.to_thread(send_notification, message)
            except Exception:
                pass
            raise HTTPException(400, message)
        try:
            secret_ids = count(1)
            masked_counts = Counter()
            texts = [
                await asyncio.to_thread(mask_secrets, text, secret_ids, masked_counts) if text.strip() else text
                for text in inputs.get("texts", [])
            ]
        except Exception:
            # Do not attach subprocess reports or raw request text.
            raise HTTPException(503, "Local secret scan failed; request not forwarded") from None
        self.add_standard_logging_guardrail_information_to_request_data(
            guardrail_json_response={}, request_data=request_data, guardrail_status="success",
            masked_entity_count=dict(masked_counts), guardrail_provider="gitleaks",
        )
        return {**inputs, "texts": texts}


_DURATION = re.compile(
    r"(?:[0-9]+(?:\.[0-9]+)?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)"
    r"[ -]+(?:milliseconds?|seconds?|minutes?|hours?|days?|weeks?|months?|years?)",
    re.IGNORECASE,
)
_DURATION_BEFORE = re.compile(r"\b(?:in|within)\s+$", re.IGNORECASE)
_DURATION_AFTER = re.compile(r"\s+(?:ago|later|before|after|from\s+now)\b", re.IGNORECASE)


class ReversiblePresidio(_OPTIONAL_PresidioPIIMasking):
    async def async_post_call_streaming_iterator_hook(self, user_api_key_dict, response, request_data):
        tokens = (request_data.get("metadata") or {}).get("pii_tokens", {})

        async def restore_responses_events():
            # Responses sends text in separate delta events. Hold only a suffix
            # that could be the start of a placeholder, keyed by content part.
            pending = {}
            async for chunk in response:
                kind = getattr(chunk, "type", None)
                if kind == "response.output_text.delta" and tokens:
                    key = (chunk.item_id, chunk.output_index, chunk.content_index)
                    previous = pending.pop(key, None)
                    text = (previous.delta if previous else "") + chunk.delta
                    suffix = self._partial_token_suffix(text, tokens)
                    if suffix:
                        if previous is None:
                            pending[key] = chunk
                        else:
                            pending[key] = chunk.model_copy(update={"delta": suffix})
                            previous.delta = self._unmask_pii_text(text[:-len(suffix)], tokens)
                            yield previous
                        continue
                    chunk.delta = self._unmask_pii_text(text, tokens)
                elif kind in ("response.output_text.done", "response.completed"):
                    if kind == "response.output_text.done":
                        key = (chunk.item_id, chunk.output_index, chunk.content_index)
                        leftover = pending.pop(key, None)
                        if leftover:
                            leftover.delta = self._unmask_pii_text(leftover.delta, tokens)
                            yield leftover
                        chunk.text = self._unmask_pii_text(chunk.text, tokens)
                    else:
                        for leftover in pending.values():
                            leftover.delta = self._unmask_pii_text(leftover.delta, tokens)
                            yield leftover
                        pending.clear()
                yield chunk
            for leftover in pending.values():
                leftover.delta = self._unmask_pii_text(leftover.delta, tokens)
                yield leftover

        async for chunk in super().async_post_call_streaming_iterator_hook(
            user_api_key_dict, restore_responses_events(), request_data
        ):
            yield chunk

    @staticmethod
    def _partial_token_suffix(text, tokens):
        start = text.rfind("<")
        if start != -1:
            suffix = text[start:]
            if any(len(suffix) < len(token) and token.startswith(suffix) for token in tokens):
                return suffix
        return ""

    @staticmethod
    def _unmask_pii_text(text, pii_tokens):
        # Restore complete tokens only, in one pass (never reprocess an original).
        if not pii_tokens:
            return text
        return re.sub("|".join(map(re.escape, pii_tokens)), lambda match: pii_tokens[match[0]], text)

    async def apply_guardrail(self, inputs, request_data, input_type, logging_obj=None):
        # LiteLLM dispatches to the generic text hooks only when the concrete
        # class defines this method; the older native hook only masks messages.
        try:
            if input_type == "request":
                metadata = request_data.get("metadata")
                if isinstance(metadata, dict):
                    metadata.pop("pii_tokens", None)
            result = await super().apply_guardrail(inputs, request_data, input_type, logging_obj)
        except Exception:
            raise HTTPException(503, "Local PII scan failed; request not forwarded") from None
        if input_type == "request":
            try:
                message = redaction_notice(request_data, result.get("texts", []))
                if message:
                    await asyncio.to_thread(send_notification, message)
            except Exception:
                # Desktop notification failures must not interrupt the request.
                pass
        return result

    def _finalize_presidio_anonymize_numbered_tokens(
        self, text, analyze_results, request_data, masked_entity_count
    ):
        # LiteLLM 1.102 numbers each text independently, overwriting the
        # mappings for earlier messages. Allocate IDs across the whole request.
        if request_data is None:
            raise ValueError("Presidio requires request data for reversible masking")
        if not isinstance(request_data.get("metadata"), dict):
            request_data["metadata"] = {}
        tokens = request_data["metadata"].setdefault("pii_tokens", {})
        spans = merge_spans([
            (start, end, label)
            for item in analyze_results
            for start, end, label in [(item["start"], item["end"], item["entity_type"])]
            # Relative dates may be split so that the cue is outside the hit.
            if not (
                label == "DATE_TIME"
                and _DURATION.fullmatch(text[start:end])
                and not _DURATION_BEFORE.search(text[:start])
                and not _DURATION_AFTER.match(text, end)
            )
        ])

        def replacement(start, end, label):
            token = f"<{label}_{len(tokens) + 1}>"
            tokens[token] = text[start:end]
            masked_entity_count[label] = masked_entity_count.get(label, 0) + 1
            return token

        return replace_spans(text, spans, replacement)
