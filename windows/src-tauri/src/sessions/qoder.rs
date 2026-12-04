// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! Alibaba's Qoder (#318), as the Mac's AgentQoder.swift: Qoder CLI
//! (`qodercli`) and the agent of the Qoder IDE, which read the same hooks,
//! in Claude Code's format with Claude Code's tools, from
//! `~/.qoder/settings.json` (`%USERPROFILE%\.qoder` on Windows;
//! `QODER_CONFIG_DIR` moves the folder), with the agent's own process as the
//! hooks' parent. Qoder CN keeps its own `.qoder-cn` and QoderWork its
//! `.qoderwork`, which the person can add on the Hooks page.
//!
//! Its permission hook runs while its own dialog is up, as Claude Code's
//! does: the island's answer, printed by the hook, wins if it comes first,
//! and Qoder stops the hook once the person answered in it. A question
//! (`AskUserQuestion`) is a permission request too, answered with the
//! question's input and the answers in it; a plan (`ExitPlanMode`) is
//! approved through the same hook, its text read from the plan file Qoder
//! wrote. Always adds the rule Qoder suggested.
//!
//! The Qoder IDE's agent runs the same hooks from its language server, and
//! waits for the permission hook too, but takes no decision from it: its own
//! dialog only shows once the hook is done. So the island never holds what
//! the IDE asks; it shows the session waiting, answered in the IDE.

use std::path::{Path, PathBuf};

use serde_json::{Map, Value, json};

use super::hook_message::{DENY_MESSAGE, Decision, PLAN_DENY_MESSAGE, SKIP_MESSAGE};
use super::models::{Question, tool_summary};

/// The client the island names the IDE's agent by.
pub const IDE_CLIENT: &str = "ide";

/// What an IDE session is shown as running in when its editor can't be told.
pub const IDE_NAME: &str = "Qoder";

/// Whether an event comes from the IDE's agent: it adds an `extra` block
/// (the signed-in account, which the island never reads) and keeps its
/// transcripts in a `transcript` folder of the project's.
pub fn from_ide(json: &Map<String, Value>) -> bool {
    json.get("extra").is_some_and(Value::is_object)
        || json
            .get("transcript_path")
            .and_then(Value::as_str)
            .is_some_and(|p| p.replace('\\', "/").contains("/transcript/"))
}

/// The editor an IDE session runs in, by its window's app.
pub fn editor_name(host_name: Option<&str>) -> String {
    match host_name {
        Some(name) if !name.is_empty() => name.to_owned(),
        _ => IDE_NAME.to_owned(),
    }
}

/// Every event the island hears. `StopFailure` ends a turn an error ended.
pub const EVENTS: [&str; 9] = [
    "SessionStart",
    "SessionEnd",
    "UserPromptSubmit",
    "PreToolUse",
    "PostToolUse",
    "PostToolUseFailure",
    "PermissionRequest",
    "Stop",
    "StopFailure",
];

pub const QUESTION_TOOL: &str = Question::TOOL;
pub const PLAN_TOOL: &str = tool_summary::PLAN_TOOL;

/// The model as Qoder shows it: its "Auto" choice is `auto` in places.
pub fn model_name(id: &str) -> String {
    if id.eq_ignore_ascii_case("auto") {
        "Auto".to_owned()
    } else {
        id.to_owned()
    }
}

// MARK: Places

/// Qoder's folder: `QODER_CONFIG_DIR`, or `.qoder` in the home.
pub fn folder(home: &Path) -> PathBuf {
    folder_from(home, std::env::var("QODER_CONFIG_DIR").ok().as_deref())
}

pub fn folder_from(home: &Path, configured: Option<&str>) -> PathBuf {
    configured
        .map(str::trim)
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home.join(".qoder"))
}

pub fn settings(home: &Path) -> PathBuf {
    folder(home).join("settings.json")
}

// MARK: Hooks

/// What the permission hook prints for the person's decision, as Claude
/// Code's does. Always adds the rules Qoder suggested; answers go back in
/// the question's own input; a plan is approved in the mode the session
/// runs in, as Qoder's own "Yes, start executing" does.
pub fn reply(
    decision: &Decision,
    input: Option<&Map<String, Value>>,
    suggestions: Option<&Value>,
    plan: bool,
) -> Option<Vec<u8>> {
    let body = match decision {
        Decision::Allow | Decision::ApprovePlan(_) => json!({"behavior": "allow"}),
        Decision::AllowAlways => {
            let mut body = json!({"behavior": "allow"});
            if let Some(rules) = suggestions.filter(|s| s.as_array().is_some_and(|a| !a.is_empty()))
            {
                body["updatedPermissions"] = rules.clone();
            }
            body
        }
        Decision::Deny => json!({
            "behavior": "deny",
            "message": if input.is_some() {
                SKIP_MESSAGE
            } else if plan {
                PLAN_DENY_MESSAGE
            } else {
                DENY_MESSAGE
            },
        }),
        Decision::Answer(answers) => {
            let mut updated = input?.clone();
            // One answer goes as text; several, for a question that takes
            // more than one, as one text, as Qoder shows them.
            let given: Map<String, Value> = answers
                .iter()
                .map(|(question, picked)| (question.clone(), json!(picked.join(", "))))
                .collect();
            updated.insert("answers".into(), Value::Object(given));
            json!({"behavior": "allow", "updatedInput": updated})
        }
    };
    serde_json::to_vec(
        &json!({"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision": body}}),
    )
    .ok()
}

