// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! ByteDance's TRAE (#317), as the Mac's AgentTrae.swift: two agents with
//! hooks in Claude Code's shape.
//!
//! The TRAE IDE runs one agent in its editor panel, its SOLO layout and its
//! Agent window alike, and reads `~/.trae/hooks.json` (`%USERPROFILE%\.trae`
//! on Windows; `.trae-cn` for TRAE CN, which the person can add on the Hooks
//! page) once its global hooks are switched on in Trae, a switch only the
//! person can flip. Its hooks run in Trae's sandbox, from a short-lived
//! `trae-sandbox` process under its helper, and carry no transcript, no model
//! and no permission request: Trae asks in its own window, and a hook only
//! hears that it waits (`Notification`). So the island never holds anything
//! from the IDE; the row waits, answered in Trae.
//!
//! TRAE CLI 2.0 (`traecli`), a fork of Codex, reads `~/.trae/cli/hooks.json`
//! (`TRAECLI_HOME`, else `$TRAE_HOME/cli`) and, like Codex, runs a hook only
//! once the person trusted it: it keeps each hook's hash in `traecli.toml`
//! beside the `cli` folder. Its permission hook runs before its own dialog
//! shows, which only opens once the hook answered nothing, so the island
//! holds a tool's request and answers it, and lets it go when the person
//! opens the session. Its questions and plans reach no permission hook: they
//! are shown from the tool's input and answered in its terminal.

use std::collections::{BTreeMap, HashMap};
use std::path::{Path, PathBuf};

use serde_json::{Map, Value, json};

use super::file_diff;
use super::hook_message::{DENY_MESSAGE, Decision};
use super::models::{Permission, Provider, Question, Time, tool_summary};
use crate::hooks::installer as claude;
use crate::hooks::page::codex_trust;

/// What the IDE's hooks tell. `Notification` says Trae waits on the person.
pub const IDE_EVENTS: [&str; 6] = [
    "SessionStart",
    "UserPromptSubmit",
    "PreToolUse",
    "PostToolUse",
    "Stop",
    "Notification",
];

/// What TRAE CLI's hooks tell. `Interrupt` ends a turn the person stopped.
pub const CLI_EVENTS: [&str; 9] = [
    "SessionStart",
    "SessionEnd",
    "UserPromptSubmit",
    "PreToolUse",
    "PermissionRequest",
    "PostToolUse",
    "PostToolUseFailure",
    "Stop",
    "Interrupt",
];

/// The events of each agent's hook file.
pub fn events(provider: Provider) -> &'static [&'static str] {
    if provider == Provider::Traecli {
        &CLI_EVENTS
    } else {
        &IDE_EVENTS
    }
}

pub const QUESTION_TOOL: &str = Question::TOOL;
pub const PLAN_TOOL: &str = tool_summary::PLAN_TOOL;

/// What an IDE session is shown as running in when its editor can't be told.
pub const IDE_NAME: &str = "Trae";

/// The editor an IDE session runs in, by its window's app.
pub fn editor_name(host_name: Option<&str>) -> String {
    match host_name {
        Some(name) if !name.is_empty() => name.to_owned(),
        _ => IDE_NAME.to_owned(),
    }
}

// MARK: Places

/// Trae's folder, which the IDE keeps its hooks in: `.trae` in the home.
pub fn ide_folder(home: &Path) -> PathBuf {
    home.join(".trae")
}

pub fn ide_hooks(home: &Path) -> PathBuf {
    ide_folder(home).join("hooks.json")
}

fn configured(value: Option<&str>) -> Option<PathBuf> {
    value
        .map(str::trim)
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
}

/// TRAE CLI's own folder: `TRAECLI_HOME`, else `cli` in `TRAE_HOME`, else
/// in `.trae`.
pub fn cli_folder(home: &Path) -> PathBuf {
    cli_folder_from(
        home,
        std::env::var("TRAECLI_HOME").ok().as_deref(),
        std::env::var("TRAE_HOME").ok().as_deref(),
    )
}

pub fn cli_folder_from(home: &Path, cli_home: Option<&str>, trae_home: Option<&str>) -> PathBuf {
    configured(cli_home).unwrap_or_else(|| {
        configured(trae_home)
            .unwrap_or_else(|| ide_folder(home))
            .join("cli")
    })
}

