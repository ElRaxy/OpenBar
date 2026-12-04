// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! MiniMax Code CLI (`mcode`, #320), as the Mac's AgentMiniMax.swift. It runs
//! command hooks in Claude Code's shape from `hooks.json` in its data folder
//! (`MINIMAX_DATA_DIR`, else `MAVIS_DATA_DIR`, else `.minimax` in the home),
//! with the agent's own process as the hooks' parent. The file only runs
//! while its top-level `enabled` is true.
//!
//! Its permission hook runs before its own dialog shows, and the dialog only
//! opens once the hook answered nothing; it gives a hook at most ten seconds.
//! So the island holds a tool's request for a few seconds, answers it when
//! the person does, and lets it go before MiniMax would give up on it: then
//! the dialog shows in the terminal and the island answers it with keys, or
//! the row says to answer it in MiniMax. A question (`ask_user`) and a plan
//! review (`ExitPlanMode`) reach no permission hook: their tool hooks and
//! `Stop` come at once and MiniMax waits in its own dialog, answered by keys
//! too. A question dismissed or a plan skipped there runs no hook: MiniMax's
//! store tells.

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use serde_json::{Map, Value, json};

use super::file_diff;
use super::hook_message::{DENY_MESSAGE, Decision};
use super::models::{Permission, Question, Time, tool_summary};
use super::qwen::Step;
use crate::hosts::Key;

/// The events the island hears. MiniMax runs no `SessionEnd` when the person
/// quits: a session leaves the list with its process.
pub const EVENTS: [&str; 7] = [
    "SessionStart",
    "SessionEnd",
    "UserPromptSubmit",
    "PreToolUse",
    "PermissionRequest",
    "PostToolUse",
    "Stop",
];

pub const QUESTION_TOOL: &str = "ask_user";
pub const PLAN_TOOL: &str = tool_summary::PLAN_TOOL;
/// The tool that runs a program of other tools, each heard on its own.
pub const PROGRAM_TOOL: &str = "run_code";

/// MiniMax gives a hook at most ten seconds.
pub const PERMISSION_TIMEOUT: u64 = 10;

/// How long the island holds a request before MiniMax asks in its own
/// dialog: a little before MiniMax stops waiting on the hook.
pub const HOLD_LIMIT: f64 = 8.0;

/// Whether MiniMax asks about the tool in its own dialog, never through the hook.
pub fn asked_in_dialog(tool: &str) -> bool {
    tool == QUESTION_TOOL || tool == PLAN_TOOL
}

// MARK: Places

/// MiniMax's data folder.
pub fn folder(home: &Path) -> PathBuf {
    folder_from(
        home,
        std::env::var("MINIMAX_DATA_DIR").ok().as_deref(),
        std::env::var("MAVIS_DATA_DIR").ok().as_deref(),
    )
}

pub fn folder_from(home: &Path, minimax: Option<&str>, mavis: Option<&str>) -> PathBuf {
    [minimax, mavis]
        .into_iter()
        .flatten()
        .map(str::trim)
        .find(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home.join(".minimax"))
}

pub fn hooks(home: &Path) -> PathBuf {
    folder(home).join("hooks.json")
}

/// Where MiniMax's installer keeps it, with its launcher in `bin`.
pub fn install_folder(home: &Path) -> PathBuf {
    std::env::var("MCODE_INSTALL_DIR")
        .ok()
        .map(|v| v.trim().to_owned())
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home.join(".minimax-code"))
}

