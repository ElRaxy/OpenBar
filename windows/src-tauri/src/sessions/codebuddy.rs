// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! Tencent's CodeBuddy (#319), as the Mac's AgentCodeBuddy.swift: CodeBuddy
//! Code (`codebuddy`, `cbc`) and the agent of the CodeBuddy IDE. Both run
//! hooks in Claude Code's format from `~/.codebuddy/settings.json`
//! (`%USERPROFILE%\.codebuddy` on Windows; `CODEBUDDY_CONFIG_DIR` moves the
//! folder, and CodeBuddy CN keeps the same one).
//!
//! CodeBuddy Code's permission hook runs before its own dialog shows, and
//! the dialog only opens once the hook answered nothing, with no time limit
//! but the hook's own: the island holds a tool's request and answers it, and
//! lets it go when the person opens the session to answer in CodeBuddy. A
//! question (`AskUserQuestion`) and a plan (`ExitPlanMode`) never reach that
//! hook: a `permission_prompt` note tells of them, the island reads what they
//! ask from the session's transcript and answers CodeBuddy's dialog with
//! keys. A no given in that dialog runs no hook: the transcript tells. The
//! IDE runs no permission hook; what it asks is answered in the IDE.

use std::collections::BTreeMap;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

use serde_json::{Map, Value, json};

use super::file_diff;
use super::hook_message::{DENY_MESSAGE, Decision};
use super::models::{Permission, Question, Time, tool_summary};
use super::qwen::Step;
use crate::hosts::Key;

/// Every event the island hears. `Notification` carries `permission_prompt`;
/// `StopFailure` ends a turn an error ended.
pub const EVENTS: [&str; 10] = [
    "SessionStart",
    "SessionEnd",
    "UserPromptSubmit",
    "PreToolUse",
    "PostToolUse",
    "PostToolUseFailure",
    "PermissionRequest",
    "Notification",
    "Stop",
    "StopFailure",
];

pub const QUESTION_TOOL: &str = "AskUserQuestion";
pub const PLAN_TOOL: &str = tool_summary::PLAN_TOOL;

/// What CodeBuddy Code's hooks name as their client; the IDE's agent names
/// itself `CodeBuddyIDE`.
pub const CLI_CLIENT: &str = "CLI";

/// The IDE agent's question tool (AgentCodeBuddy.ideQuestionTools). It shows
/// the question and returns at once, both its tool hooks with it, and the IDE
/// then waits: the answer comes as the next prompt, with no `Stop` between.
pub fn ide_question(tool: &str) -> bool {
    tool == "ask_followup_question" || tool == QUESTION_TOOL
}

/// What a session of CodeBuddy's agent in an editor is shown as running in
/// when the editor can't be told: the CodeBuddy IDE, or VS Code or a
/// JetBrains IDE with CodeBuddy's plugin, all of which run the same hooks.
pub const IDE_NAME: &str = "CodeBuddy";

/// The editor a session of CodeBuddy's agent runs in, by its window's app.
pub fn editor_name(host_name: Option<&str>) -> String {
    match host_name {
        Some(name) if !name.is_empty() => name.replace("Visual Studio Code", "VS Code"),
        _ => IDE_NAME.to_owned(),
    }
}

/// Whether CodeBuddy asks about the tool in its own dialog, never through the hook.
pub fn asked_in_dialog(tool: &str) -> bool {
    tool == QUESTION_TOOL || tool == PLAN_TOOL
}

/// The model as CodeBuddy shows it: its "Auto" choice is named
/// `default-model` in its hooks.
pub fn model_name(id: &str) -> String {
    if id == "default-model" {
        "Auto".to_owned()
    } else {
        id.to_owned()
    }
}

// MARK: Places

/// CodeBuddy's folder: `CODEBUDDY_CONFIG_DIR`, or `.codebuddy` in the home.
pub fn folder(home: &Path) -> PathBuf {
    folder_from(home, std::env::var("CODEBUDDY_CONFIG_DIR").ok().as_deref())
}

