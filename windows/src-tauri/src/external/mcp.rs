// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

//! `openbar mcp` (#410): an MCP server over standard input and output with
//! two tools, `notify` and `ask`, sent to the island like `openbar notify`
//! and `openbar ask`. The agent starts it, so no port is ever opened. One
//! JSON-RPC message per line; a pending `ask` runs on its own thread, so
//! pings and other calls are answered meanwhile.

use std::io::{BufRead, Write};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

use serde_json::{Value, json};

use super::client::{self, Outcome};
use super::protocol::{self, Hook};

pub const PROTOCOL_VERSIONS: &[&str] = &["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];

/// Sends one request to the island and waits at most so long.
pub type Island = Arc<dyn Fn(&[u8], Duration) -> Outcome + Send + Sync>;

/// The two tools, as `tools/list` gives them.
pub fn tools() -> Value {
    let project = json!({
        "type": "string",
        "description": "An absolute project folder to file it under in the island. Defaults to the folder the agent started this server in."
    });
    let title = json!({ "type": "string", "maxLength": protocol::TITLE_LIMIT, "description": "A short heading." });
    json!([
        {
            "name": "notify",
            "title": "Notify in the island",
            "description": "Show a short notice in the Openbar island on the user's screen, for example that a long task finished or failed. Returns at once; the user is not asked anything.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "text": { "type": "string", "maxLength": protocol::TEXT_LIMIT, "description": "What to tell the user, in plain text." },
                    "title": title,
                    "level": { "type": "string", "enum": ["info", "success", "error"], "description": "The notice's mark and color. Default info." },
                    "project": project
                },
                "required": ["text"]
            },
            "outputSchema": {
                "type": "object",
                "properties": {
                    "ok": { "type": "boolean", "description": "The island took the notice." },
                    "reason": { "type": "string", "description": "Why not: no-island, rate-limited, invalid, …" }
                },
                "required": ["ok"]
            },
            "annotations": { "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false }
        },
        {
            "name": "ask",
            "title": "Ask in the island",
            "description": "Ask the user a question in the Openbar island on their screen and wait for the answer. Without options it is a yes/no question. Returns the chosen option, or no answer and why (timeout, dismissed, or hidden when the user hid that project's folder).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "text": { "type": "string", "maxLength": protocol::TEXT_LIMIT, "description": "The question, in plain text." },
                    "options": {
                        "type": "array",
                        "items": { "type": "string", "maxLength": protocol::OPTION_LIMIT },
                        "minItems": 1,
                        "maxItems": protocol::MAX_OPTIONS,
                        "description": "The choices, one button each. Default: yes and no."
                    },
                    "timeout": { "type": "integer", "minimum": 1, "maximum": protocol::MAX_TIMEOUT, "description": "Seconds to wait for the answer. Default 300." },
                    "default": { "type": "string", "description": "The answer to use when time runs out; one of the options." },
                    "title": title,
                    "project": project
                },
                "required": ["text"]
            },
            "outputSchema": {
                "type": "object",
                "properties": {
                    "answer": { "type": ["string", "null"], "description": "The chosen option, or null when nobody answered." },
                    "reason": { "type": "string", "description": "Why there is no answer: timeout, dismissed, hidden, no-island, …" },
                    "default": { "type": "boolean", "description": "The answer is the default, used when time ran out." }
                },
                "required": ["answer"]
            },
            "annotations": { "readOnlyHint": true, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false }
        }
    ])
}

fn result(text: &str, structured: Value, error: bool) -> Value {
    let mut value =
        json!({ "content": [{ "type": "text", "text": text }], "structuredContent": structured });
    if error {
        value["isError"] = json!(true);
    }
    value
}

fn invalid(name: &str, message: &str) -> Value {
    let structured = if name == "notify" {
        json!({ "ok": false, "reason": "invalid" })
    } else {
        json!({ "answer": null, "reason": "invalid" })
    };
    result(&format!("Invalid arguments: {message}"), structured, true)
}

const NO_ISLAND: &str =
    "Openbar isn't running, or its Sessions are turned off, so nothing reached the island.";

fn text_arg(args: &Value, key: &str) -> Result<Option<String>, String> {
    match args.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) => Ok(Some(s.clone())),
        Some(_) => Err(format!("{key} must be a string")),
    }
}