/// The island's hooks after the person's own. MiniMax runs none of the file
/// while its `enabled` isn't true; when the island turns it on, the person's
/// own hooks, which were off with it, are each turned off by their own
/// `enabled`, as MiniMax's own hook editor does.
pub fn installing(
    document: &Value,
    events: &[&str],
    entry: &dyn Fn(&str) -> Value,
    is_ours: &dyn Fn(&Value) -> bool,
) -> Value {
    let mut out = document.as_object().cloned().unwrap_or_default();
    let mut hooks = out
        .get("hooks")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    // The island's own come out first.
    for value in hooks.values_mut() {
        if let Some(groups) = value.as_array_mut() {
            for group in groups.iter_mut() {
                if let Some(entries) = group.get_mut("hooks").and_then(Value::as_array_mut) {
                    entries.retain(|e| !is_ours(e));
                }
            }
            groups.retain(|g| {
                g.get("hooks")
                    .and_then(Value::as_array)
                    .is_none_or(|e| !e.is_empty())
            });
        }
    }
    hooks.retain(|_, v| v.as_array().is_none_or(|g| !g.is_empty()));
    if out.get("enabled").and_then(Value::as_bool) != Some(true) {
        for value in hooks.values_mut() {
            for group in value.as_array_mut().into_iter().flatten() {
                for entry in group
                    .get_mut("hooks")
                    .and_then(Value::as_array_mut)
                    .into_iter()
                    .flatten()
                {
                    if let Some(entry) = entry.as_object_mut() {
                        entry.insert("enabled".into(), Value::Bool(false));
                    }
                }
            }
        }
        out.insert("enabled".into(), Value::Bool(true));
    }
    for event in events {
        let mut group = Map::new();
        if matches!(*event, "PreToolUse" | "PostToolUse" | "PermissionRequest") {
            group.insert("matcher".into(), json!("*"));
        }
        group.insert("hooks".into(), json!([entry(event)]));
        let list = hooks.entry(event.to_string()).or_insert_with(|| json!([]));
        if let Some(list) = list.as_array_mut() {
            list.push(Value::Object(group));
        }
    }
    out.insert("hooks".into(), Value::Object(hooks));
    Value::Object(out)
}

/// What the permission hook prints: allow or deny. MiniMax takes no rule from
/// a hook, so Always is only offered in its own dialog.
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

// MARK: Tools

/// MiniMax's read and write name their file `path`.
pub fn claude_input(raw: &str, input: &Map<String, Value>) -> Map<String, Value> {
    let mut out = input.clone();
    if matches!(raw, "read" | "write")
        && !out.contains_key("file_path")
        && let Some(path) = input.get("path").and_then(Value::as_str)
    {
        out.insert("file_path".into(), Value::String(path.to_owned()));
    }
    out
}

/// Whether a tool's result says it failed: MiniMax marks `isError`, or a
/// command's run that didn't succeed.
pub fn failed(response: Option<&Value>) -> bool {
    let Some(response) = response.and_then(Value::as_object) else {
        return false;
    };
    if response.get("isError").and_then(Value::as_bool) == Some(true) {
        return true;
    }
    response
        .get("details")
        .and_then(|d| d.pointer("/execution/status"))
        .and_then(Value::as_str)
        .is_some_and(|s| s != "succeeded")
}

// MARK: Questions and plans

/// The questions of an `ask_user` call: one to four steps, each with two to
/// four options, single or multiple choice.
pub fn questions(input: &Map<String, Value>) -> Option<Vec<Question>> {
    let steps = input.get("steps")?.as_array()?;
    let list: Vec<Value> = steps
        .iter()
        .map(|step| {
            let mut item = json!({
                "question": step.get("question").and_then(Value::as_str).unwrap_or(""),
                "options": step.get("options").cloned().unwrap_or(json!([])),
                "multiSelect": step.get("selectionMode").and_then(Value::as_str) == Some("multiple"),
            });
            if let Some(header) = step.get("header").and_then(Value::as_str) {
                item["header"] = json!(header);
            }
            item
        })
        .collect();
    let mut claude = Map::new();
    claude.insert("questions".into(), Value::Array(list));
    Question::questions_in(&claude).filter(|q| !q.is_empty())
}

/// MiniMax's request ids: `ask_` and hex digits, which can sit in a query as they are.
pub fn is_request_id(id: &str) -> bool {
    id.starts_with("ask_")
        && id.len() <= 64
        && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '_')
}