pub fn cli_hooks(home: &Path) -> PathBuf {
    cli_folder(home).join("hooks.json")
}

/// The config that holds what the person trusted for the hooks of a TRAE
/// CLI folder: `traecli.toml` in the folder above it.
pub fn cli_config(folder: &Path) -> PathBuf {
    folder
        .parent()
        .map(Path::to_path_buf)
        .unwrap_or_default()
        .join("traecli.toml")
}

// MARK: Hooks

/// How long Trae waits for one event's hook, in seconds as it reads them:
/// TRAE CLI waits as long as the permission hook asks and holds `Interrupt`
/// to three seconds, as its trust hash counts it.
pub fn timeout(provider: Provider, event: &str) -> u64 {
    match event {
        "PermissionRequest" if provider == Provider::Traecli => claude::PERMISSION_TIMEOUT,
        "Interrupt" if provider == Provider::Traecli => 3,
        _ => super::hook_agents::installer::EVENT_TIMEOUT,
    }
}

// MARK: TRAE CLI's trust

/// TRAE CLI's timeout as it hashes it: `Interrupt` held to 3 seconds (1 when
/// unset), every other event 600 when unset. Unlike Codex it doesn't hold
/// `SessionEnd`.
pub fn trust_timeout(event: &str, value: Option<i64>) -> i64 {
    if event == "Interrupt" {
        value.unwrap_or(1).clamp(1, 3)
    } else {
        value.unwrap_or(600).max(1)
    }
}

/// The hash TRAE CLI trusts one command hook by: Codex's, over the timeout
/// as TRAE CLI holds it.
pub fn trust_hash(
    event: &str,
    matcher: Option<&str>,
    command: &str,
    timeout: Option<i64>,
    is_async: bool,
) -> String {
    codex_trust::hash_held(
        event,
        matcher,
        command,
        trust_timeout(event, timeout),
        is_async,
    )
}

/// The island's hooks in a TRAE CLI `hooks.json`, by the end of TRAE CLI's
/// key for each (`<event>:<group>:<handler>`, after the file's path), with
/// the hash each must be trusted by.
pub fn expected_trust(settings: &Value, marker: &str) -> BTreeMap<String, String> {
    let mut expected = BTreeMap::new();
    let Some(hooks) = settings.get("hooks").and_then(Value::as_object) else {
        return expected;
    };
    for (event, groups) in hooks {
        for (g, group) in groups.as_array().into_iter().flatten().enumerate() {
            let handlers = group.get("hooks").and_then(Value::as_array);
            for (h, handler) in handlers.into_iter().flatten().enumerate() {
                let Some(command) = handler.get("command").and_then(Value::as_str) else {
                    continue;
                };
                if !command.contains(marker) {
                    continue;
                }
                expected.insert(
                    format!("{}:{g}:{h}", codex_trust::snake(event)),
                    trust_hash(
                        event,
                        group.get("matcher").and_then(Value::as_str),
                        command,
                        handler.get("timeout").and_then(Value::as_i64),
                        handler
                            .get("async")
                            .and_then(Value::as_bool)
                            .unwrap_or(false),
                    ),
                );
            }
        }
    }
    expected
}

/// Whether TRAE CLI trusts every hook of the island's in the folder; None
/// when it holds none or can't be read. Its key names the file by the path
/// TRAE CLI was given, links unresolved, or resolved: either counts.
pub fn trusted(folder: &Path, app: &str) -> Option<bool> {
    let file = folder.join("hooks.json");
    let settings = claude::read(&file).ok()?;
    let expected = expected_trust(&settings, &claude::marker(app));
    if expected.is_empty() {
        return None;
    }
    let config = std::fs::read_to_string(cli_config(folder)).unwrap_or_default();
    Some(trusted_in(&file, &expected, &config))
}

