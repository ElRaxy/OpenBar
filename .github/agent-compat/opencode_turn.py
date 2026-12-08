#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""One OpenCode 2 turn through its background server, for the nightly check (#424).

`opencode run` turns down every permission itself, so the island never gets
to answer one. Through the server the request stays open the way it does in
OpenCode's terminal UI and app, and Openbar's plugin can answer it with the
island's Allow or Deny. This starts the server in the throwaway HOME, makes a
session in the current folder, sends the prompt, waits for the turn to end,
and stops the server.

    python3 opencode_turn.py "Write openbar-compat.txt" [--timeout 180]
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time


def api(*args: str, timeout: int = 60) -> dict:
    """One call to the running server; its `data`, or {} when it says nothing."""
    done = subprocess.run(["opencode", "api", *args], capture_output=True, text=True, timeout=timeout,
                          stdin=subprocess.DEVNULL)
    if done.returncode != 0:
        raise RuntimeError(f"`opencode api {' '.join(args)}` exited with {done.returncode}: {done.stdout}{done.stderr}")
    try:
        return json.loads(done.stdout).get("data") or {}
    except ValueError:
        return {}


def ended(session: dict, since: float) -> bool:
    """Whether the session's turn, begun after `since` (ms), is over."""
    when = session.get("time") or {}
    return bool(session.get("outcome")) and (when.get("idle") or 0) >= max(when.get("busy") or 0, since)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("prompt")
    parser.add_argument("--timeout", type=float, default=180)
    args = parser.parse_args(argv)
    started = subprocess.run(["opencode", "service", "start"], capture_output=True, text=True, timeout=120,
                             stdin=subprocess.DEVNULL)
    print(started.stdout + started.stderr, end="", flush=True)
    if started.returncode != 0:
        return started.returncode
    try:
        session = api("session.create", "-d", json.dumps({"location": {"directory": os.getcwd()}}))["id"]
        since = time.time() * 1000
        api("session.prompt", "--param", f"sessionID={session}", "-d", json.dumps({"text": args.prompt}))
        deadline = time.time() + args.timeout
        while time.time() < deadline:
            time.sleep(0.5)
            state = api("session.get", "--param", f"sessionID={session}")
            if ended(state, since):
                print(f"session {session}: {state.get('outcome')}", flush=True)
                return 0
        print(f"session {session}: the turn didn't end in {args.timeout:.0f} s", flush=True)
        return 1
    finally:
        # The plugin's last events go out as the server lets go of it.
        subprocess.run(["opencode", "service", "stop"], capture_output=True, timeout=60, stdin=subprocess.DEVNULL)


if __name__ == "__main__":
    sys.exit(main())
