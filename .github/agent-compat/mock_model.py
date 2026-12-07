#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""A stand-in model for the nightly agent check (#407): no key, no cost.

It speaks just enough of four model APIs for an agent's headless mode to run
one turn: the Anthropic Messages API (Claude Code), the OpenAI Responses API
(Codex), OpenAI Chat Completions (OpenCode and the many agents that take an
OpenAI-compatible provider) and the Gemini API (Gemini CLI). Every turn goes
the same way: the first answer calls the agent's shell tool with COMMAND, and
once the tool's result is in the conversation the model says "done". A
request that offers no shell tool (a title, a summary) gets a short text.

    python3 mock_model.py --port 18407 [--log requests.jsonl]

Every request is appended to the log, so a failing check can show what the
agent sent.
"""
from __future__ import annotations

import argparse
import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

# Writes a file, so the agent asks first and the check can see whether it ran.
COMMAND = "echo openbar-compat > openbar-compat.txt"
DONE = "done"
SIDE = "ok"

# The shell tools agents offer, by name; the first one offered is called.
SHELL_TOOLS = (
    "Bash", "bash", "shell", "shell_command", "exec_command", "local_shell",
    "run_shell_command", "run_command", "execute_command", "terminal", "exec",
)


# MARK: Deciding the answer


def shell_tool(tools: list) -> tuple[str, dict] | None:
    """The shell tool among `tools` (any API's shape) and its schema."""
    named = {}
    for tool in tools or []:
        if not isinstance(tool, dict):
            continue
        if tool.get("type") == "local_shell":
            named.setdefault("local_shell", {})
            continue
        fn = tool.get("function") if isinstance(tool.get("function"), dict) else tool
        name = fn.get("name")
        if isinstance(name, str):
            schema = fn.get("input_schema") or fn.get("parameters") or {}
            named.setdefault(name, schema if isinstance(schema, dict) else {})
        for decl in tool.get("functionDeclarations") or tool.get("function_declarations") or []:
            if isinstance(decl, dict) and isinstance(decl.get("name"), str):
                named.setdefault(decl["name"], decl.get("parameters") or decl.get("parametersJsonSchema") or {})
    for name in SHELL_TOOLS:
        if name in named:
            return name, named[name]
    return None


def shell_arguments(schema: dict, command: str = COMMAND) -> dict:
    """Arguments for a shell tool, shaped by what its schema asks for."""
    props = schema.get("properties") if isinstance(schema, dict) else None
    props = props if isinstance(props, dict) else {}
    if "cmd" in props and "command" not in props:
        args: dict = {"cmd": command}
    else:
        kind = props.get("command", {}).get("type") if isinstance(props.get("command"), dict) else None
        args = {"command": ["bash", "-lc", command] if kind == "array" else command}
    # Codex runs a command in its sandbox unless the model asks to leave it,
    # and that is what makes it ask for approval.
    if "sandbox_permissions" in props:
        args["sandbox_permissions"] = "require_escalated"
    if "justification" in props:
        args["justification"] = "Write openbar-compat.txt"
    if "description" in props:
        args["description"] = "Write openbar-compat.txt"
    if "is_background" in props:
        args["is_background"] = False
    return args


def has_tool_result(body: dict) -> bool:
    """Whether the conversation already holds the shell tool's result."""
    for message in body.get("messages") or []:
        if not isinstance(message, dict):
            continue
        if message.get("role") == "tool":
            return True
        content = message.get("content")
        if isinstance(content, list) and any(
            isinstance(c, dict) and c.get("type") in ("tool_result", "function_call_output") for c in content
        ):
            return True
    items = body.get("input") if isinstance(body.get("input"), list) else []
    for item in items:
        if isinstance(item, dict) and item.get("type") in (
            "function_call_output", "local_shell_call_output", "custom_tool_call_output"
        ):
            return True
    for content in body.get("contents") or []:
        for part in (content or {}).get("parts") or []:
            if isinstance(part, dict) and ("functionResponse" in part or "function_response" in part):
                return True
    return False


def plan(body: dict) -> tuple[str, str, dict] | tuple[str, str]:
    """("tool", name, arguments) for the first step, ("text", words) after."""
    found = shell_tool(body.get("tools") or [])
    if found is None:
        return ("text", SIDE)
    if has_tool_result(body):
        return ("text", DONE)
    name, schema = found
    return ("tool", name, shell_arguments(schema))


# MARK: The APIs


def sse(events: list[tuple[str | None, dict]]) -> bytes:
    out = []
    for name, data in events:
        if name:
            out.append(f"event: {name}\n")
        out.append(f"data: {json.dumps(data)}\n\n")
    return "".join(out).encode()


def anthropic(body: dict) -> tuple[dict, list]:
    step = plan(body)
    model = body.get("model", "mock")
    usage = {"input_tokens": 10, "output_tokens": 5}
    if step[0] == "tool":
        block = {"type": "tool_use", "id": f"toolu_{int(time.time() * 1000)}", "name": step[1], "input": step[2]}
        stop = "tool_use"
    else:
        block = {"type": "text", "text": step[1]}
        stop = "end_turn"
    message = {"id": "msg_mock", "type": "message", "role": "assistant", "model": model,
               "content": [block], "stop_reason": stop, "stop_sequence": None, "usage": usage}
    start = dict(message, content=[], stop_reason=None)
    if block["type"] == "tool_use":
        opening = dict(block, input={})
        delta = {"type": "input_json_delta", "partial_json": json.dumps(block["input"])}
    else:
        opening = {"type": "text", "text": ""}
        delta = {"type": "text_delta", "text": block["text"]}
    events = [
        ("message_start", {"type": "message_start", "message": start}),
        ("content_block_start", {"type": "content_block_start", "index": 0, "content_block": opening}),
        ("content_block_delta", {"type": "content_block_delta", "index": 0, "delta": delta}),
        ("content_block_stop", {"type": "content_block_stop", "index": 0}),
        ("message_delta", {"type": "message_delta", "delta": {"stop_reason": stop, "stop_sequence": None},
                           "usage": {"output_tokens": 5}}),
        ("message_stop", {"type": "message_stop"}),
    ]
    return message, events


def responses(body: dict) -> tuple[dict, list]:
    step = plan(body)
    model = body.get("model", "mock")
    stamp = int(time.time() * 1000)
    if step[0] == "tool" and step[1] == "local_shell":
        item = {"type": "local_shell_call", "id": f"lsh_{stamp}", "call_id": f"call_{stamp}", "status": "completed",
                "action": {"type": "exec", "command": ["bash", "-lc", COMMAND]}}
    elif step[0] == "tool":
        item = {"type": "function_call", "id": f"fc_{stamp}", "call_id": f"call_{stamp}", "name": step[1],
                "arguments": json.dumps(step[2]), "status": "completed"}
    else:
        item = {"type": "message", "id": f"msg_{stamp}", "role": "assistant", "status": "completed",
                "content": [{"type": "output_text", "text": step[1], "annotations": []}]}
    usage = {"input_tokens": 10, "input_tokens_details": {"cached_tokens": 0}, "output_tokens": 5,
             "output_tokens_details": {"reasoning_tokens": 0}, "total_tokens": 15}
    response = {"id": f"resp_{stamp}", "object": "response", "created_at": stamp // 1000, "model": model,
                "status": "completed", "output": [item], "usage": usage}
    events = [
        ("response.created", {"type": "response.created", "response": dict(response, status="in_progress", output=[])}),
        ("response.output_item.added", {"type": "response.output_item.added", "output_index": 0, "item": item}),
    ]
    if item["type"] == "message":
        events.append(("response.output_text.delta", {"type": "response.output_text.delta", "item_id": item["id"],
                                                      "output_index": 0, "content_index": 0, "delta": step[1]}))
    events += [
        ("response.output_item.done", {"type": "response.output_item.done", "output_index": 0, "item": item}),
        ("response.completed", {"type": "response.completed", "response": response}),
    ]
    return response, events


def chat(body: dict) -> tuple[dict, list]:
    step = plan(body)
    model = body.get("model", "mock")
    stamp = int(time.time() * 1000)
    if step[0] == "tool":
        call = {"id": f"call_{stamp}", "type": "function",
                "function": {"name": step[1], "arguments": json.dumps(step[2])}}
        message = {"role": "assistant", "content": None, "tool_calls": [call]}
        finish = "tool_calls"
        delta = {"role": "assistant", "content": None, "tool_calls": [dict(call, index=0)]}
    else:
        message = {"role": "assistant", "content": step[1]}
        finish = "stop"
        delta = {"role": "assistant", "content": step[1]}
    usage = {"prompt_tokens": 10, "completion_tokens": 5, "total_tokens": 15}
    whole = {"id": f"chatcmpl-{stamp}", "object": "chat.completion", "created": stamp // 1000, "model": model,
             "choices": [{"index": 0, "message": message, "finish_reason": finish}], "usage": usage}
    base = {"id": whole["id"], "object": "chat.completion.chunk", "created": whole["created"], "model": model}
    events = [
        (None, dict(base, choices=[{"index": 0, "delta": delta, "finish_reason": None}])),
        (None, dict(base, choices=[{"index": 0, "delta": {}, "finish_reason": finish}], usage=usage)),
    ]
    return whole, events


def gemini(body: dict) -> tuple[dict, list]:
    step = plan(body)
    if step[0] == "tool":
        part = {"functionCall": {"name": step[1], "args": step[2]}}
    else:
        part = {"text": step[1]}
    whole = {"candidates": [{"content": {"role": "model", "parts": [part]}, "finishReason": "STOP", "index": 0}],
             "usageMetadata": {"promptTokenCount": 10, "candidatesTokenCount": 5, "totalTokenCount": 15},
             "modelVersion": "mock"}
    return whole, [(None, whole)]


# MARK: The server


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    log_file = None
    lock = threading.Lock()

    def log_message(self, *_):
        pass

    def record(self, body):
        if not self.log_file:
            return
        with self.lock, open(self.log_file, "a", encoding="utf-8") as f:
            f.write(json.dumps({"path": self.path, "body": body}) + "\n")

    def reply(self, status: int, data: dict):
        raw = json.dumps(data).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def stream(self, raw: bytes):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        path = self.path.split("?")[0]
        if path.endswith("/models"):
            self.reply(200, {"object": "list", "data": [{"id": "mock", "object": "model", "owned_by": "openbar"}],
                             "models": [{"slug": "mock", "id": "mock"}]})
        else:
            self.reply(200, {})

    def do_HEAD(self):
        self.send_response(200)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_POST(self):
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b""
        try:
            body = json.loads(raw or b"{}")
        except ValueError:
            body = {}
        self.record(body)
        path = self.path.split("?")[0]
        wants_stream = bool(body.get("stream")) or "stream" in path.lower()
        if path.endswith("/count_tokens"):
            return self.reply(200, {"input_tokens": 10})
        if path.endswith("/messages"):
            whole, events = anthropic(body)
        elif path.endswith("/responses"):
            whole, events = responses(body)
            wants_stream = body.get("stream", True)
        elif path.endswith("/chat/completions"):
            whole, events = chat(body)
        elif ":generateContent" in path or ":streamGenerateContent" in path:
            whole, events = gemini(body)
        elif ":countTokens" in path:
            return self.reply(200, {"totalTokens": 10})
        else:
            return self.reply(200, {})
        if not wants_stream:
            return self.reply(200, whole)
        raw = sse(events)
        if path.endswith("/chat/completions"):
            raw += b"data: [DONE]\n\n"
        self.stream(raw)


def serve(port: int, log: str | None) -> ThreadingHTTPServer:
    Handler.log_file = log
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    server.daemon_threads = True
    return server


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--port", type=int, default=18407)
    parser.add_argument("--log")
    args = parser.parse_args(argv)
    server = serve(args.port, args.log)
    print(f"mock model on 127.0.0.1:{args.port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
