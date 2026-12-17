# Local LiteLLM gateway

NixOS installs LiteLLM from nixpkgs and manages its configuration and user unit through William's Home Manager configuration.
The `litellm.service` systemd user unit follows `graphical-session.target`, not the lingering user manager.
It listens only on `127.0.0.1:4000` and requires both credential files before it starts.

## First-time setup

Apply the NixOS configuration with `sudo nixos-rebuild switch --flake .#oxygen` from the repository root on oxygen (use `.#phosphorus` on phosphorus).
Enable device-code login in ChatGPT security settings (or ask your workspace admin).
Run these commands in a terminal and follow the ChatGPT browser sign-in prompt:

```bash
litellm-set-openrouter-key
litellm-chatgpt-login
systemctl --user start litellm.service
curl -fsS http://127.0.0.1:4000/health/liveliness
```

Set your client's OpenAI-compatible base URL to `http://127.0.0.1:4000/v1`, model to `default`, and API key to the value of `LITELLM_MASTER_KEY` in `~/.config/litellm/credentials.env`.
Keep that file and `chatgpt/auth.json` private and out of git.
Restart the service after rotating the OpenRouter key.
Edit `litellm/config.yaml` in the repository and rebuild to change the managed configuration.

## Routing and privacy limits

Select a model alias in your client without rebuilding or restarting LiteLLM:

| Alias | Route | Reasoning effort |
| --- | --- | --- |
| `default` | GPT-6.2 Sol via ChatGPT Codex OAuth, then paid DeepSeek V4.1 Flash 1214 on OpenRouter | `low` configured for both routes |
| `chatgpt-gpt-6.2-sol-<effort>` | GPT-6.2 Sol via ChatGPT Codex OAuth, no paid fallback | `low`, `medium`, `high`, `xhigh`, `max`, `ultra` |
| `chatgpt-gpt-6.2-astra-<effort>` | GPT-6.2 Astra via ChatGPT Codex OAuth, no paid fallback | `low`, `medium`, `high`, `xhigh`, `max`, `ultra` |
| `chatgpt-gpt-6.3-astra-<effort>` | GPT-6.3 Astra via ChatGPT Codex OAuth, no paid fallback | `low`, `medium`, `high`, `xhigh`, `max`, `ultra`, `persistent` |
| `openrouter-deepseek-v4.1-flash-1214-<effort>` | Paid DeepSeek V4.1 Flash 1214 on OpenRouter | `none`, `low`, `high`, `max` |


Group names follow `<provider>-<model>-<effort>`.
Each effort a model publishes is its own group, so a run names an exact model and effort rather than relying on defaults.
The effort list per model comes from the Codex App Server `model/list` response, which reports `supportedReasoningEfforts` and `defaultReasoningEffort`; Sol and Astra both default to `low`.
`max` and `ultra` are distinct tiers, so both are configured.
DeepSeek publishes no `medium` effort, so it has no medium group.
`default` is the only group with a fallback.

In Pi, use `/model` and `/thinking` (`off` sends `none` on the DeepSeek route).
In Hermes, use `/model` and `/reasoning`.
`default` falls back to `openrouter-deepseek-v4.1-flash-1214-low` on eligible failures, not just quota exhaustion.
A rate-limited deployment goes into cooldown; the configured interval is five minutes, not a prediction of the subscription's usage reset.
OpenRouter spending is not capped by this service; set a limit on that key in OpenRouter.
If your plan does not support the configured ChatGPT model, change the `chatgpt/` model in `config.yaml`.

The default-on pre-call guardrails apply the built-in regex filter, Gitleaks' default secret rules, and Presidio's English PII recognizers to extracted request text.
All scanning is local: Gitleaks findings stay in memory, and the digest-pinned Presidio analyzer and anonymizer run in rootless Podman on `127.0.0.1:15002` and `127.0.0.1:15001` respectively.
Podman downloads the images on first use; requests that encounter scanner errors receive HTTP 503 rather than being forwarded unscanned.

Presidio masks PII with request-scoped placeholders such as `<PERSON_1>` and `<EMAIL_ADDRESS_2>`.
LiteLLM restores exact placeholders echoed in the response, including streamed text on `/v1/chat/completions` and `/v1/responses`.
If the model omits or changes a placeholder, the original is not restored.
Gitleaks uses numbered placeholders such as `<SECRET_1>` and `<SECRET_2>`, restarting at 1 for each request.
Gitleaks and regex detections run before Presidio and remain irreversible.
The gateway sends a local desktop notification after a successful scan that masks something.
The notification groups counts by detector and type: Gitleaks rule ID, LiteLLM regex label, or Presidio entity type.
It never includes the matched values or prompt text.
Notifications are limited to one per 10 seconds; suppressed notifications are not queued.
Names and other PII can still be missed, as can unlabeled passwords, files, images, and payload fields the proxy does not extract.
Do not send real secrets or use the gateway as a privacy boundary for untrusted clients.

```bash
systemctl --user status litellm.service
journalctl --user -u litellm.service -u 'litellm-presidio*' -n 40 --no-pager
```