/// Whether a `traecli.toml` trusts every expected hook of the file.
pub fn trusted_in(file: &Path, expected: &BTreeMap<String, String>, config: &str) -> bool {
    let state: HashMap<String, String> = codex_trust::trusted_hashes(config)
        .into_iter()
        .map(|(k, v)| (codex_trust::compared(&k), v))
        .collect();
    let paths = [
        file.to_string_lossy().into_owned(),
        codex_trust::real_path(file),
    ];
    expected.iter().all(|(key, hash)| {
        paths
            .iter()
            .any(|path| state.get(&codex_trust::compared(&format!("{path}:{key}"))) == Some(hash))
    })
}

// MARK: Answers

/// What TRAE CLI's permission hook prints: allow or deny. It takes no rule
/// from a hook, so Always stays in its own dialog.
pub fn reply(decision: &Decision) -> Option<Vec<u8>> {
    let body = match decision {
        Decision::Allow | Decision::AllowAlways => json!({"behavior": "allow"}),
        Decision::Deny => json!({"behavior": "deny", "message": DENY_MESSAGE}),
        Decision::Answer(_) | Decision::ApprovePlan(_) => return None,
    };
    serde_json::to_vec(
        &json!({"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision": body}}),
    )
    .ok()
}

/// How long the island holds a request before it lets TRAE CLI ask in its
/// own dialog: a little before the hook's own timeout.
pub const HOLD_LIMIT: f64 = (claude::PERMISSION_TIMEOUT - 15) as f64;

/// A TRAE CLI question or plan, shown from its tool's input and answered in
/// its terminal: no hook can answer either.
pub fn dialog(
    tool: &str,
    input: &Map<String, Value>,
    call: Option<&str>,
    cwd: Option<&str>,
    now: Time,
) -> Option<Permission> {
    let questions = if tool == QUESTION_TOOL {
        Question::questions_in(input).unwrap_or_default()
    } else {
        Vec::new()
    };
    if tool != PLAN_TOOL && questions.is_empty() {
        return None;
    }
    let id = call
        .map(str::to_owned)
        .unwrap_or_else(|| format!("{:x}", super::hook_agents::rand_id()));
    let full = tool_summary::permission_detail(tool, input);
    let summary = questions
        .first()
        .map(|q| tool_summary::clip(&q.question))
        .or_else(|| tool_summary::summary(tool, input));
    let mut permission = Permission::new(&id, tool, summary.as_deref(), false, now);
    permission.input_key = Some(tool_summary::input_key(tool, input));
    permission.questions = questions;
    if tool == PLAN_TOOL {
        permission.diffs = file_diff::diffs(tool, input, cwd);
    }
    permission.set_content(&full, true, Some(full.chars().count()));
    Some(permission)
}

/// Whether TRAE CLI asks this in its own terminal: a question or a plan,
/// which no hook answers.
pub fn asked_in_cli(asked: &Permission) -> bool {
    !asked.questions.is_empty() || asked.tool == PLAN_TOOL
}

// MARK: TRAE CLI's process

/// TRAE CLI's own process for a hook nothing above can name. On Windows it
/// runs each hook through PowerShell, which doesn't wait for this app, so
/// the shell is often gone by the time the island hears the hook (#317). The
/// `traex.exe` working in the session's folder is the session's.
#[cfg(windows)]
pub fn cli_process(cwd: &str) -> Option<i32> {
    use crate::hosts::process;
    let running: Vec<(u32, String, f64)> = process::pids_named("traex.exe")
        .into_iter()
        .filter_map(|pid| {
            let meta = process::metadata(pid)?;
            Some((pid, meta.cwd, process::started_at(pid).unwrap_or(0.0)))
        })
        .collect();
    cli_process_in(&running, cwd).and_then(|pid| i32::try_from(pid).ok())
}

/// Elsewhere TRAE CLI waits on its hooks, so the process above one is its.
#[cfg(not(windows))]
pub fn cli_process(_cwd: &str) -> Option<i32> {
    None
}

