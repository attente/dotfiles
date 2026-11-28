#!/usr/bin/env python3
"""Adopt the Nix-built pinned tools as PM's install of record.

The hermes-agent Nix package builds every pm/lock.json tool and puts it on
PATH, but it never records pm's facts entry, so `hermes` prints
"install out of sync" on every dispatch (upstream issue #160249). This links
each Nix build into pm's store under the entry name pm would use and records
its fact with the lockfile's identity, so pm's drift check tells the truth.

Called from home.activation with one argument: a JSON payload of rows, each
{"name", "entry", "drv", "fact"}. Idempotent; leaves other facts untouched.
"""
import json
import os
import sys
from pathlib import Path

STORE = Path.home() / ".hermes" / "tools"
FACTS = STORE / "facts.json"


def main(payload: list[dict]) -> int:
    STORE.mkdir(parents=True, exist_ok=True)
    facts = {"schema": 1, "packages": {}}
    if FACTS.is_file():
        facts = json.loads(FACTS.read_text())
    before = json.dumps(facts, sort_keys=True)

    for row in payload:
        link = STORE / row["entry"]
        target = Path(row["drv"]).resolve()
        if not (link.is_symlink() and link.resolve() == target):
            if link.is_symlink() or link.exists():
                link.unlink()
            link.symlink_to(row["drv"])
        facts.setdefault("packages", {})[row["name"]] = row["fact"]

    if json.dumps(facts, sort_keys=True) != before:
        tmp = FACTS.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(facts, indent=2, sort_keys=True) + "\n")
        os.replace(tmp, FACTS)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(json.loads(sys.argv[1])))