/// The plan Qoder wrote for the session, which its `ExitPlanMode` call
/// doesn't carry: the newest file in the `plans` folder beside `projects`,
/// as CodeBuddy keeps them.
pub fn plan_text(transcript: Option<&str>, now: std::time::SystemTime) -> Option<String> {
    let path = transcript.filter(|p| !p.is_empty())?;
    super::codebuddy::plan_text(Path::new(path), now)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::BTreeMap;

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

    fn answer(pairs: &[(&str, &[&str])]) -> Decision {
        Decision::Answer(
            pairs
                .iter()
                .map(|(q, a)| (q.to_string(), a.iter().map(|s| s.to_string()).collect()))
                .collect::<BTreeMap<_, _>>(),
        )
    }

    fn suggestions() -> Value {
        json!([{
            "type": "addRules", "rules": [{"toolName": "Bash", "ruleContent": "touch:*"}],
            "behavior": "allow", "destination": "localSettings",
        }])
    }

    fn question_input() -> Map<String, Value> {
        json!({"questions": [{
            "question": "Which color do you prefer?", "header": "Color", "multiSelect": false,
            "options": [{"label": "Red", "description": "The color red"},
                        {"label": "Green", "description": "The color green"}],
        }]})
        .as_object()
        .unwrap()
        .clone()
    }

    #[test]
    fn allow_and_deny_in_claude_codes_words() {
        assert_eq!(
            decision(reply(&Decision::Allow, None, None, false)),
            json!({"behavior": "allow"})
        );
        assert_eq!(
            decision(reply(&Decision::Deny, None, None, false)),
            json!({"behavior": "deny", "message": DENY_MESSAGE})
        );
        // The output names its event, which Qoder requires.
        let output: Value =
            serde_json::from_slice(&reply(&Decision::Allow, None, None, false).unwrap()).unwrap();
        assert_eq!(
            output["hookSpecificOutput"]["hookEventName"],
            "PermissionRequest"
        );
    }

    #[test]
    fn always_adds_the_rule_qoder_suggested() {
        let rules = suggestions();
        let always = decision(reply(&Decision::AllowAlways, None, Some(&rules), false));
        assert_eq!(always["behavior"], "allow");
        assert_eq!(always["updatedPermissions"], rules);
        // With no rule, Always allows once.
        assert_eq!(
            decision(reply(&Decision::AllowAlways, None, None, false)),
            json!({"behavior": "allow"})
        );
        assert_eq!(
            decision(reply(&Decision::AllowAlways, None, Some(&json!([])), false)),
            json!({"behavior": "allow"})
        );
    }

    #[test]
    fn answers_go_back_in_the_questions_input() {
        let input = question_input();
        let answered = decision(reply(
            &answer(&[("Which color do you prefer?", &["Green"])]),
            Some(&input),
            None,
            false,
        ));
        assert_eq!(answered["behavior"], "allow");
        assert_eq!(
            answered["updatedInput"]["answers"],
            json!({"Which color do you prefer?": "Green"})
        );
        assert!(answered["updatedInput"]["questions"].is_array());
        // Several picks as one text, as Qoder shows them.
        let several = decision(reply(
            &answer(&[("Which colors?", &["Red", "Blue"])]),
            Some(&input),
            None,
            false,
        ));
        assert_eq!(
            several["updatedInput"]["answers"],
            json!({"Which colors?": "Red, Blue"})
        );
        // A skipped question is a deny; answers need the question.
        assert_eq!(
            decision(reply(&Decision::Deny, Some(&input), None, false))["message"],
            SKIP_MESSAGE
        );
        assert!(reply(&answer(&[("q", &["a"])]), None, None, false).is_none());
    }

    #[test]
    fn a_plan_is_approved_as_it_stands() {
        assert_eq!(
            decision(reply(
                &Decision::ApprovePlan(super::super::plan_modes::PlanMode::AcceptEdits),
                None,
                None,
                true
            )),
            json!({"behavior": "allow"})
        );
        assert_eq!(
            decision(reply(&Decision::Deny, None, None, true))["message"],
            PLAN_DENY_MESSAGE
        );
        assert!(plan_text(None, std::time::SystemTime::now()).is_none());
        assert!(plan_text(Some(""), std::time::SystemTime::now()).is_none());
    }

    #[test]
    fn its_folder_and_model() {
        let home = Path::new("/home/a");
        assert_eq!(folder_from(home, None), home.join(".qoder"));
        assert_eq!(folder_from(home, Some(" ")), home.join(".qoder"));
        assert_eq!(folder_from(home, Some("/q")), PathBuf::from("/q"));
        assert_eq!(model_name("auto"), "Auto");
        assert_eq!(model_name("Auto"), "Auto");
        assert_eq!(model_name("qwen3-coder"), "qwen3-coder");
    }
}
