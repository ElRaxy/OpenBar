// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! Oh My Pi (`omp`, #323), as the Mac's AgentOhMyPi.swift. A fork of Pi
//! whose extensions load from its own folder (`~/.omp/agent/extensions`,
//! `%USERPROFILE%\.omp\agent\extensions` on Windows), not Pi's, and whose
//! events are its own, so the island puts an extension of its own there,
//! which every session loads when Oh My Pi starts.
//!
//! The extension (ohmypi-extension.js) runs inside Oh My Pi. It tells the
//! island what the session does, hands Oh My Pi's approvals, plan reviews
//! and questions to the island while Oh My Pi shows its own dialog, gives
//! Oh My Pi whichever answer comes first, and hands replies typed in the
//! island to the session. A question is answered as a message from the
//! person, which closes Oh My Pi's form; a form the island can't show whole,
//! a safety check or a restricted folder is answered in Oh My Pi.

use std::path::{Path, PathBuf};

use super::hook_agents::installer::own_name;
use super::hook_message::Decision;
use super::models::Question;
use crate::hooks::installer as claude;

const EXTENSION: &str = include_str!("ohmypi-extension.js");

/// Oh My Pi's agent folder: `.omp/agent` in the home folder, or the folder
/// `PI_CONFIG_DIR` names in its place (`HOME`, or `USERPROFILE` on Windows).
pub fn folder(home: &Path) -> PathBuf {
    folder_named(home, std::env::var("PI_CONFIG_DIR").ok().as_deref())
}

fn folder_named(home: &Path, name: Option<&str>) -> PathBuf {
    home.join(name.filter(|n| !n.is_empty()).unwrap_or(".omp"))
        .join("agent")
}

/// The island's extension in Oh My Pi's extensions folder, named after the
/// app so each build has its own.
pub fn extension_file(home: &Path, app: &str) -> PathBuf {
    folder(home)
        .join("extensions")
        .join(format!("{}.js", own_name(app)))
}

/// The extension, with the endpoint written in.
pub fn source(endpoint: &str, app: &str) -> Vec<u8> {
    let literal = serde_json::to_string(endpoint).unwrap_or_else(|_| "\"\"".into());
    EXTENSION
        .replace("\"__OPENBAR_SOCKET__\"", &literal)
        .replace("__OPENBAR_MARKER__", &claude::marker(app))
        .into_bytes()
}

/// What the extension hands Oh My Pi for the person's decision: once,
/// always (Oh My Pi's "for this session") or reject for an approval, once or
/// reject for a plan, the picked labels by each question's text for a
/// question, or reject to skip it.
pub fn reply(decision: &Decision, questions: &[Question]) -> Option<Vec<u8>> {
    let reply = match decision {
        Decision::Answer(_) => return super::deepseek::reply(decision, questions),
        Decision::Allow | Decision::ApprovePlan(_) => "once",
        Decision::AllowAlways => "always",
        Decision::Deny => "reject",
    };
    serde_json::to_vec(&serde_json::json!({ "reply": reply })).ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_extension_goes_in_the_extensions_folder_with_the_endpoint_written_in() {
        let home = Path::new("/home/someone");
        assert!(folder_named(home, None).ends_with(".omp/agent"));
        assert!(folder_named(home, Some(".omp-work")).ends_with(".omp-work/agent"));
        assert!(folder_named(home, Some("")).ends_with(".omp/agent"));
        let code = String::from_utf8(source(r"\\.\pipe\openbar-x", "com.openbar.island")).unwrap();
        assert!(code.contains(r#"const SOCKET = "\\\\.\\pipe\\openbar-x";"#));
        assert!(code.contains(&claude::marker("com.openbar.island")));
        assert!(!code.contains("__OPENBAR"));
        // It runs inside Oh My Pi's terminal UI: nothing may print.
        assert!(!code.contains("console."));
    }

    #[test]
    fn approvals_plans_and_questions_get_once_always_reject_or_the_picked_labels() {
        let text =
            |d: &Decision, q: &[Question]| reply(d, q).map(|b| String::from_utf8(b).unwrap());
        assert_eq!(
            text(&Decision::Allow, &[]).as_deref(),
            Some(r#"{"reply":"once"}"#)
        );
        assert_eq!(
            text(&Decision::AllowAlways, &[]).as_deref(),
            Some(r#"{"reply":"always"}"#)
        );
        assert_eq!(
            text(&Decision::Deny, &[]).as_deref(),
            Some(r#"{"reply":"reject"}"#)
        );
    }
}
