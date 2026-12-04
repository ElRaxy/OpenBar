// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! Xiaomi's MiMo Code (`mimo`, #322) and the Xiaomi MiMo desktop app, whose
//! engine is MiMo Code, as the Mac's AgentMiMo.swift. MiMo Code is a fork of
//! OpenCode, and both load every plugin file in the `plugins` folder of
//! MiMo's config: `$MIMOCODE_HOME/config`, else `$XDG_CONFIG_HOME/mimocode`,
//! else `.config/mimocode` in the home folder, on Windows too. The island
//! writes its own file there, as it does for OpenCode.
//!
//! The plugin (mimo-plugin.js) tells the island what each session does,
//! answers MiMo's permission requests and questions from the island,
//! whichever of the island and MiMo's own dialog answers first, and hands
//! replies to the session. MiMo reads its plugins when its engine starts, so
//! a `mimo` or app already running picks it up once restarted.

use std::path::{Path, PathBuf};

use serde_json::{Map, Value, json};

use super::hook_agents::installer::own_name;
use super::hook_message::Decision;
use super::models::Question;
use crate::hooks::installer as claude;

const PLUGIN: &str = include_str!("mimo-plugin.js");

/// MiMo's config folder, which `mimo` and the app's engine both read.
pub fn folder(home: &Path) -> PathBuf {
    folder_with(home, |name| std::env::var_os(name))
}