/// The id MiniMax gives a question or a plan it waits on, from its tool's result.
pub fn wait_id(response: Option<&Value>) -> Option<String> {
    let details = response?.get("details")?;
    if details.get("waiting_for_user").and_then(Value::as_bool) != Some(true) {
        return None;
    }
    details
        .get("request_id")
        .or_else(|| details.get("requestId"))
        .and_then(Value::as_str)
        .filter(|id| is_request_id(id))
        .map(str::to_owned)
}

/// The question an `ask_user` call asks, once MiniMax waits on it.
pub fn asked_questions(input: &Map<String, Value>, request: &str, now: Time) -> Option<Permission> {
    let questions = questions(input)?;
    let claude = json!({"questions": questions.iter().map(|q| json!({
        "question": q.question,
        "header": q.header.clone().unwrap_or_default(),
        "multiSelect": q.multi_select,
        "options": q.options.iter().map(|o| json!({"label": o.label, "description": o.description.clone().unwrap_or_default()})).collect::<Vec<_>>(),
    })).collect::<Vec<_>>()});
    let claude = claude.as_object().cloned().unwrap_or_default();
    let tool = super::codebuddy::QUESTION_TOOL;
    let full = tool_summary::permission_detail(tool, &claude);
    let mut permission = Permission::new(
        request,
        tool,
        questions
            .first()
            .map(|q| tool_summary::clip(&q.question))
            .as_deref(),
        false,
        now,
    );
    permission.input_key = Some(tool_summary::input_key(tool, &claude));
    permission.questions = questions;
    permission.set_content(&full, true, Some(full.chars().count()));
    Some(permission)
}

/// The plan MiniMax asks the person to review, read from the file its result
/// names (`artifacts/plan.md` in the session's folder).
pub fn asked_plan(path: Option<&str>, request: &str, cwd: Option<&str>, now: Time) -> Permission {
    let mut input = Map::new();
    if let Some(text) = path.and_then(|p| plan_text(Path::new(p))) {
        input.insert("plan".into(), Value::String(text));
    }
    let full = tool_summary::permission_detail(PLAN_TOOL, &input);
    let mut permission = Permission::new(
        request,
        PLAN_TOOL,
        tool_summary::summary(PLAN_TOOL, &input).as_deref(),
        false,
        now,
    );
    permission.input_key = Some(tool_summary::input_key(PLAN_TOOL, &input));
    permission.diffs = file_diff::diffs(PLAN_TOOL, &input, cwd);
    permission.set_content(&full, true, Some(full.chars().count()));
    permission
}

/// A plan file's text, at most 256 KB of it; only a `plan.md` is read.
pub fn plan_text(path: &Path) -> Option<String> {
    use std::io::Read;
    if path.file_name().and_then(|n| n.to_str()) != Some("plan.md") {
        return None;
    }
    let mut data = Vec::new();
    std::fs::File::open(path)
        .ok()?
        .take(262_144)
        .read_to_end(&mut data)
        .ok()?;
    let text = String::from_utf8_lossy(&data).into_owned();
    (!text.trim().is_empty()).then_some(text)
}

/// Whether the request is answered in MiniMax's own dialog, by keys: a
/// question or a plan; a tool's too once its hook was let go (`in_dialog`).
pub fn answered_by_keys(asked: &Permission) -> bool {
    waits_after_stop(Some(asked))
}

/// Whether MiniMax waits in a dialog its tool hooks and `Stop` came before:
/// a question's or a plan's.
pub fn waits_after_stop(asked: Option<&Permission>) -> bool {
    asked.is_some_and(|a| !a.questions.is_empty() || a.tool == PLAN_TOOL)
}