fn project_arg(args: &Value, cwd: Option<&str>) -> Result<Option<String>, String> {
    match text_arg(args, "project")? {
        Some(p) if !p.trim().is_empty() => {
            let p = p.trim();
            let home = super::cli::home();
            if protocol::is_absolute(p) || p == "~" || p.starts_with("~/") || p.starts_with("~\\") {
                Ok(Some(super::cli::resolve_project(
                    p,
                    std::path::Path::new(cwd.unwrap_or("/")),
                    home.as_deref(),
                )))
            } else {
                match cwd {
                    Some(cwd) => Ok(Some(super::cli::resolve_project(
                        p,
                        std::path::Path::new(cwd),
                        home.as_deref(),
                    ))),
                    None => Err("project must be an absolute folder".into()),
                }
            }
        }
        _ => Ok(cwd.map(str::to_owned)),
    }
}

/// One `tools/call`: the result to send back.
pub fn call(name: &str, args: &Value, source: &str, cwd: Option<&str>, island: &Island) -> Value {
    let args = if args.is_null() { &json!({}) } else { args };
    if !args.is_object() {
        return invalid(name, "arguments must be an object");
    }
    let parsed = (|| -> Result<(Hook, Value, u64, bool, Option<String>), String> {
        let text = text_arg(args, "text")?
            .filter(|t| !t.trim().is_empty())
            .ok_or("text is required")?;
        let mut event = json!({ "source": source, "text": text });
        if let Some(title) = text_arg(args, "title")? {
            event["title"] = json!(title);
        }
        if let Some(project) = project_arg(args, cwd)? {
            event["project"] = json!(project);
        }
        match name {
            "notify" => {
                if let Some(level) = text_arg(args, "level")? {
                    protocol::Level::parse(&level).ok_or("level must be info, success or error")?;
                    event["level"] = json!(level);
                }
                Ok((Hook::Notify, event, 0, false, None))
            }
            "ask" => {
                let options: Option<Vec<String>> = match args.get("options") {
                    None | Some(Value::Null) => None,
                    Some(Value::Array(list)) => Some(
                        list.iter()
                            .map(|o| {
                                o.as_str()
                                    .map(|s| s.trim().to_owned())
                                    .ok_or("each option must be a string")
                            })
                            .collect::<Result<_, _>>()?,
                    ),
                    Some(_) => return Err("options must be a list of strings".into()),
                };
                if let Some(list) = &options {
                    if list.is_empty()
                        || list.len() > protocol::MAX_OPTIONS
                        || list.iter().any(String::is_empty)
                    {
                        return Err(format!(
                            "options takes 1 to {} non-empty choices",
                            protocol::MAX_OPTIONS
                        ));
                    }
                    event["options"] = json!(list);
                }
                let timeout = match args.get("timeout") {
                    None | Some(Value::Null) => protocol::DEFAULT_TIMEOUT,
                    Some(v) => v
                        .as_u64()
                        .filter(|t| (1..=protocol::MAX_TIMEOUT).contains(t))
                        .ok_or(format!(
                            "timeout takes 1 to {} seconds",
                            protocol::MAX_TIMEOUT
                        ))?,
                };
                event["timeout"] = json!(timeout);
                let choices = options
                    .clone()
                    .unwrap_or_else(|| vec!["yes".into(), "no".into()]);
                let default = match text_arg(args, "default")? {
                    None => None,
                    Some(d) => Some(
                        choices
                            .iter()
                            .find(|c| c.eq_ignore_ascii_case(d.trim()))
                            .cloned()
                            .ok_or(format!("default must be one of: {}", choices.join(", ")))?,
                    ),
                };
                Ok((Hook::Ask, event, timeout, options.is_none(), default))
            }
            other => Err(format!("no tool named {other}")),
        }
    })();
    let (hook, event, timeout, _yes_no, default) = match parsed {
        Ok(parsed) => parsed,
        Err(message) => return invalid(name, &message),
    };
    let request = client::message(hook, event);
    match hook {
        Hook::Notify => match island(&request, client::NOTIFY_WAIT) {
            Outcome::Reply(v) if v.get("ok").and_then(Value::as_bool) == Some(true) => {
                result("Shown in the island.", json!({ "ok": true }), false)
            }
            Outcome::Reply(v) => {
                let reason = v.get("reason").and_then(Value::as_str).unwrap_or("refused");
                result(
                    &format!("The island refused the notice ({reason})."),
                    v.clone(),
                    true,
                )
            }
            Outcome::NoIsland | Outcome::TimedOut => result(
                NO_ISLAND,
                json!({ "ok": false, "reason": "no-island" }),
                true,
            ),
        },
        Hook::Ask => {
            let timed_out = || match &default {
                Some(d) => result(
                    d,
                    json!({ "answer": d, "reason": "timeout", "default": true }),
                    false,
                ),
                None => result(
                    "No answer: the question timed out.",
                    json!({ "answer": null, "reason": "timeout" }),
                    false,
                ),
            };
            match island(&request, client::ask_wait(timeout)) {
                Outcome::Reply(v) => {
                    if let Some(answer) = v.get("answer").and_then(Value::as_str) {
                        return result(answer, json!({ "answer": answer }), false);
                    }
                    match v.get("reason").and_then(Value::as_str) {
                        Some("timeout") => timed_out(),
                        Some("dismissed") => result(
                            "No answer: the user dismissed the question.",
                            v.clone(),
                            false,
                        ),
                        Some("hidden") => result(
                            "No answer: the user hid this project's folder in the island, so the question wasn't shown.",
                            v.clone(),
                            false,
                        ),
                        reason => result(
                            &format!(
                                "The island refused the question ({}).",
                                reason.unwrap_or("refused")
                            ),
                            v.clone(),
                            true,
                        ),
                    }
                }
                Outcome::TimedOut => timed_out(),
                Outcome::NoIsland => result(
                    NO_ISLAND,
                    json!({ "answer": null, "reason": "no-island" }),
                    true,
                ),
            }
        }
    }
}