/// Of the running TRAE CLIs (pid, folder, start), the one in this folder,
/// the one started last when there are several. Windows names a folder
/// with either slash, in any case, with or without a closing one.
pub fn cli_process_in(running: &[(u32, String, f64)], cwd: &str) -> Option<u32> {
    let folder = |path: &str| {
        path.replace('/', "\\")
            .trim_end_matches('\\')
            .to_lowercase()
    };
    let wanted = folder(cwd);
    if wanted.is_empty() {
        return None;
    }
    running
        .iter()
        .filter(|(_, dir, _)| folder(dir) == wanted)
        .max_by(|a, b| a.2.total_cmp(&b.2))
        .map(|(pid, _, _)| *pid)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn decision(data: Option<Vec<u8>>) -> Value {
        let json: Value = data
            .and_then(|d| serde_json::from_slice(&d).ok())
            .unwrap_or(Value::Null);
        let output = &json["hookSpecificOutput"];
        if output["hookEventName"] == "PermissionRequest" {
            output["decision"].clone()
        } else {
            Value::Null
        }
    }

    #[test]
    fn allow_and_deny_in_claude_codes_words_nothing_else() {
        assert_eq!(
            decision(reply(&Decision::Allow)),
            json!({"behavior": "allow"})
        );
        assert_eq!(
            decision(reply(&Decision::AllowAlways)),
            json!({"behavior": "allow"})
        );
        assert_eq!(
            decision(reply(&Decision::Deny)),
            json!({"behavior": "deny", "message": DENY_MESSAGE})
        );
        assert!(reply(&Decision::Answer(Default::default())).is_none());
        assert!(HOLD_LIMIT > 60.0 && HOLD_LIMIT < claude::PERMISSION_TIMEOUT as f64);
    }

    #[test]
    fn its_folders_where_the_variables_move_them() {
        let home = Path::new("/home/a");
        let folder = cli_folder_from(home, None, None);
        assert_eq!(folder, home.join(".trae").join("cli"));
        assert_eq!(
            cli_folder_from(home, Some("/c"), Some("/t")),
            PathBuf::from("/c")
        );
        assert_eq!(
            cli_folder_from(home, None, Some("/t")),
            PathBuf::from("/t").join("cli")
        );
        assert_eq!(cli_folder_from(home, Some(" "), None), folder);
        assert_eq!(cli_config(&folder), home.join(".trae").join("traecli.toml"));
        assert_eq!(ide_hooks(home), home.join(".trae").join("hooks.json"));
        assert_eq!(editor_name(None), "Trae");
        assert_eq!(editor_name(Some("")), "Trae");
        assert_eq!(editor_name(Some("Trae CN")), "Trae CN");
    }

    #[test]
    fn its_timeouts_as_trae_reads_them() {
        use super::super::hook_agents::installer::EVENT_TIMEOUT;
        assert_eq!(
            timeout(Provider::Traecli, "PermissionRequest"),
            claude::PERMISSION_TIMEOUT
        );
        assert_eq!(timeout(Provider::Traecli, "Interrupt"), 3);
        assert_eq!(timeout(Provider::Traecli, "Stop"), EVENT_TIMEOUT);
        assert_eq!(timeout(Provider::Trae, "PreToolUse"), EVENT_TIMEOUT);
        assert_eq!(events(Provider::Trae), &IDE_EVENTS);
        assert_eq!(events(Provider::Traecli), &CLI_EVENTS);
    }

    #[test]
    fn the_hashes_trae_cli_trusts_by() {
        // Checked against the hashes TRAE CLI 0.219.0 wrote for these commands.
        let logger = "/usr/bin/python3 -I /tmp/ob317/hook/log.py cli2-";
        assert_eq!(
            trust_hash(
                "PreToolUse",
                Some("*"),
                &format!("{logger}PreToolUse"),
                Some(60),
                false
            ),
            "sha256:85825bc3d303762bba94be074834dd5b6e197bb0b9958ceeed4a138fc3c6908d"
        );
        assert_eq!(
            trust_hash(
                "SessionEnd",
                None,
                &format!("{logger}SessionEnd"),
                Some(60),
                false
            ),
            "sha256:289526f17abf1acf1596cafe7076d1714725bbde169bb381647b8d805662c2a0"
        );
        assert_eq!(
            trust_hash(
                "Interrupt",
                None,
                &format!("{logger}Interrupt"),
                Some(60),
                false
            ),
            "sha256:074bb618b390ffb991ec79a8678eaf3490c3595ad59a190403d41fed99fc8ef8"
        );
        // Unlike Codex, SessionEnd isn't held to three seconds.
        assert_eq!(trust_timeout("SessionEnd", Some(60)), 60);
        assert_eq!(trust_timeout("Interrupt", None), 1);
        assert_eq!(trust_timeout("Interrupt", Some(60)), 3);
        assert_eq!(trust_timeout("Stop", None), 600);
        assert_eq!(trust_timeout("Stop", Some(0)), 1);
    }

    #[test]
    fn trusted_by_either_path() {
        let settings = json!({"hooks": {"Stop": [{"hooks": [
            {"type": "command", "command": "x openbar-hook", "timeout": 5},
            {"type": "command", "command": "say done"},
        ]}]}});
        let expected = expected_trust(&settings, "openbar-hook");
        assert_eq!(expected.len(), 1);
        let (key, hash) = expected.iter().next().unwrap();
        assert_eq!(key, "stop:0:0");
        let file = Path::new("/nowhere/at/all/.trae/cli/hooks.json");
        let toml = format!(
            "model = \"m\"\n\n[hooks.state]\n\n[hooks.state.\"{}:{key}\"]\ntrusted_hash = \"{hash}\"\n",
            file.display()
        );
        assert!(trusted_in(file, &expected, &toml));
        assert!(!trusted_in(file, &expected, ""));
        let other = toml.replace(hash.as_str(), "sha256:00");
        assert!(!trusted_in(file, &expected, &other));
    }

    #[test]
    fn questions_and_plans_are_shown_and_asked_in_its_terminal() {
        let input = json!({"questions": [{
            "question": "Which color should the button be?", "header": "Color", "multiSelect": false,
            "options": [{"label": "Blue", "description": "Calm"}, {"label": "Green", "description": "Fresh"}],
        }]});
        let asked = dialog(
            QUESTION_TOOL,
            input.as_object().unwrap(),
            Some("call_q1"),
            None,
            1.0,
        )
        .unwrap();
        assert_eq!(asked.request_id, "call_q1");
        assert_eq!(
            asked.summary.as_deref(),
            Some("Which color should the button be?")
        );
        assert_eq!(
            asked.questions[0]
                .options
                .iter()
                .map(|o| o.label.as_str())
                .collect::<Vec<_>>(),
            vec!["Blue", "Green"]
        );
        assert!(asked_in_cli(&asked) && !asked.offers_always);
        let plan = dialog(
            PLAN_TOOL,
            json!({"plan": "1. Add the button"}).as_object().unwrap(),
            None,
            None,
            1.0,
        )
        .unwrap();
        assert!(asked_in_cli(&plan) && plan.detail.contains("Add the button"));
        assert!(!plan.request_id.is_empty());
        // A question with nothing to show isn't a card.
        assert!(dialog(QUESTION_TOOL, &Map::new(), None, None, 1.0).is_none());
        assert!(dialog("Bash", &Map::new(), None, None, 1.0).is_none());
        let tool = Permission::new("r", "Bash", None, false, 1.0);
        assert!(!asked_in_cli(&tool));
    }

    #[test]
    fn an_orphan_hook_is_the_cli_in_its_folder() {
        // As Windows lists them: the folder with its closing backslash.
        let running = vec![
            (10, r"C:\vors\other\".to_owned(), 5.0),
            (20, r"C:\Vors\T317\proj\".to_owned(), 7.0),
            (30, r"C:\vors\t317\proj\".to_owned(), 9.0),
            (40, r"C:\vors\t317\".to_owned(), 11.0),
        ];
        // The latest of the two in the folder, whatever its slashes or case.
        assert_eq!(cli_process_in(&running, r"C:\vors\t317\proj"), Some(30));
        assert_eq!(cli_process_in(&running, "c:/vors/t317/proj/"), Some(30));
        assert_eq!(
            cli_process_in(&running[..2], r"C:\vors\t317\proj"),
            Some(20)
        );
        // A parent or other folder isn't it; nor is a session with no folder.
        assert_eq!(cli_process_in(&running[..1], r"C:\vors\t317\proj"), None);
        assert_eq!(cli_process_in(&running, ""), None);
        assert_eq!(cli_process_in(&[], r"C:\vors\t317\proj"), None);
    }
}