/// The keys that answer MiniMax's own dialog (AgentMiniMax.keys). A tool's
/// dialog takes a number at once: 1 allows, 2 allows from now on; Escape says
/// no (its 3 opens a field for guidance first). A question's dialog takes a
/// choice's number at once and moves to the next question, or sends on the
/// last; in a multiple choice a number ticks it and Return sends. A typed
/// answer goes on "Other…", the number after the choices. Escape asks
/// whether to cancel, and Return says yes. A plan's review opens on "Agree
/// and start implementation": Return takes it, Escape skips.
pub fn keys(decision: &Decision, asked: &Permission, in_dialog: bool) -> Option<Vec<Step>> {
    if asked.tool == PLAN_TOOL {
        return match decision {
            Decision::Allow | Decision::AllowAlways | Decision::ApprovePlan(_) => {
                Some(vec![Step::Key(Key::Enter)])
            }
            Decision::Deny => Some(vec![Step::Key(Key::Escape)]),
            Decision::Answer(_) => None,
        };
    }
    if !asked.questions.is_empty() {
        return match decision {
            Decision::Deny => Some(vec![Step::Key(Key::Escape), Step::Key(Key::Enter)]),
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
        Decision::Deny => Some(vec![Step::Key(Key::Escape)]),
        _ => None,
    }
}

/// Each question's answer as keys, in the dialog's order.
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
        if labels.len() >= 9 {
            return None;
        }
        if question.multi_select {
            // Only its choices: a typed answer beside ticks isn't one the keys can give.
            let mut indices = Vec::new();
            for label in &picked {
                indices.push(labels.iter().position(|l| l == label)?);
            }
            indices.sort_unstable();
            indices.dedup();
            for index in indices {
                steps.push(Step::Key(Key::Digit(index as u8 + 1)));
            }
            steps.push(Step::Key(Key::Enter));
        } else if let Some(index) = labels.iter().position(|l| l == first) {
            steps.push(Step::Key(Key::Digit(index as u8 + 1)));
        } else {
            // Typed on "Other…", the number after the choices, then sent with its Return.
            steps.push(Step::Key(Key::Digit(labels.len() as u8 + 1)));
            steps.push(Step::Text(first.clone()));
        }
        steps.push(Step::Wait(300));
    }
    Some(steps)
}

// MARK: Store

/// MiniMax's store, where it keeps what each question and plan review became.
pub fn store(folder: &Path) -> PathBuf {
    folder
        .join("v2")
        .join("sqlite")
        .join("runtime-state.sqlite")
}