pub fn folder_from(home: &Path, configured: Option<&str>) -> PathBuf {
    configured
        .map(str::trim)
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home.join(".codebuddy"))
}

pub fn settings(home: &Path) -> PathBuf {
    folder(home).join("settings.json")
}

// MARK: Hooks

/// What the permission hook prints: allow or deny. CodeBuddy takes no rule
/// from a hook, so Always is never offered.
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

/// How long the island holds a request before CodeBuddy asks in its own
/// dialog: a little before the hook's own timeout, which CodeBuddy keeps.
pub const HOLD_LIMIT: f64 = (crate::hooks::installer::PERMISSION_TIMEOUT - 15) as f64;

// MARK: Dialogs

/// The tool a `permission_prompt` note asks about: "needs your permission
/// to use AskUserQuestion".
pub fn noted_tool(message: Option<&str>) -> Option<String> {
    let message = message?;
    let at = message.rfind("permission to use ")?;
    let tool = message[at + "permission to use ".len()..].trim();
    (!tool.is_empty()).then(|| tool.to_owned())
}

/// The question or plan CodeBuddy's dialog shows, read from the last call
/// of `tool` in the session's transcript, where CodeBuddy writes it before
/// asking. Only the transcript's end is read.
pub fn asked(tool: &str, transcript: &Path, cwd: Option<&str>, now: Time) -> Option<Permission> {
    if !asked_in_dialog(tool) {
        return None;
    }
    let (call, mut input) = last_call(tool, transcript)?;
    if tool == QUESTION_TOOL {
        let questions = Question::questions_in(&input)?;
        let full = tool_summary::permission_detail(tool, &input);
        let mut permission = Permission::new(
            &call,
            tool,
            questions
                .first()
                .map(|q| tool_summary::clip(&q.question))
                .as_deref(),
            false,
            now,
        );
        permission.input_key = Some(tool_summary::input_key(tool, &input));
        permission.questions = questions;
        permission.set_content(&full, true, Some(full.chars().count()));
        return Some(permission);
    }
    if input
        .get("plan")
        .and_then(Value::as_str)
        .is_none_or(str::is_empty)
        && let Some(text) = plan_text(transcript, std::time::SystemTime::now())
    {
        input.insert("plan".into(), Value::String(text));
    }
    let full = tool_summary::permission_detail(tool, &input);
    let mut permission = Permission::new(
        &call,
        tool,
        tool_summary::summary(tool, &input).as_deref(),
        false,
        now,
    );
    permission.input_key = Some(tool_summary::input_key(tool, &input));
    permission.diffs = file_diff::diffs(tool, &input, cwd);
    permission.set_content(&full, true, Some(full.chars().count()));
    Some(permission)
}

/// The plan CodeBuddy wrote for a session in plan mode, which its
/// `ExitPlanMode` call doesn't carry: the newest file in the `plans` folder
/// beside `projects`, written within the last hour.
pub fn plan_text(transcript: &Path, now: std::time::SystemTime) -> Option<String> {
    // <folder>/projects/<project>/<session>.jsonl → <folder>/plans
    let plans = transcript.parent()?.parent()?.parent()?.join("plans");
    let newest = std::fs::read_dir(plans)
        .ok()?
        .flatten()
        .filter(|e| e.path().extension().and_then(|x| x.to_str()) == Some("md"))
        .filter_map(|e| {
            let modified = e.metadata().ok()?.modified().ok()?;
            let age = now.duration_since(modified).unwrap_or_default();
            (age.as_secs() < 3600).then(|| (e.path(), modified))
        })
        .max_by_key(|(_, modified)| *modified)?;
    let text = std::fs::read_to_string(newest.0).ok()?;
    (!text.trim().is_empty()).then_some(text)
}