fn response(id: &Value, result: Value) -> Value {
    json!({ "jsonrpc": "2.0", "id": id, "result": result })
}

fn error(id: &Value, code: i64, message: &str) -> Value {
    json!({ "jsonrpc": "2.0", "id": id, "error": { "code": code, "message": message } })
}

/// Serves MCP over `input` and `output` until the input ends.
pub fn serve(
    input: impl BufRead,
    output: Arc<Mutex<dyn Write + Send>>,
    cwd: Option<String>,
    island: Island,
    join: bool,
) {
    let source = Arc::new(Mutex::new(String::from("MCP")));
    let send = {
        let output = output.clone();
        move |message: Value| {
            let mut out = output.lock().unwrap();
            let _ = writeln!(out, "{message}");
            let _ = out.flush();
        }
    };
    let mut calls = Vec::new();
    for line in input.lines() {
        let Ok(line) = line else { break };
        if line.trim().is_empty() {
            continue;
        }
        let Ok(message) = serde_json::from_str::<Value>(&line) else {
            send(error(&Value::Null, -32700, "Parse error"));
            continue;
        };
        let Some(method) = message.get("method").and_then(Value::as_str) else {
            // A response to us, or nothing we know; requests carry a method.
            if let Some(id) = message
                .get("id")
                .filter(|_| message.get("result").is_none() && message.get("error").is_none())
            {
                send(error(id, -32600, "Invalid Request"));
            }
            continue;
        };
        let id = message.get("id").cloned();
        let params = message.get("params").cloned().unwrap_or(Value::Null);
        let Some(id) = id else {
            // Notifications (initialized, cancelled, …) need no answer.
            continue;
        };
        match method {
            "initialize" => {
                if let Some(name) = params
                    .pointer("/clientInfo/name")
                    .and_then(Value::as_str)
                    .map(|n| protocol::clean(n, protocol::SOURCE_LIMIT, false))
                    .filter(|n| !n.is_empty())
                {
                    *source.lock().unwrap() = name;
                }
                let asked = params
                    .get("protocolVersion")
                    .and_then(Value::as_str)
                    .unwrap_or("");
                let version = PROTOCOL_VERSIONS
                    .iter()
                    .find(|v| **v == asked)
                    .unwrap_or(&PROTOCOL_VERSIONS[0]);
                send(response(
                    &id,
                    json!({
                        "protocolVersion": version,
                        "capabilities": { "tools": {} },
                        "serverInfo": { "name": "openbar", "title": "Openbar", "version": protocol::app_version() },
                        "instructions": "Use notify to tell the user something in the Openbar island on their screen, and ask to put a question there and wait for the answer."
                    }),
                ));
            }
            "ping" => send(response(&id, json!({}))),
            "tools/list" => send(response(&id, json!({ "tools": tools() }))),
            "tools/call" => {
                let name = params
                    .get("name")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                if name != "notify" && name != "ask" {
                    send(error(&id, -32602, &format!("Unknown tool: {name}")));
                    continue;
                }
                let args = params.get("arguments").cloned().unwrap_or(Value::Null);
                let source = source.lock().unwrap().clone();
                let cwd = cwd.clone();
                let island = island.clone();
                let send = send.clone();
                calls.push(thread::spawn(move || {
                    let outcome = call(&name, &args, &source, cwd.as_deref(), &island);
                    send(response(&id, outcome));
                }));
            }
            _ => send(error(&id, -32601, &format!("Method not found: {method}"))),
        }
    }
    if join {
        for call in calls {
            let _ = call.join();
        }
    }
}