/// Whether MiniMax no longer waits on its question or plan review: the
/// person answered, skipped or dismissed it in MiniMax. A dismissed question
/// and a skipped plan run no hook, so only its store tells; anything but
/// `pending` there is closed. Only that request's status is read.
pub fn closed(request: &str, folder: &Path) -> bool {
    if !is_request_id(request) {
        return false;
    }
    let sql =
        format!("SELECT status FROM questionnaire_requests WHERE request_id = '{request}' LIMIT 1");
    super::goose::db::rows(&store(folder), &sql, &|row| row.text(0))
        .first()
        .is_some_and(|status| status != "pending")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn input() -> Map<String, Value> {
        json!({"mode": "questionnaire", "async": false, "steps": [
            {"question": "Which color should the button be?", "header": "Color",
             "options": [{"label": "Blue", "description": "Calm"}, {"label": "Green", "description": "Fresh"}]},
            {"question": "Which checks should run?", "header": "Checks", "selectionMode": "multiple",
             "options": [{"label": "Lint"}, {"label": "Tests"}, {"label": "Build"}]}
        ]})
        .as_object()
        .cloned()
        .unwrap()
    }

    fn answer(pairs: &[(&str, &[&str])]) -> Decision {
        Decision::Answer(
            pairs
                .iter()
                .map(|(q, a)| (q.to_string(), a.iter().map(|s| s.to_string()).collect()))
                .collect(),
        )
    }

    #[test]
    fn its_folder_and_hooks_file() {
        let home = Path::new("/h");
        assert_eq!(folder_from(home, None, None), PathBuf::from("/h/.minimax"));
        assert_eq!(
            folder_from(home, Some("/m"), Some("/v")),
            PathBuf::from("/m")
        );
        assert_eq!(
            folder_from(home, Some(" "), Some("/v")),
            PathBuf::from("/v")
        );
        assert_eq!(
            folder_from(home, Some(""), None),
            PathBuf::from("/h/.minimax")
        );
    }

    #[test]
    fn questions_and_their_keys() {
        let asked = asked_questions(&input(), "ask_0d8c", 0.0).unwrap();
        assert_eq!(asked.request_id, "ask_0d8c");
        assert_eq!(asked.questions.len(), 2);
        assert!(!asked.questions[0].multi_select && asked.questions[1].multi_select);
        assert_eq!(asked.questions[0].header.as_deref(), Some("Color"));
        assert!(answered_by_keys(&asked) && waits_after_stop(Some(&asked)));
        assert_eq!(
            keys(
                &answer(&[
                    ("Which color should the button be?", &["Green"]),
                    ("Which checks should run?", &["Build", "Lint"]),
                ]),
                &asked,
                false
            ),
            Some(vec![
                Step::Key(Key::Digit(2)),
                Step::Wait(300),
                Step::Key(Key::Digit(1)),
                Step::Key(Key::Digit(3)),
                Step::Key(Key::Enter),
                Step::Wait(300),
            ])
        );
        let mut one = asked.clone();
        one.questions.truncate(1);
        assert_eq!(
            keys(&answer(&[("x", &["Purple"])]), &one, false),
            Some(vec![
                Step::Key(Key::Digit(3)),
                Step::Text("Purple".into()),
                Step::Wait(300),
            ])
        );
        assert_eq!(
            keys(&Decision::Deny, &one, false),
            Some(vec![Step::Key(Key::Escape), Step::Key(Key::Enter)])
        );
    }

    #[test]
    fn tools_and_plans_by_keys() {
        let tool = Permission::new("r", "Bash", None, false, 0.0);
        assert_eq!(keys(&Decision::Allow, &tool, false), None);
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
            Some(vec![Step::Key(Key::Escape)])
        );
        let plan = asked_plan(None, "ask_1", None, 0.0);
        assert_eq!(
            keys(&Decision::Allow, &plan, false),
            Some(vec![Step::Key(Key::Enter)])
        );
        assert_eq!(
            keys(&Decision::Deny, &plan, false),
            Some(vec![Step::Key(Key::Escape)])
        );
    }

    #[test]
    fn a_plan_is_read_from_its_file() {
        let dir = std::env::temp_dir().join(format!("mm-plan-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("plan.md");
        std::fs::write(&file, "# Add the button\n\n1. Add it\n").unwrap();
        let plan = asked_plan(file.to_str(), "ask_2", None, 0.0);
        assert_eq!(plan.summary.as_deref(), Some("Add the button"));
        assert!(plan.detail.contains("1. Add it"));
        assert_eq!(plan_text(Path::new("/etc/hosts")), None);
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn waits_and_replies() {
        let waiting = json!({"details": {"waiting_for_user": true, "request_id": "ask_ab12"}});
        assert_eq!(wait_id(Some(&waiting)).as_deref(), Some("ask_ab12"));
        let plan = json!({"details": {"waiting_for_user": true, "requestId": "ask_cd34"}});
        assert_eq!(wait_id(Some(&plan)).as_deref(), Some("ask_cd34"));
        assert_eq!(
            wait_id(Some(&json!({"details": {"request_id": "ask_x"}}))),
            None
        );
        assert_eq!(
            wait_id(Some(
                &json!({"details": {"waiting_for_user": true, "request_id": "ask_' --"}})
            )),
            None
        );
        let allow: Value = serde_json::from_slice(&reply(&Decision::Allow).unwrap()).unwrap();
        assert_eq!(allow["hookSpecificOutput"]["decision"]["behavior"], "allow");
        let deny: Value = serde_json::from_slice(&reply(&Decision::Deny).unwrap()).unwrap();
        assert_eq!(
            deny["hookSpecificOutput"]["decision"]["message"],
            DENY_MESSAGE
        );
        assert!(reply(&answer(&[("q", &["a"])])).is_none());
        assert!(!closed("ask_' OR 1=1", Path::new("/nowhere")));
        assert!(failed(Some(&json!({"isError": true}))));
        assert!(failed(Some(
            &json!({"details": {"execution": {"status": "failed"}}})
        )));
        assert!(!failed(Some(
            &json!({"details": {"execution": {"status": "succeeded"}}})
        )));
    }
}
