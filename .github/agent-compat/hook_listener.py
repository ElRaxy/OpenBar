#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Stands in for the island on its hook socket (#407).

Openbar's hooks (`openbar --hook ...`) hand every event to the island's Unix
socket and print what the island answers. This listener takes the island's
place in a throwaway HOME: it records each event in order and answers a
permission request with Allow or Deny in the form the island sends (the Rust
tests in hooks/agent_compat.rs keep answers.json equal to the island's own).
"""
from __future__ import annotations

import json
import os
import socket
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ANSWERS = json.loads((HERE / "answers.json").read_text(encoding="utf-8"))
MAX_MESSAGE = 4 * 1024 * 1024


def complete(buf: bytes) -> bool:
    """One whole JSON object, as the island reads it (transport::is_complete)."""
    text = buf.rstrip()
    if not text.endswith(b"}"):
        return False
    try:
        json.loads(text)
    except ValueError:
        return False
    return True


def event_name(payload: dict) -> str:
    """The hook's event: Claude Code's own field, or the island's envelope's."""
    if "openbar" in payload:
        return str(payload.get("hook") or (payload.get("event") or {}).get("kind") or "")
    return str(payload.get("hook_event_name") or "")


def agent_of(payload: dict) -> str:
    return str(payload.get("openbar") or "claude")


def is_permission(payload: dict) -> bool:
    """A hook's permission request, or a plugin's (OpenCode and its forks)."""
    return event_name(payload) in ("PermissionRequest", "permission")


def answer(payload: dict, decision: str) -> bytes | None:
    """What the island sends back for a permission request, or None."""
    if not is_permission(payload):
        return None
    forms = ANSWERS.get(agent_of(payload))
    if not forms or decision not in forms:
        return None
    return json.dumps(forms[decision], separators=(",", ":"), sort_keys=True).encode()


class Listener:
    """Listens on `path` until stopped; `decision` is "allow", "deny" or "none"."""

    def __init__(self, path: str | os.PathLike, decision: str = "allow"):
        self.path = str(path)
        self.decision = decision
        self.events: list[dict] = []
        self.lock = threading.Lock()
        self.sock: socket.socket | None = None
        self.thread: threading.Thread | None = None

    def start(self) -> "Listener":
        folder = os.path.dirname(self.path)
        os.makedirs(folder, mode=0o700, exist_ok=True)
        os.chmod(folder, 0o700)
        try:
            os.unlink(self.path)
        except FileNotFoundError:
            pass
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.bind(self.path)
        os.chmod(self.path, 0o600)
        self.sock.listen(64)
        self.thread = threading.Thread(target=self._accept, daemon=True)
        self.thread.start()
        return self

    def stop(self):
        if self.sock:
            try:
                self.sock.close()
            finally:
                self.sock = None
        try:
            os.unlink(self.path)
        except FileNotFoundError:
            pass

    def __enter__(self):
        return self.start()

    def __exit__(self, *_):
        self.stop()

    def _accept(self):
        while self.sock:
            try:
                conn, _ = self.sock.accept()
            except OSError:
                return
            threading.Thread(target=self._serve, args=(conn,), daemon=True).start()

    def _serve(self, conn: socket.socket):
        with conn:
            conn.settimeout(10)
            buf = b""
            try:
                while not complete(buf) and len(buf) <= MAX_MESSAGE:
                    chunk = conn.recv(65536)
                    if not chunk:
                        break
                    buf += chunk
            except OSError:
                return
            if not complete(buf):
                return
            payload = json.loads(buf)
            with self.lock:
                self.events.append({"at": time.time(), "event": event_name(payload),
                                    "agent": agent_of(payload), "payload": payload})
            reply = answer(payload, self.decision)
            if reply:
                try:
                    conn.sendall(reply)
                except OSError:
                    pass

    def names(self) -> list[str]:
        with self.lock:
            return [e["event"] for e in self.events]

    def dump(self, file: str | os.PathLike):
        with self.lock, open(file, "w", encoding="utf-8") as f:
            for e in self.events:
                f.write(json.dumps(e) + "\n")


def in_order(names: list[str], expected: list[str | tuple[str, ...]]) -> str | None:
    """None when `expected` appears in `names` in that order (others may come
    between); otherwise the first one missing. A tuple in `expected` is a group
    heard in any order among themselves, all before what follows it: events sent
    on their own connections in the same moment can land either way round."""
    at = 0
    for want in expected:
        group = want if isinstance(want, tuple) else (want,)
        end = at
        for name in group:
            try:
                end = max(end, names.index(name, at) + 1)
            except ValueError:
                return name
        at = end
    return None