/// Whether the request is answered in CodeBuddy's own dialog, by keys: a
/// question or a plan; a tool's too once its hook was let go (`in_dialog`).
pub fn answered_by_keys(asked: &Permission) -> bool {
    !asked.questions.is_empty() || asked.tool == PLAN_TOOL
}

/// The keys that answer CodeBuddy's own dialog (AgentCodeBuddy.keys). A
/// tool's dialog takes its choice's number at once: 1 allows, 2 allows for
/// the session, 3 says no. A plan's takes 1 to go ahead and 2 to keep
/// planning. A question's opens on its first choice: Down to the one picked,
/// Return takes it and moves on; in a multiple choice Return ticks the
/// choice under the cursor, and "Submit", two below the last choice, moves
/// on. A typed answer goes on "Type something", after the choices. Every
/// question ends on a review whose "Submit answers" is picked: one more
/// Return. CodeBuddy reads one key a burst, so each goes on its own.
pub fn keys(decision: &Decision, asked: &Permission, in_dialog: bool) -> Option<Vec<Step>> {
    if asked.tool == PLAN_TOOL {
        return match decision {
            Decision::Allow | Decision::AllowAlways | Decision::ApprovePlan(_) => {
                Some(vec![Step::Key(Key::Digit(1))])
            }
            Decision::Deny => Some(vec![Step::Key(Key::Digit(2))]),
            Decision::Answer(_) => None,
        };
    }
    if !asked.questions.is_empty() {
        return match decision {
            Decision::Deny => Some(vec![Step::Key(Key::Escape)]),
            Decision::Answer(answers) => question_keys(answers, &asked.questions),
            _ => None,
        };
    }
    if !in_dialog {
        return None;
    }
    match decision {
        Decision::Allow => Some(vec![Step::Key(Key::Digit(1))]),
        Decision::AllowAlways => Some(vec![Step::Key(Key::Digit(2))]),
        Decision::Deny => Some(vec![Step::Key(Key::Digit(3))]),
        _ => None,
    }
}

/// Each question's answer as keys, in the dialog's order, and the review's Submit.
pub fn question_keys(
    answers: &BTreeMap<String, Vec<String>>,
    questions: &[Question],
) -> Option<Vec<Step>> {
    if questions.is_empty() {
        return None;
    }
    let mut steps = Vec::new();
    for question in questions {
        let given = answers.get(&question.question).or_else(|| {
            (questions.len() == 1 && answers.len() == 1)
                .then(|| answers.values().next())
                .flatten()
        });
        let picked: Vec<&String> = given?.iter().filter(|p| !p.is_empty()).collect();
        let first = *picked.first()?;
        let labels: Vec<&str> = question.options.iter().map(|o| o.label.as_str()).collect();
        if question.multi_select {
            // Only its choices: a typed answer beside ticks isn't one the keys can give.
            let mut indices = Vec::new();
            for label in &picked {
                indices.push(labels.iter().position(|l| l == label)?);
            }
            indices.sort_unstable();
            indices.dedup();
            let mut at = 0;
            for index in indices {
                steps.extend(std::iter::repeat_n(Step::Key(Key::Down), index - at));
                steps.push(Step::Key(Key::Enter));
                at = index;
            }
            // "Submit" sits under "Type something", which follows the choices.
            steps.extend(std::iter::repeat_n(
                Step::Key(Key::Down),
                labels.len() + 1 - at,
            ));
            steps.push(Step::Key(Key::Enter));
        } else if let Some(index) = labels.iter().position(|l| l == first) {
            steps.extend(std::iter::repeat_n(Step::Key(Key::Down), index));
            steps.push(Step::Key(Key::Enter));
        } else {
            // Typed on "Type something", which follows the choices, then sent with its Return.
            steps.extend(std::iter::repeat_n(Step::Key(Key::Down), labels.len()));
            steps.push(Step::Text(first.clone()));
        }
        steps.push(Step::Wait(300));
    }
    // The review's "Submit answers", already picked.
    steps.push(Step::Key(Key::Enter));
    Some(steps)
}

// MARK: Transcript