/// `openbar mcp`: standard input and output, the island over its socket or pipe.
pub fn serve_stdio(cwd: Option<String>) {
    let endpoint = client::endpoint();
    let island: Island =
        Arc::new(move |request: &[u8], wait: Duration| client::exchange(&endpoint, request, wait));
    let output: Arc<Mutex<dyn Write + Send>> = Arc::new(Mutex::new(std::io::stdout()));
    // The client closing its side means it is shutting down: the server
    // goes, and with it any question still up, which the island then drops.
    serve(
        std::io::stdin().lock(),
        output,
        cwd.filter(|c| is_project(c)),
        island,
        false,
    );
}

/// A folder worth filing notices under: not the root or the home folder a
/// client started from the desktop runs its servers in.
pub fn is_project(folder: &str) -> bool {
    let trimmed = folder.trim_end_matches(['/', '\\']);
    let home =
        super::cli::home().map(|h| h.to_string_lossy().trim_end_matches(['/', '\\']).to_owned());
    !trimmed.is_empty()
        && !(trimmed.len() == 2 && trimmed.ends_with(':'))
        && !trimmed.eq_ignore_ascii_case(r"C:\Windows\System32")
        && home.as_deref() != Some(trimmed)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Clone, Default)]
    struct Sink(Arc<Mutex<Vec<u8>>>);
    impl Write for Sink {
        fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
            self.0.lock().unwrap().extend_from_slice(buf);
            Ok(buf.len())
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }

    fn session(lines: &[Value], island: Island) -> Vec<Value> {
        let input: String =
            lines.iter().map(|l| format!("{l}\n")).collect::<String>() + "not json\n";
        let sink = Sink::default();
        let output: Arc<Mutex<dyn Write + Send>> = Arc::new(Mutex::new(sink.clone()));
        serve(
            std::io::Cursor::new(input),
            output,
            Some("/work/shop".into()),
            island,
            true,
        );
        let text = String::from_utf8(sink.0.lock().unwrap().clone()).unwrap();
        text.lines()
            .map(|l| serde_json::from_str(l).unwrap())
            .collect()
    }

    fn by_id(out: &[Value], id: i64) -> Value {
        out.iter()
            .find(|m| m["id"] == json!(id))
            .cloned()
            .unwrap_or(Value::Null)
    }

    #[test]
    fn the_root_and_home_are_no_project() {
        assert!(!is_project("/"));
        assert!(!is_project(r"C:\"));
        assert!(!is_project(r"C:\Windows\System32"));
        assert!(is_project("/work/shop"));
        if let Some(home) = super::super::cli::home() {
            assert!(!is_project(&home.to_string_lossy()));
        }
    }

    #[test]
    fn an_agent_lists_and_calls_both_tools() {
        let sent = Arc::new(Mutex::new(Vec::<Value>::new()));
        let seen = sent.clone();
        let island: Island = Arc::new(move |request: &[u8], _: Duration| {
            let v: Value = serde_json::from_slice(request).unwrap();
            seen.lock().unwrap().push(v.clone());
            Outcome::Reply(if v["hook"] == "notify" {
                json!({"ok": true})
            } else {
                json!({"answer": "staging"})
            })
        });
        let out = session(
            &[
                json!({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "clientInfo": {"name": "claude-code", "version": "2"}, "capabilities": {}}}),
                json!({"jsonrpc": "2.0", "method": "notifications/initialized"}),
                json!({"jsonrpc": "2.0", "id": 2, "method": "tools/list"}),
                json!({"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "notify", "arguments": {"text": "Built", "level": "success"}}}),
                json!({"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "ask", "arguments": {"text": "Where?", "options": ["staging", "prod"], "timeout": 30, "project": "/other"}}}),
                json!({"jsonrpc": "2.0", "id": 5, "method": "ping"}),
                json!({"jsonrpc": "2.0", "id": 6, "method": "resources/list"}),
            ],
            island,
        );
        let init = by_id(&out, 1);
        assert_eq!(init["result"]["protocolVersion"], "2025-06-18");
        assert_eq!(init["result"]["serverInfo"]["name"], "openbar");
        assert!(init["result"]["capabilities"]["tools"].is_object());
        let listed = by_id(&out, 2);
        let names: Vec<&str> = listed["result"]["tools"]
            .as_array()
            .unwrap()
            .iter()
            .map(|t| t["name"].as_str().unwrap())
            .collect();
        assert_eq!(names, ["notify", "ask"]);
        for tool in listed["result"]["tools"].as_array().unwrap() {
            assert!(
                tool["outputSchema"]["required"].is_array(),
                "{}",
                tool["name"]
            );
        }
        assert_eq!(
            by_id(&out, 3)["result"]["structuredContent"],
            json!({"ok": true})
        );
        assert_eq!(by_id(&out, 4)["result"]["content"][0]["text"], "staging");
        assert_eq!(
            by_id(&out, 4)["result"]["structuredContent"],
            json!({"answer": "staging"})
        );
        assert_eq!(by_id(&out, 5)["result"], json!({}));
        assert_eq!(by_id(&out, 6)["error"]["code"], -32601);
        assert!(
            out.iter()
                .any(|m| m["error"]["code"] == -32700 && m["id"].is_null())
        );
        assert_eq!(
            out.iter().filter(|m| m.get("id").is_none()).count(),
            0,
            "a notification gets no answer"
        );
        let sent = sent.lock().unwrap();
        // The two calls run side by side: tell them apart by their hook.
        let of = |hook: &str| sent.iter().find(|m| m["hook"] == hook).cloned().unwrap();
        assert_eq!(
            of("notify")["event"],
            json!({"source": "claude-code", "text": "Built", "level": "success", "project": "/work/shop"})
        );
        assert_eq!(of("ask")["event"]["project"], "/other");
        assert_eq!(of("ask")["event"]["timeout"], 30);
    }

    #[test]
    fn unknown_versions_get_the_newest_and_bad_calls_say_why() {
        let island: Island = Arc::new(|_: &[u8], _: Duration| Outcome::NoIsland);
        let out = session(
            &[
                json!({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "1999-01-01"}}),
                json!({"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "notify", "arguments": {"text": "x"}}}),
                json!({"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "ask", "arguments": {"text": "x", "default": "maybe"}}}),
                json!({"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "ask", "arguments": {}}}),
                json!({"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "shout", "arguments": {}}}),
                json!({"jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": {"name": "ask", "arguments": {"text": "x", "options": []}}}),
            ],
            island,
        );
        assert_eq!(
            by_id(&out, 1)["result"]["protocolVersion"],
            PROTOCOL_VERSIONS[0]
        );
        assert_eq!(by_id(&out, 2)["result"]["isError"], true);
        assert_eq!(
            by_id(&out, 2)["result"]["structuredContent"],
            json!({"ok": false, "reason": "no-island"})
        );
        for id in [3, 4, 6] {
            assert_eq!(by_id(&out, id)["result"]["isError"], true, "{id}");
        }
        assert_eq!(by_id(&out, 5)["error"]["code"], -32602);
    }

    #[test]
    fn no_answer_is_not_an_error_but_a_refusal_is() {
        let reply = |v: Value| -> Island {
            Arc::new(move |_: &[u8], _: Duration| Outcome::Reply(v.clone()))
        };
        let ask = json!({"text": "Ship?"});
        let timeout = call(
            "ask",
            &ask,
            "a",
            None,
            &reply(json!({"answer": null, "reason": "timeout"})),
        );
        assert!(timeout.get("isError").is_none());
        let with_default = call(
            "ask",
            &json!({"text": "Ship?", "default": "No"}),
            "a",
            None,
            &reply(json!({"answer": null, "reason": "timeout"})),
        );
        assert_eq!(
            with_default["structuredContent"],
            json!({"answer": "no", "reason": "timeout", "default": true})
        );
        let hidden = call(
            "ask",
            &ask,
            "a",
            None,
            &reply(json!({"answer": null, "reason": "hidden"})),
        );
        assert!(hidden.get("isError").is_none());
        let busy = call(
            "ask",
            &ask,
            "a",
            None,
            &reply(json!({"answer": null, "reason": "busy"})),
        );
        assert_eq!(busy["isError"], true);
        let late: Island = Arc::new(|_: &[u8], _: Duration| Outcome::TimedOut);
        assert_eq!(
            call("ask", &ask, "a", None, &late)["structuredContent"]["reason"],
            "timeout"
        );
        assert_eq!(
            call(
                "notify",
                &json!({"text": "x", "project": "rel"}),
                "a",
                None,
                &late
            )["isError"],
            true
        );
    }
}
