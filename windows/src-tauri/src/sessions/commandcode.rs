// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! Command Code (`cmd`, `commandcode`, #324), as the Mac's
//! AgentCommandCode.swift. Its shell hooks hear only of tools, a turn's end
//! and a session's start, and none of them runs in plan mode, so the island
//! puts a mod of its own in Command Code's mods folder
//! (`~/.commandcode/mods`, `%USERPROFILE%\.commandcode\mods` on Windows),
//! which every session loads when it starts: its terminal UI, `cmd -p` and
//! `cmd acp`.
//!
//! The mod (commandcode-mod.ts) runs inside Command Code. It tells the
//! island what the session does, holds its approvals and questions until the
//! island answers them, before Command Code asks in its own dialog, and hands
//! replies typed in the island to the session. A plan's approval and
//! Command Code's safety questions are only ever answered in its dialog.

use std::path::{Path, PathBuf};

use super::hook_agents::installer::own_name;
use super::hook_message::Decision;
use super::models::Question;
use crate::hooks::installer as claude;

const MOD: &str = include_str!("commandcode-mod.ts");

/// How long the island holds a request before it lets Command Code ask in
/// its own dialog, as long as it holds any other agent's (#324).
pub const HOLD_LIMIT: f64 = (claude::PERMISSION_TIMEOUT - 15) as f64;

/// Command Code's folder: `.commandcode` in the home folder, as it reads it
/// on every system (`HOME`, or `USERPROFILE` on Windows).
pub fn folder(home: &Path) -> PathBuf {
    home.join(".commandcode")
}

/// The island's mod in Command Code's personal mods folder, named after the
/// app so each build has its own.
pub fn mod_file(home: &Path, app: &str) -> PathBuf {
    folder(home)
        .join("mods")
        .join(format!("{}.ts", own_name(app)))
}

/// The mod, with the endpoint written in.
pub fn source(endpoint: &str, app: &str) -> Vec<u8> {
    let literal = serde_json::to_string(endpoint).unwrap_or_else(|_| "\"\"".into());
    MOD.replace("\"__OPENBAR_SOCKET__\"", &literal)
        .replace("__OPENBAR_MARKER__", &claude::marker(app))
        .into_bytes()
}

/// What the mod hands Command Code for the person's decision: once or reject
/// for an approval (its "don't ask again" is its dialog's own), the picked
/// labels by each question's text for a question, or reject to decline it;
/// the same answers DeepSeek Harness's plugin takes.
pub fn reply(decision: &Decision, questions: &[Question]) -> Option<Vec<u8>> {
    super::deepseek::reply(decision, questions)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_mod_goes_in_the_personal_mods_folder_with_the_endpoint_written_in() {
        let home = Path::new("/home/someone");
        let file = mod_file(home, "com.openbar.island");
        assert!(file.ends_with(".commandcode/mods/openbar-com.openbar.island.ts"));
        let code = String::from_utf8(source(r"\\.\pipe\openbar-x", "com.openbar.island")).unwrap();
        assert!(code.contains(r#"const SOCKET = "\\\\.\\pipe\\openbar-x";"#));
        assert!(code.contains(&claude::marker("com.openbar.island")));
        assert!(!code.contains("__OPENBAR"));
        // It runs inside Command Code's terminal UI: nothing may print.
        assert!(!code.contains("console."));
    }

    #[test]
    fn approvals_and_questions_get_once_reject_or_the_picked_labels() {
        let text =
            |d: &Decision, q: &[Question]| reply(d, q).map(|b| String::from_utf8(b).unwrap());
        assert_eq!(
            text(&Decision::Allow, &[]).as_deref(),
            Some(r#"{"reply":"once"}"#)
        );
        assert_eq!(
            text(&Decision::AllowAlways, &[]).as_deref(),
            Some(r#"{"reply":"once"}"#)
        );
        assert_eq!(
            text(&Decision::Deny, &[]).as_deref(),
            Some(r#"{"reply":"reject"}"#)
        );
        assert!(HOLD_LIMIT > 60.0 && HOLD_LIMIT < claude::PERMISSION_TIMEOUT as f64);
    }
}