/// The transcript's last records, newest last, from at most `limit` bytes
/// of its end; a record cut at the window's edge is left out.
pub fn tail(path: &Path, limit: u64) -> Vec<Map<String, Value>> {
    let Ok(mut file) = std::fs::File::open(path) else {
        return Vec::new();
    };
    let size = file.metadata().map(|m| m.len()).unwrap_or(0);
    let start = size.saturating_sub(limit);
    if file.seek(SeekFrom::Start(start)).is_err() {
        return Vec::new();
    }
    let mut data = Vec::new();
    if file.read_to_end(&mut data).is_err() {
        return Vec::new();
    }
    tail_in(&String::from_utf8_lossy(&data), start > 0)
}

pub fn tail_in(text: &str, cut: bool) -> Vec<Map<String, Value>> {
    let mut lines: Vec<&str> = text.lines().filter(|l| !l.trim().is_empty()).collect();
    if cut && !lines.is_empty() {
        lines.remove(0);
    }
    lines
        .into_iter()
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .filter_map(|v| v.as_object().cloned())
        .collect()
}

/// The last call of `tool` in the transcript: its id and its arguments.
pub fn last_call(tool: &str, transcript: &Path) -> Option<(String, Map<String, Value>)> {
    last_call_in(tool, &tail(transcript, 262_144))
}

pub fn last_call_in(
    tool: &str,
    records: &[Map<String, Value>],
) -> Option<(String, Map<String, Value>)> {
    let record = records.iter().rev().find(|r| {
        r.get("type").and_then(Value::as_str) == Some("function_call")
            && r.get("name").and_then(Value::as_str) == Some(tool)
    })?;
    let id = record
        .get("callId")
        .or_else(|| record.get("id"))
        .and_then(Value::as_str)
        .map(str::to_owned)
        .unwrap_or_else(|| format!("{:x}", super::hook_agents::rand_id()));
    let input = match record.get("arguments") {
        Some(Value::String(text)) => serde_json::from_str::<Value>(text)
            .ok()
            .and_then(|v| v.as_object().cloned())
            .unwrap_or_default(),
        Some(Value::Object(map)) => map.clone(),
        _ => Map::new(),
    };
    Some((id, input))
}

/// Whether the session's last call ended unanswered: the person said no in
/// CodeBuddy's dialog, or cancelled a question or a plan there. CodeBuddy
/// runs no hook for that; its transcript records the call's result as
/// incomplete, and nothing after it.
pub fn declined(transcript: &Path) -> bool {
    declined_in(&tail(transcript, 65_536))
}

