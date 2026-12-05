// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! Goose in the Sessions list (#313), as GooseAgentTests.swift: its store
//! (shapes copied from goose 1.61.1's sessions.db), the processes matched to
//! its sessions, the sessions kept from them, the keys that answer its CLI,
//! and that nothing is installed into it.

use super::*;
use crate::sessions::hook_agents::{Place, Tracker};
use crate::sessions::models::{HostKind, Session, SessionPhase};
use serde_json::json;
use std::cell::Cell;

const NOW: Time = 1_800_000_000.0;
const ON: ContentPolicy = ContentPolicy { previews: true };
const OFF: ContentPolicy = ContentPolicy { previews: false };
const SESSION: &str = "20261202_3";

thread_local! { static ROW: Cell<i64> = const { Cell::new(0) }; }

fn message(role: &str, content: Value, visible: bool, turn_context: bool) -> Message {
    let row = ROW.with(|r| {
        r.set(r.get() + 1);
        r.get()
    });
    let mut metadata = json!({"userVisible": visible, "agentVisible": true});
    if turn_context {
        metadata["turnContext"] = json!(true);
    }
    Message {
        row,
        role: role.into(),
        content: content.to_string(),
        metadata: Some(metadata.to_string()),
        at: Some(NOW - 10.0),
    }
}

fn said(role: &str, content: Value) -> Message {
    message(role, content, true, false)
}

fn text(t: &str) -> Value {
    json!({"type": "text", "text": t})
}

fn request(id: &str, name: &str, args: Value) -> Value {
    json!({"type": "toolRequest", "id": id, "toolCall": {"status": "success", "value": {"name": name, "arguments": args}}})
}

fn confirmation(id: &str, name: &str, args: Value, prompt: Option<&str>) -> Value {
    json!({"type": "actionRequired", "data": {"actionType": "toolConfirmation", "id": id, "toolName": name, "arguments": args, "prompt": prompt}})
}

fn response(id: &str, permission: &str) -> Value {
    json!({"type": "actionRequired", "data": {"actionType": "toolConfirmationResponse", "id": id, "permission": permission}})
}

fn result(id: &str, t: &str) -> Value {
    json!({"type": "toolResponse", "id": id, "toolResult": {"status": "success", "value": {"content": [{"type": "text", "text": t}], "isError": false}}})
}

fn prompt(words: &str) -> Vec<Message> {
    vec![
        said("user", json!([text(words)])),
        message(
            "user",
            json!([text(
                "<turn-context>\n<working-directory>/p</working-directory>\n</turn-context>"
            )]),
            false,
            true,
        ),
    ]
}

fn asking() -> Vec<Message> {
    let mut out = vec![said("assistant", json!([]))];
    out.extend(prompt("tool echo hi"));
    out.push(said(
        "assistant",
        json!([request(
            "call_48f1071692",
            "shell",
            json!({"command": "echo hi"})
        )]),
    ));
    out.push(said(
        "assistant",
        json!([confirmation(
            "call_48f1071692",
            "shell",
            json!({"command": "echo hi"}),
            None
        )]),
    ));
    out
}

fn allowed() -> Vec<Message> {
    allowed_after(asking())
}

fn allowed_after(asked: Vec<Message>) -> Vec<Message> {
    let mut out = asked;
    out.push(said(
        "user",
        json!([response("call_48f1071692", "allow_once")]),
    ));
    out.push(said("user", json!([])));
    out.push(said("user", json!([result("call_48f1071692", "hi")])));
    out.push(said(
        "assistant",
        json!([text("Done. The command finished.")]),
    ));
    out
}

fn record(id: &str, kind: &str, cwd: &str, created: Time, updated: Time) -> Record {
    Record {
        id: id.into(),
        name: Some("Echo things".into()),
        kind: kind.into(),
        cwd: cwd.into(),
        model: Some("mock-coder".into()),
        created: Some(created),
        updated: Some(updated),
    }
}

fn mine() -> Record {
    record(SESSION, "user", "/p", NOW - 60.0, NOW - 10.0)
}

fn kinds(events: &[AgentEvent]) -> Vec<&'static str> {
    events
        .iter()
        .map(|e| match &e.kind {
            Kind::Started => "started",
            Kind::Ended => "ended",
            Kind::Prompt(_) => "prompt",
            Kind::ToolStarted(_) => "tool",
            Kind::ToolFinished { .. } => "toolDone",
            Kind::Permission(_) => "permission",
            Kind::PermissionSettled(_) => "settled",
            Kind::Stopped { .. } => "stopped",
            Kind::Model(_) => "model",
            Kind::Title(_) => "title",
            Kind::Client(_) => "client",
            Kind::Question => "question",
            _ => "other",
        })
        .collect()
}

