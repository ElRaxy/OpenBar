#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Which agents tonight's check installs (#407): the matrix of level 2 and 3.

    python3 plan.py [--agents a,b] >> "$GITHUB_OUTPUT"

Prints `matrix=<JSON list of ids>`, `any=true|false` and `agents=<the ids
asked for, checked>`. An id that isn't in the registry stops the run, so a
typo in a hand-started run doesn't pass as "nothing to check".
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

REGISTRY = Path(__file__).resolve().parents[2] / "docs" / "agent-compat.json"


def plan(registry: dict, asked: str) -> tuple[list[str], list[str]]:
    """(the ids asked for, the ones of them CI installs)."""
    known = [a["id"] for a in registry["agents"]]
    wanted = [a.strip() for a in asked.split(",") if a.strip()]
    unknown = [a for a in wanted if a not in known]
    if unknown:
        raise SystemExit(f"unknown agent(s): {', '.join(unknown)}; known: {', '.join(known)}")
    chosen = wanted or known
    matrix = [a["id"] for a in registry["agents"] if a["id"] in chosen and a.get("level", 1) >= 2]
    return chosen, matrix


def check_break(registry: dict, wanted: str, turns) -> None:
    """Stops the run when the setup to break can't show a failure: a renamed
    hook event shows only in an agent's turn, a missing API name only where
    the plugin's names are checked."""
    if not wanted.strip():
        return
    agent_id, _, how = wanted.strip().partition(":")
    agent = next((a for a in registry["agents"] if a["id"] == agent_id), None)
    if agent is None or agent.get("level", 1) < 2:
        raise SystemExit(f"break: {agent_id!r} is not an agent the check installs")
    if how == "hook-event" and agent_id not in turns:
        raise SystemExit(f"break: {agent_id} runs no turn, so a renamed event would go unseen; "
                         f"pick one of {', '.join(sorted(turns))}")
    if how == "plugin-api" and not agent.get("plugin"):
        raise SystemExit(f"break: {agent_id} has no plugin names to check")
    if how not in ("hook-event", "plugin-api"):
        raise SystemExit(f"break: {how!r} is not hook-event or plugin-api")


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--agents", default="")
    parser.add_argument("--break", dest="breaks", default="")
    parser.add_argument("--registry", default=str(REGISTRY))
    args = parser.parse_args(argv)
    registry = json.loads(Path(args.registry).read_text(encoding="utf-8"))
    chosen, matrix = plan(registry, args.agents)
    if args.breaks.strip():
        import check  # the turns live there; it is only needed to check a break
        check_break(registry, args.breaks, check.PROFILES)
        if args.breaks.split(":")[0].strip() not in matrix:
            raise SystemExit(f"break: {args.breaks.split(':')[0]} is not among the agents checked in this run")
    print(f"agents={','.join(chosen)}")
    print(f"matrix={json.dumps(matrix)}")
    print(f"any={'true' if matrix else 'false'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