pub fn declined_in(records: &[Map<String, Value>]) -> bool {
    for record in records.iter().rev() {
        match record.get("type").and_then(Value::as_str) {
            Some("file-history-snapshot" | "session-meta" | "summary") => continue,
            Some("function_call_result") => {
                return record.get("status").and_then(Value::as_str) == Some("incomplete");
            }
            _ => return false,
        }
    }
    false
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sessions::models::QuestionOption;

    fn option(label: &str) -> QuestionOption {
        QuestionOption {
            label: label.into(),
            ..Default::default()
        }
    }

    fn question(text: &str, labels: &[&str], multi: bool) -> Question {
        Question {
            question: text.into(),
            header: None,
            options: labels.iter().map(|l| option(l)).collect(),
            multi_select: multi,
        }
    }

    fn asked(tool: &str, questions: Vec<Question>) -> Permission {
        let mut p = Permission::new("r", tool, None, false, 0.0);
        p.questions = questions;
        p
    }

    fn answer(pairs: &[(&str, &[&str])]) -> Decision {
        Decision::Answer(
            pairs
                .iter()
                .map(|(q, a)| (q.to_string(), a.iter().map(|s| s.to_string()).collect()))
                .collect(),
        )
    }

    const D: Step = Step::Key(Key::Down);
    const E: Step = Step::Key(Key::Enter);

    #[test]
    fn a_question_is_answered_by_arrows_then_submitted() {
        let q = "Which color should the button be?";
        let one = asked(QUESTION_TOOL, vec![question(q, &["Blue", "Green"], false)]);
        assert_eq!(
            keys(&answer(&[(q, &["Blue"])]), &one, false),
            Some(vec![E, Step::Wait(300), E])
        );
        assert_eq!(
            keys(&answer(&[(q, &["Green"])]), &one, false),
            Some(vec![D, E, Step::Wait(300), E])
        );
        assert_eq!(
            keys(&answer(&[(q, &["Purple"])]), &one, false),
            Some(vec![D, D, Step::Text("Purple".into()), Step::Wait(300), E])
        );
        assert_eq!(
            keys(&Decision::Deny, &one, false),
            Some(vec![Step::Key(Key::Escape)])
        );
        assert_eq!(keys(&Decision::Allow, &one, false), None);
        assert_eq!(keys(&answer(&[]), &one, false), None);
    }

    #[test]
    fn ticks_take_return_and_submit_moves_on() {
        let q = "Which checks should run?";
        let checks = asked(
            QUESTION_TOOL,
            vec![question(q, &["Lint", "Tests", "Build"], true)],
        );
        assert_eq!(
            keys(&answer(&[(q, &["Build"])]), &checks, false),
            Some(vec![D, D, E, D, D, E, Step::Wait(300), E])
        );
        assert_eq!(
            keys(&answer(&[(q, &["Lint", "Build"])]), &checks, false),
            Some(vec![E, D, D, E, D, D, E, Step::Wait(300), E])
        );
        assert_eq!(keys(&answer(&[(q, &["Mine"])]), &checks, false), None);
        let two = asked(
            QUESTION_TOOL,
            vec![
                question("Which color?", &["Blue", "Green"], false),
                question("Which size?", &["Small", "Large"], false),
            ],
        );
        assert_eq!(
            keys(
                &answer(&[("Which color?", &["Green"]), ("Which size?", &["Large"])]),
                &two,
                false
            ),
            Some(vec![D, E, Step::Wait(300), D, E, Step::Wait(300), E])
        );
        assert_eq!(
            keys(&answer(&[("Which color?", &["Green"])]), &two, false),
            None
        );
    }

    #[test]
    fn plans_and_tool_dialogs_take_numbers() {
        let plan = asked(PLAN_TOOL, Vec::new());
        assert_eq!(
            keys(&Decision::Allow, &plan, false),
            Some(vec![Step::Key(Key::Digit(1))])
        );
        assert_eq!(
            keys(&Decision::Deny, &plan, false),
            Some(vec![Step::Key(Key::Digit(2))])
        );
        let tool = asked("Bash", Vec::new());
        assert_eq!(keys(&Decision::Allow, &tool, false), None);
        assert!(!answered_by_keys(&tool) && answered_by_keys(&plan));
        assert_eq!(
            keys(&Decision::Allow, &tool, true),
            Some(vec![Step::Key(Key::Digit(1))])
        );
        assert_eq!(
            keys(&Decision::AllowAlways, &tool, true),
            Some(vec![Step::Key(Key::Digit(2))])
        );
        assert_eq!(
            keys(&Decision::Deny, &tool, true),
            Some(vec![Step::Key(Key::Digit(3))])
        );
    }

    #[test]
    fn the_hook_answers_allow_or_deny_only() {
        let body = |d: &Decision| -> Value {
            serde_json::from_slice::<Value>(&reply(d).unwrap()).unwrap()["hookSpecificOutput"]
                ["decision"]
                .clone()
        };
        assert_eq!(body(&Decision::Allow), json!({"behavior": "allow"}));
        assert_eq!(body(&Decision::AllowAlways), json!({"behavior": "allow"}));
        assert_eq!(
            body(&Decision::Deny),
            json!({"behavior": "deny", "message": DENY_MESSAGE})
        );
        assert!(reply(&answer(&[])).is_none());
        assert!(
            HOLD_LIMIT > 60.0 && HOLD_LIMIT < crate::hooks::installer::PERMISSION_TIMEOUT as f64
        );
    }

    #[test]
    fn the_transcript_tells_what_is_asked_and_a_no() {
        let records = tail_in(
            concat!(
                r#"{"type":"message","role":"user","content":[{"type":"input_text","text":"ask"}]}"#,
                "\n",
                r#"{"type":"function_call","callId":"call_671","name":"AskUserQuestion","arguments":"{\"questions\":[{\"question\":\"Which color?\",\"header\":\"Color\",\"multiSelect\":false,\"options\":[{\"label\":\"Blue\"},{\"label\":\"Green\"}]}]}"}"#,
                "\n"
            ),
            false,
        );
        let (id, input) = last_call_in(QUESTION_TOOL, &records).unwrap();
        assert_eq!(id, "call_671");
        assert_eq!(Question::questions_in(&input).unwrap()[0].options.len(), 2);
        assert!(last_call_in("Bash", &records).is_none());
        assert!(!declined_in(&records));
        let no = tail_in(
            concat!(
                r#"{"type":"function_call_result","callId":"c","name":"Bash","status":"incomplete"}"#,
                "\n",
                r#"{"type":"file-history-snapshot","messageId":"m"}"#,
                "\n"
            ),
            false,
        );
        assert!(declined_in(&no));
        let ran = tail_in(
            r#"{"type":"function_call_result","callId":"c","name":"Bash","status":"completed"}"#,
            false,
        );
        assert!(!declined_in(&ran));
        let after = tail_in(
            concat!(
                r#"{"type":"function_call_result","status":"incomplete"}"#,
                "\n",
                r#"{"type":"message","role":"assistant","status":"completed"}"#
            ),
            false,
        );
        assert!(!declined_in(&after));
        // A record cut at the window's edge isn't read.
        assert_eq!(tail_in("{\"cut\n{\"type\":\"x\"}\n", true).len(), 1);
    }

    #[test]
    fn a_question_or_plan_is_read_from_the_file() {
        let dir =
            std::env::temp_dir().join(format!("cb-{:x}", super::super::hook_agents::rand_id()));
        let project = dir.join("projects").join("p");
        std::fs::create_dir_all(&project).unwrap();
        std::fs::create_dir_all(dir.join("plans")).unwrap();
        std::fs::write(
            dir.join("plans").join("x.md"),
            "## Plan\n\n1. Add a button.",
        )
        .unwrap();
        let log = project.join("s.jsonl");
        std::fs::write(
            &log,
            r#"{"type":"function_call","callId":"call_ab","name":"ExitPlanMode","arguments":"{}"}"#,
        )
        .unwrap();
        let plan = super::asked(PLAN_TOOL, &log, Some("/w"), 1.0).unwrap();
        assert!(plan.detail.contains("Add a button"));
        assert!(plan.plan_modes.is_empty());
        assert!(super::asked("Bash", &log, None, 1.0).is_none());
        assert!(super::asked(QUESTION_TOOL, &dir.join("nope.jsonl"), None, 1.0).is_none());
        std::fs::remove_dir_all(dir).ok();
    }

    #[test]
    fn notes_name_the_tool_and_places() {
        assert_eq!(
            noted_tool(Some("needs your permission to use ExitPlanMode")).as_deref(),
            Some("ExitPlanMode")
        );
        assert_eq!(noted_tool(Some("Claude needs your attention")), None);
        assert_eq!(noted_tool(None), None);
        assert_eq!(model_name("default-model"), "Auto");
        assert_eq!(model_name("hy3"), "hy3");
        let home = Path::new("/home/a");
        assert_eq!(folder_from(home, None), home.join(".codebuddy"));
        assert_eq!(folder_from(home, Some(" ")), home.join(".codebuddy"));
        assert_eq!(folder_from(home, Some("/c")), PathBuf::from("/c"));
    }
}