#[allow(clippy::too_many_arguments)]
fn scan(
    watcher: &mut Watcher,
    records: &[Record],
    messages: Vec<Message>,
    client: &'static str,
    policy: ContentPolicy,
    alive: bool,
    at: Time,
    child: bool,
) -> Vec<AgentEvent> {
    let owners: HashMap<String, (i32, &'static str)> = records
        .iter()
        .map(|r| (r.id.clone(), (4242, client)))
        .collect();
    let newest: HashMap<String, i64> = records
        .iter()
        .map(|r| (r.id.clone(), messages.last().map_or(0, |m| m.row)))
        .collect();
    watcher.scan(
        records,
        &owners,
        &newest,
        at,
        policy,
        &|_| alive,
        &|_| messages.clone(),
        &|_, _| child,
    )
}

fn simple(watcher: &mut Watcher, records: &[Record], messages: Vec<Message>) -> Vec<AgentEvent> {
    scan(watcher, records, messages, CLI_CLIENT, ON, true, NOW, false)
}

#[test]
fn places() {
    let home = Path::new("/Users/a");
    let none = |_: &str| None;
    // An absolute folder on this system: "/r" has no drive on Windows.
    let absolute = if cfg!(windows) { r"C:\r" } else { "/r" };
    let root = |name: &str| (name == "GOOSE_PATH_ROOT").then(|| absolute.to_owned());
    assert_eq!(
        data_folder(home, &root),
        PathBuf::from(absolute).join("data")
    );
    let relative = |name: &str| (name == "GOOSE_PATH_ROOT").then(|| "rel".to_owned());
    if cfg!(windows) {
        let appdata =
            |name: &str| (name == "APPDATA").then(|| r"C:\Users\a\AppData\Roaming".to_owned());
        assert_eq!(
            database(home, &appdata),
            PathBuf::from(r"C:\Users\a\AppData\Roaming")
                .join("Block")
                .join("goose")
                .join("data")
                .join("sessions")
                .join("sessions.db")
        );
    } else {
        assert_eq!(
            database(home, &none),
            PathBuf::from("/Users/a/.local/share/goose/sessions/sessions.db")
        );
        let xdg = |name: &str| (name == "XDG_DATA_HOME").then(|| "/x".to_owned());
        assert_eq!(data_folder(home, &xdg), PathBuf::from("/x/goose"));
        assert_eq!(data_folder(home, &relative), data_folder(home, &none));
    }
}

#[test]
fn dates_are_utc() {
    assert_eq!(date("2026-12-02 00:29:19"), Some(1_796_171_359.0));
    assert_eq!(date("2026-12-02T00:29:19Z"), Some(1_796_171_359.0));
    assert_eq!(date("1970-01-01 00:00:00"), Some(0.0));
    assert_eq!(date("garbage"), None);
}

#[test]
fn ids_and_titles() {
    assert!(is_session_id("20261202_3") && is_session_id("6f1c-2a"));
    assert!(!is_session_id("a b") && !is_session_id("") && !is_session_id("x'; DROP"));
    let mut r = mine();
    assert_eq!(r.title().as_deref(), Some("Echo things"));
    r.name = Some("CLI Session".into());
    assert_eq!(r.title(), None);
}

#[test]
fn conversation() {
    let talk = transcript(&asking());
    assert!(talk.turn_open);
    assert_eq!(
        talk.asked.as_ref().map(|a| a.id.as_str()),
        Some("call_48f1071692")
    );
    assert_eq!(talk.last_user.as_deref(), Some("tool echo hi"));
    let done = transcript(&allowed());
    assert!(!done.turn_open && done.asked.is_none() && done.failed.is_empty());
    assert_eq!(
        done.last_text.as_deref(),
        Some("Done. The command finished.")
    );
    let mut flagged = prompt("x");
    flagged.push(said(
        "assistant",
        json!([confirmation(
            "c2",
            "shell",
            json!({"command": "x"}),
            Some("Security warning")
        )]),
    ));
    assert_eq!(
        transcript(&flagged)
            .asked
            .and_then(|a| a.warning)
            .as_deref(),
        Some("Security warning")
    );
    let mut elicited = prompt("x");
    elicited.push(said(
        "assistant",
        json!([{"type": "actionRequired", "data": {"actionType": "elicitation", "id": "e1"}}]),
    ));
    assert_eq!(transcript(&elicited).elicitation.as_deref(), Some("e1"));
    let mut failed = prompt("x");
    failed.push(said(
        "assistant",
        json!([request("c3", "shell", json!({"command": "false"}))]),
    ));
    failed.push(said(
        "user",
        json!([{"type": "toolResponse", "id": "c3", "toolResult": {"status": "error", "error": "boom"}}]),
    ));
    assert!(transcript(&failed).failed.contains("c3"));
}

#[test]
fn processes_by_command_line() {
    let args = |a: &[&str]| a.iter().map(|s| s.to_string()).collect::<Vec<_>>();
    let cli = |resume, id: Option<&str>, name: Option<&str>| {
        Some(Run::Cli {
            resume,
            id: id.map(str::to_owned),
            name: name.map(str::to_owned),
        })
    };
    assert_eq!(run_of(&args(&["goose"])), cli(false, None, None));
    assert_eq!(run_of(&args(&["goose", "session"])), cli(false, None, None));
    assert_eq!(run_of(&args(&["goose", "s", "-r"])), cli(true, None, None));
    assert_eq!(
        run_of(&args(&[
            "goose",
            "session",
            "--resume",
            "--session-id",
            "20261202_3"
        ])),
        cli(true, Some("20261202_3"), None)
    );
    assert_eq!(
        run_of(&args(&["goose", "session", "-r", "--id=20261202_3"])),
        cli(true, Some("20261202_3"), None)
    );
    assert_eq!(
        run_of(&args(&["goose", "session", "-n", "proj-x"])),
        cli(false, None, Some("proj-x"))
    );
    assert_eq!(
        run_of(&args(&["goose", "run", "-s", "-t", "hello there"])),
        cli(false, None, None)
    );
    assert_eq!(
        run_of(&args(&["goose", "serve", "--platform", "desktop"])),
        Some(Run::Serve)
    );
    assert_eq!(run_of(&args(&["goose", "acp"])), Some(Run::Acp));
    assert_eq!(run_of(&args(&["goose", "configure"])), None);
    assert_eq!(
        split_command_line(r#""C:\Program Files\goose\goose.exe" session -n "my proj" --id=a\"b"#),
        vec![
            r"C:\Program Files\goose\goose.exe",
            "session",
            "-n",
            "my proj",
            "--id=a\"b"
        ]
    );
}

#[test]
fn owners_of_sessions() {
    let same = |p: &str| p.to_owned();
    let start = NOW - 61.0;
    let cli = |pid, run, cwd: &str, started| Process {
        pid,
        run,
        cwd: Some(cwd.into()),
        started: Some(started),
    };
    let new = || Run::Cli {
        resume: false,
        id: None,
        name: None,
    };
    let one = cli(100, new(), "/p", start);
    let mine = record(SESSION, "user", "/p", start + 1.0, NOW - 10.0);
    let older = record("20261202_1", "user", "/p", start - 3600.0, start - 3000.0);
    let found = owners(
        std::slice::from_ref(&one),
        &[older.clone(), mine.clone()],
        NOW,
        &same,
    );
    assert_eq!(found.get(SESSION), Some(&(100, CLI_CLIENT)));
    assert!(!found.contains_key("20261202_1"));
    let elsewhere = record(SESSION, "user", "/other", start + 1.0, NOW);
    assert!(owners(std::slice::from_ref(&one), &[elsewhere], NOW, &same).is_empty());
    let two = cli(101, new(), "/p", start + 30.0);
    let theirs = record("20261202_4", "user", "/p", start + 31.0, NOW);
    let found = owners(&[two, one.clone()], &[theirs, mine.clone()], NOW, &same);
    assert_eq!(found.get(SESSION).map(|o| o.0), Some(100));
    assert_eq!(found.get("20261202_4").map(|o| o.0), Some(101));
    let resumed = cli(
        102,
        Run::Cli {
            resume: true,
            id: None,
            name: None,
        },
        "/p",
        NOW,
    );
    assert_eq!(
        owners(
            std::slice::from_ref(&resumed),
            &[mine.clone(), older.clone()],
            NOW,
            &same
        )
        .get(SESSION)
        .map(|o| o.0),
        Some(102)
    );
    let by_id = cli(
        103,
        Run::Cli {
            resume: true,
            id: Some("20261202_1".into()),
            name: None,
        },
        "/x",
        NOW,
    );
    let found = owners(&[by_id, resumed], &[mine.clone(), older], NOW, &same);
    assert_eq!(found.get("20261202_1").map(|o| o.0), Some(103));
    assert_eq!(found.get(SESSION).map(|o| o.0), Some(102));
    // The app's sessions: used since its server started, and not quiet for half an hour.
    let app = cli(200, Run::Serve, "/home/a", NOW - 600.0);
    let used = record("acp-1", "acp", "/q", NOW - 30.0, NOW - 5.0);
    let stale = record("acp-0", "acp", "/q", NOW - 9000.0, NOW - 7200.0);
    let found = owners(
        std::slice::from_ref(&app),
        &[used.clone(), stale],
        NOW,
        &same,
    );
    assert_eq!(found.get("acp-1"), Some(&(200, DESKTOP_CLIENT)));
    assert!(!found.contains_key("acp-0"));
    let quiet = record("acp-2", "acp", "/q", NOW - 9000.0, NOW - QUIET_FOR - 1.0);
    let old_app = cli(200, Run::Serve, "/home/a", NOW - 9999.0);
    assert!(owners(&[old_app], &[quiet], NOW, &same).is_empty());
    let editor = cli(300, Run::Acp, "/q", NOW - 300.0);
    assert_eq!(
        owners(&[app, editor], std::slice::from_ref(&used), NOW, &same).get("acp-1"),
        Some(&(300, EDITOR_CLIENT))
    );
    assert!(owners(&[one], &[used], NOW, &same).is_empty());
}

#[test]
fn tools_and_asks() {
    let input = |v: Value| v.as_object().unwrap().clone();
    assert_eq!(
        claude_tool("shell", &input(json!({"command": "ls"}))).0,
        "Bash"
    );
    let (name, edit) = claude_tool(
        "edit",
        &input(json!({"path": "/p/a", "before": "a", "after": "b"})),
    );
    assert_eq!(name, "Edit");
    assert_eq!(edit["file_path"], json!("/p/a"));
    assert_eq!(edit["old_string"], json!("a"));
    assert_eq!(edit["new_string"], json!("b"));
    assert_eq!(claude_tool("tree", &input(json!({"path": "."}))).0, "LS");
    assert_eq!(claude_tool("delegate", &Map::new()).0, "Task");
    let asked = ask(
        &Confirmation {
            id: "c1".into(),
            tool: "shell".into(),
            input: input(json!({"command": "rm -rf junk"})),
            warning: None,
            at: Some(NOW),
        },
        Some("/p"),
        NOW,
    );
    assert_eq!(asked.request_id, "c1");
    assert_eq!(asked.tool, "Bash");
    assert!(asked.detail.contains("rm -rf junk") && asked.offers_always);
    assert_eq!(keys(&Decision::Allow, &asked), Some(vec![Key::Enter]));
    assert_eq!(
        keys(&Decision::AllowAlways, &asked),
        Some(vec![Key::Down, Key::Enter])
    );
    assert_eq!(
        keys(&Decision::Deny, &asked),
        Some(vec![Key::Down, Key::Down, Key::Enter])
    );
    let mut flagged = asked.clone();
    flagged.offers_always = false;
    assert_eq!(
        keys(&Decision::Deny, &flagged),
        Some(vec![Key::Down, Key::Enter])
    );
    assert_eq!(keys(&Decision::AllowAlways, &flagged), None);
}

#[test]
fn watcher_tells_what_the_store_says() {
    let mut watcher = Watcher::default();
    let asked = asking();
    let events = simple(&mut watcher, &[mine()], asked.clone());
    assert_eq!(
        kinds(&events),
        [
            "started",
            "client",
            "model",
            "title",
            "prompt",
            "tool",
            "permission"
        ]
    );
    assert!(simple(&mut watcher, &[mine()], asked.clone()).is_empty());
    let done = allowed_after(asked);
    let events = simple(&mut watcher, &[mine()], done.clone());
    assert_eq!(kinds(&events), ["toolDone", "settled", "stopped"]);
    if let Kind::Stopped { last_text, failed } = &events[2].kind {
        assert_eq!(last_text.as_deref(), Some("Done. The command finished."));
        assert!(!failed);
    }
    let mut quick = done;
    quick.extend(prompt("hello"));
    quick.push(said("assistant", json!([text("Hi there.")])));
    assert_eq!(
        kinds(&simple(&mut watcher, &[mine()], quick.clone())),
        ["prompt", "stopped"]
    );
    let mut stopped = quick;
    stopped.extend(prompt("slow"));
    assert_eq!(
        kinds(&simple(&mut watcher, &[mine()], stopped.clone())),
        ["prompt"]
    );
    let later = NOW + STOPPED_AFTER + 30.0;
    assert!(
        scan(
            &mut watcher,
            &[mine()],
            stopped.clone(),
            CLI_CLIENT,
            ON,
            true,
            later,
            true
        )
        .is_empty()
    );
    let events = scan(
        &mut watcher,
        &[mine()],
        stopped,
        CLI_CLIENT,
        ON,
        true,
        later,
        false,
    );
    assert_eq!(kinds(&events), ["stopped"]);
    assert_eq!(
        events[0].kind,
        Kind::Stopped {
            last_text: None,
            failed: true
        }
    );
    assert_eq!(kinds(&simple(&mut watcher, &[], vec![])), ["ended"]);

    let mut quiet = Watcher::default();
    let events = scan(
        &mut quiet,
        &[mine()],
        asking(),
        CLI_CLIENT,
        OFF,
        true,
        NOW,
        false,
    );
    assert!(!kinds(&events).contains(&"title"));
    assert!(events.iter().any(|e| e.kind == Kind::Prompt(None)));

    let mut late = Watcher::default();
    let history = allowed();
    assert_eq!(
        kinds(&simple(&mut late, &[mine()], history.clone())),
        ["started", "client", "model", "title"]
    );
    assert_eq!(
        kinds(&scan(
            &mut late,
            &[mine()],
            history,
            CLI_CLIENT,
            ON,
            false,
            NOW,
            false
        )),
        ["ended"]
    );
    let mut asks = Watcher::default();
    let mut elicited = prompt("x");
    elicited.push(said(
        "assistant",
        json!([{"type": "actionRequired", "data": {"actionType": "elicitation", "id": "e1"}}]),
    ));
    assert!(kinds(&simple(&mut asks, &[mine()], elicited)).contains(&"question"));
}

fn snapshot(client: &'static str, host: HostKind, takes_keys: bool) -> Session {
    let mut tracker = Tracker::default();
    let mut watcher = Watcher::default();
    for event in scan(
        &mut watcher,
        &[mine()],
        asking(),
        client,
        ON,
        true,
        NOW,
        false,
    ) {
        tracker.ingest(event, NOW);
    }
    let (sessions, _) = tracker.snapshot(
        NOW,
        ON,
        |_| Place {
            host,
            takes_keys,
            accepts_replies: true,
            host_name: Some("Zed".into()),
        },
        |_| Some("main".into()),
    );
    sessions.into_iter().next().unwrap()
}

#[test]
fn answers_where_goose_takes_them() {
    let cli = snapshot(CLI_CLIENT, HostKind::Tmux, true);
    assert_eq!(cli.phase, SessionPhase::WaitingPermission);
    assert_eq!(cli.provider, Provider::Goose);
    assert_eq!(
        cli.permission.as_ref().map(|p| p.request_id.as_str()),
        Some("call_48f1071692")
    );
    let app = snapshot(DESKTOP_CLIENT, HostKind::Unknown, false);
    assert!(app.permission.is_none());
    assert_eq!(
        app.waiting_for.as_deref(),
        Some(super::super::hook_agents::ANSWER_IN_TERMINAL)
    );
    let editor = snapshot(EDITOR_CLIENT, HostKind::Vscode, true);
    assert!(editor.permission.is_none());
    assert!(editor.editor.is_some());
}

#[test]
fn nothing_is_installed() {
    assert!(Provider::HOOK_AGENTS.contains(&Provider::Goose));
    assert!(!Provider::Goose.installs_hooks());
    assert!(Provider::Goose.answers_permissions());
    assert_eq!(Provider::from_key("goose"), Some(Provider::Goose));
    assert_eq!(
        super::super::hook_agents::command_name(Provider::Goose),
        Some("goose")
    );
    assert_eq!(
        super::super::hook_agents::start_arguments(Provider::Goose, "hi"),
        ["run", "-s", "-t", "hi"]
    );
    assert_eq!(
        super::super::hook_agents::start_arguments(Provider::Goose, ""),
        ["session"]
    );
    assert!(super::super::hook_agents::takes_one_return(Provider::Goose));
}