pub fn folder_with(home: &Path, env: impl Fn(&str) -> Option<std::ffi::OsString>) -> PathBuf {
    if let Some(root) = env("MIMOCODE_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
    {
        return root.join("config");
    }
    env("XDG_CONFIG_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home.join(".config"))
        .join("mimocode")
}

/// The island's plugin in a MiMo config folder, named after the app so each
/// build has its own.
pub fn plugin(folder: &Path, app: &str) -> PathBuf {
    folder.join("plugins").join(format!("{}.js", own_name(app)))
}

/// The plugin, with the endpoint written in.
pub fn source(endpoint: &str, app: &str) -> Vec<u8> {
    let literal = serde_json::to_string(endpoint).unwrap_or_else(|_| "\"\"".into());
    PLUGIN
        .replace("\"__OPENBAR_SOCKET__\"", &literal)
        .replace("__OPENBAR_MARKER__", &claude::marker(app))
        .into_bytes()
}

/// Where MiMo's installers put `mimo`: `.mimocode/bin` in the home folder.
pub fn installed_folder(home: &Path) -> PathBuf {
    home.join(".mimocode").join("bin")
}

/// Whether a `mimo` found is MiMo Code's: other tools take that name too.
/// Its installer's, Homebrew's (`mimo-code`) and npm's (`@mimo-ai/cli`) say
/// so by where the command really lives.
pub fn is_mimo(command: &Path) -> bool {
    let real = std::fs::canonicalize(command).unwrap_or_else(|_| command.to_path_buf());
    [command, real.as_path()].iter().any(|path| {
        let text = path.to_string_lossy().replace('\\', "/");
        text.contains("/.mimocode/") || text.contains("/mimo-code/") || text.contains("/@mimo-ai/")
    })
}

/// Where the Xiaomi MiMo app is put: its per-user installs on Windows, its
/// global edition and its edition for China. It has no Linux build.
pub fn apps(home: &Path) -> Vec<PathBuf> {
    if cfg!(windows) {
        let local = std::env::var_os("LOCALAPPDATA")
            .map(PathBuf::from)
            .unwrap_or_else(|| home.join("AppData").join("Local"))
            .join("Programs");
        vec![
            local.join("Xiaomi MiMo AI").join("Xiaomi MiMo AI.exe"),
            local.join("Xiaomi MiMo").join("Xiaomi MiMo.exe"),
        ]
    } else {
        Vec::new()
    }
}

/// What the plugin hands MiMo for the person's decision: once, always or
/// reject for a permission, as OpenCode's; the picked labels by each
/// question's text for a question, or reject to dismiss it.
pub fn reply(decision: &Decision, questions: &[Question]) -> Option<Vec<u8>> {
    if questions.is_empty() {
        return super::hook_agents::opencode_reply(decision);
    }
    let value = match decision {
        Decision::Allow | Decision::AllowAlways | Decision::ApprovePlan(_) => return None,
        Decision::Deny => json!({ "reply": "reject" }),
        Decision::Answer(answers) => {
            let given: Map<String, Value> = questions
                .iter()
                .filter_map(|question| {
                    let picked = answers.get(&question.question).filter(|p| !p.is_empty())?;
                    Some((question.question.clone(), json!(picked)))
                })
                .collect();
            if given.is_empty() || given.len() != questions.len() {
                return None;
            }
            json!({ "answers": given })
        }
    };
    serde_json::to_vec(&value).ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::BTreeMap;

    fn q(text: &str) -> Question {
        Question {
            question: text.into(),
            ..Default::default()
        }
    }

    #[test]
    fn mimo_reads_its_config_where_mimo_does() {
        let home = Path::new("/home/someone");
        let none = |_: &str| None;
        assert_eq!(
            folder_with(home, none),
            home.join(".config").join("mimocode")
        );
        let xdg = |name: &str| (name == "XDG_CONFIG_HOME").then(|| "/x/cfg".into());
        assert_eq!(
            folder_with(home, xdg),
            PathBuf::from("/x/cfg").join("mimocode")
        );
        let root = std::env::temp_dir().join("mh");
        let both = |name: &str| match name {
            "MIMOCODE_HOME" => Some(root.clone().into_os_string()),
            "XDG_CONFIG_HOME" => Some("/x/cfg".into()),
            _ => None,
        };
        assert_eq!(folder_with(home, both), root.join("config"));
        let relative = |name: &str| (name == "MIMOCODE_HOME").then(|| "relative".into());
        assert_eq!(
            folder_with(home, relative),
            home.join(".config").join("mimocode")
        );
        assert_eq!(
            plugin(&home.join(".config").join("mimocode"), "app"),
            home.join(".config")
                .join("mimocode")
                .join("plugins")
                .join(format!("{}.js", own_name("app")))
        );
    }

    #[test]
    fn the_plugin_carries_the_endpoint_and_mimos_name() {
        let file = String::from_utf8(source(r"\\.\pipe\openbar-x", "app")).unwrap();
        assert!(file.contains(r#"const SOCKET = "\\\\.\\pipe\\openbar-x";"#));
        assert!(file.contains(&claude::marker("app")));
        assert!(!file.contains("__OPENBAR"));
        assert!(file.contains(r#"openbar: "mimo""#) && !file.contains(r#"openbar: "opencode""#));
        assert!(
            file.contains("\"question.asked\"") && file.contains("/question/{requestID}/reply")
        );
        assert!(!file.contains("console."));
    }

    #[test]
    fn mimo_is_known_by_where_it_lives() {
        assert!(is_mimo(Path::new("/home/someone/.mimocode/bin/mimo")));
        assert!(is_mimo(Path::new(
            r"C:\Users\someone\.mimocode\bin\mimo.exe"
        )));
        assert!(is_mimo(Path::new(
            "/opt/homebrew/Cellar/mimo-code/0.1.18/bin/mimo"
        )));
        assert!(is_mimo(Path::new(
            "/usr/lib/node_modules/@mimo-ai/cli/bin/mimo"
        )));
        assert!(!is_mimo(Path::new("/usr/lib/node_modules/mimo/bin/mimo")));
    }

    #[test]
    fn a_permission_and_a_question_get_their_answers() {
        let text = |v: Option<Vec<u8>>| v.map(|b| String::from_utf8(b).unwrap());
        assert_eq!(
            text(reply(&Decision::Allow, &[])).as_deref(),
            Some(r#"{"reply":"once"}"#)
        );
        assert_eq!(
            text(reply(&Decision::AllowAlways, &[])).as_deref(),
            Some(r#"{"reply":"always"}"#)
        );
        assert_eq!(
            text(reply(&Decision::Deny, &[])).as_deref(),
            Some(r#"{"reply":"reject"}"#)
        );
        let asked = [q("Which color?")];
        let picked = BTreeMap::from([("Which color?".to_string(), vec!["Blue".to_string()])]);
        assert_eq!(
            text(reply(&Decision::Answer(picked), &asked)).as_deref(),
            Some(r#"{"answers":{"Which color?":["Blue"]}}"#)
        );
        let wrong = BTreeMap::from([("Other?".to_string(), vec!["Blue".to_string()])]);
        assert_eq!(reply(&Decision::Answer(wrong), &asked), None);
        assert_eq!(
            text(reply(&Decision::Deny, &asked)).as_deref(),
            Some(r#"{"reply":"reject"}"#)
        );
        assert_eq!(reply(&Decision::Allow, &asked), None);
    }
}
