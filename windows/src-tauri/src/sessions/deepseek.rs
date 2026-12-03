// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! DeepSeek Harness (`dsh`, #321), as the Mac's AgentDeepSeek.swift: `dsh
//! web` and its browser UI, the DSH Desktop app, `dsh headless` and `dsh
//! acp`. dsh is built of plugins, and every profile it boots applies one file
//! of the person's own last, `$DSH_HOME/cordis.patch.yml` (`~/.dsh` by
//! default). The island writes its plugin beside it, `openbar-<app>.mjs`,
//! and adds one row that loads it to that file, between its two marker
//! lines, after the person's own.
//!
//! The plugin (deepseek-plugin.mjs) tells the island what each session
//! does, answers dsh's approvals and questions from the island, whichever of
//! the island and the Web UI's card answers first, and hands replies to the
//! session.

use std::path::{Path, PathBuf};

use serde_json::{Map, Value, json};

use super::hook_agents::installer::{State, own_name, vibe_end, vibe_start};
use super::hook_message::Decision;
use super::models::Question;
use crate::hooks::installer as claude;

const PLUGIN: &str = include_str!("deepseek-plugin.mjs");

/// dsh's home: `DSH_HOME`, or `.dsh` in the home folder, which every dsh,
/// the Desktop app included, shares.
pub fn folder(home: &Path) -> PathBuf {
    std::env::var_os("DSH_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home.join(".dsh"))
}

/// The patch layer every profile applies after its own.
pub fn patch(folder: &Path) -> PathBuf {
    folder.join("cordis.patch.yml")
}

/// The island's plugin, named after the app so each build has its own.
pub fn plugin(folder: &Path, app: &str) -> PathBuf {
    folder.join(format!("{}.mjs", own_name(app)))
}

/// The plugin, with the endpoint written in.
pub fn source(endpoint: &str, app: &str) -> Vec<u8> {
    let literal = serde_json::to_string(endpoint).unwrap_or_else(|_| "\"\"".into());
    PLUGIN
        .replace("\"__OPENBAR_SOCKET__\"", &literal)
        .replace("__OPENBAR_MARKER__", &claude::marker(app))
        .into_bytes()
}

/// The island's row, between its marker lines: it loads the plugin by its
/// full path, in YAML's single quotes, which keep a backslash as is.
pub fn block(plugin: &Path, app: &str) -> String {
    let path = plugin.to_string_lossy().replace('\'', "''");
    [
        vibe_start(app),
        "- insert:".to_string(),
        format!("    - id: {}", own_name(app)),
        format!("      name: '{path}'"),
        vibe_end(app),
    ]
    .join("\n")
        + "\n"
}

/// The person's own lines that say something: not blank, not a comment.
fn content<'a>(lines: impl Iterator<Item = &'a str>) -> Vec<&'a str> {
    lines
        .filter(|line| {
            let line = line.trim();
            !line.is_empty() && !line.starts_with('#')
        })
        .collect()
}

/// The file with the island's row after the person's own entries; None when
/// the file holds its entries in a form a row can't follow (a flow list
/// `[...]` with something in it), which is left to the person. An empty
/// list, `[]`, gives way to the row.
pub fn installing(text: Option<&str>, plugin: &Path, app: &str) -> Option<String> {
    let text = text.map(|t| t.replace("\r\n", "\n"));
    let mut base = text
        .as_deref()
        .map(|t| removing(t, app).unwrap_or_else(|| t.to_string()))
        .unwrap_or_default();
    let own: Vec<String> = content(base.split('\n'))
        .into_iter()
        .map(str::to_string)
        .collect();
    if own.len() == 1 && own[0].trim() == "[]" {
        base = base
            .split('\n')
            .filter(|line| line.trim() != "[]")
            .collect::<Vec<_>>()
            .join("\n");
    } else if let Some(first) = own.first()
        && !first.starts_with('-')
    {
        return None;
    }
    while base.ends_with("\n\n") {
        base.pop();
    }
    if base.trim().is_empty() {
        base.clear();
    }
    if !base.is_empty() && !base.ends_with('\n') {
        base.push('\n');
    }
    Some(base + &block(plugin, app))
}

/// The file without the island's row; None when it had none. With nothing
/// of the person's left it is "": dsh refuses a patch that isn't a list, so
/// the file goes. With only comments left, `[]` keeps them.
pub fn removing(text: &str, app: &str) -> Option<String> {
    let (start, end) = (vibe_start(app), vibe_end(app));
    let mut lines: Vec<&str> = text.split('\n').collect();
    let mut changed = false;
    while let Some(from) = lines.iter().position(|l| l.trim_end_matches('\r') == start) {
        let to = lines[from..]
            .iter()
            .position(|l| l.trim_end_matches('\r') == end)
            .map(|i| from + i)
            .unwrap_or(lines.len() - 1);
        lines.drain(from..=to);
        changed = true;
    }
    if !changed {
        return None;
    }
    let mut result = lines.join("\n");
    while result.ends_with("\n\n") {
        result.pop();
    }
    if result.trim().is_empty() {
        return Some(String::new());
    }
    if content(lines.iter().copied()).is_empty() {
        if !result.ends_with('\n') {
            result.push('\n');
        }
        result.push_str("[]\n");
    }
    Some(result)
}

fn text(path: &Path) -> Result<Option<String>, ()> {
    match std::fs::read(path) {
        Ok(data) => String::from_utf8(data).map(Some).map_err(|_| ()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(_) => Err(()),
    }
}

/// Installed when the plugin is the current one and the patch loads it;
/// outdated when anything of the island's is there.
pub fn state(folder: &Path, endpoint: &str, app: &str) -> State {
    let plugin = plugin(folder, app);
    let Ok(patch) = text(&patch(folder)) else {
        return State::Unreadable;
    };
    let code = std::fs::read(&plugin).ok();
    let loads = patch
        .as_deref()
        .is_some_and(|t| t.replace("\r\n", "\n").contains(&block(&plugin, app)));
    if code.as_deref() == Some(source(endpoint, app).as_slice()) && loads {
        return State::Installed;
    }
    if code.is_some()
        || patch
            .as_deref()
            .is_some_and(|t| t.contains(&vibe_start(app)))
    {
        return State::Outdated;
    }
    if let Some(patch) = patch.as_deref()
        && installing(Some(patch), &plugin, app).is_none()
    {
        return State::Unreadable;
    }
    State::Missing
}

/// Writes the plugin, then its row after the person's own entries in the
/// patch, a copy of which is kept first. A plugin file of that name that
/// isn't the island's is left alone.
pub fn install(folder: &Path, endpoint: &str, app: &str) -> Result<(), String> {
    let plugin = plugin(folder, app);
    let patch = patch(folder);
    if let Ok(Some(existing)) = text(&patch)
        && installing(Some(&existing), &plugin, app).is_none()
    {
        return Err(format!(
            "{} is not a list the island can add to",
            patch.display()
        ));
    }
    let data = source(endpoint, app);
    let existing = std::fs::read(&plugin).ok();
    if let Some(existing) = &existing
        && !String::from_utf8_lossy(existing).contains(&claude::marker(app))
    {
        return Err(format!("{} is not the island's", plugin.display()));
    }
    if existing.as_deref() != Some(data.as_slice()) {
        claude::write_with_backup(&plugin, existing.as_deref(), &data)
            .map_err(|e| e.to_string())?;
    }
    claude::update_text(&patch, |t| installing(t, &plugin, app)).map_err(|e| e.to_string())
}

/// Takes the island's row out of the patch, a copy kept, and its plugin
/// away, so dsh finds nothing of it left.
pub fn remove(folder: &Path, app: &str) -> Result<(), String> {
    let patch = patch(folder);
    if patch.exists() {
        claude::update_text(&patch, |t| t.and_then(|t| removing(t, app)))
            .map_err(|e| e.to_string())?;
        // Nothing of the person's was left: dsh reads no file better than an empty one.
        if std::fs::metadata(&patch).is_ok_and(|m| m.len() == 0) {
            let _ = std::fs::remove_file(&patch);
        }
    }
    let plugin = plugin(folder, app);
    match std::fs::read(&plugin) {
        Ok(code) if String::from_utf8_lossy(&code).contains(&claude::marker(app)) => {
            claude::keep_copy(&code, &plugin).map_err(|e| e.to_string())?;
            std::fs::remove_file(&plugin).map_err(|e| e.to_string())
        }
        _ => Ok(()),
    }
}

/// What the plugin hands dsh for the person's decision: once or reject for
/// an approval (dsh has no "always"), the picked labels by each question's
/// text for a question, or reject to skip it.
pub fn reply(decision: &Decision, questions: &[Question]) -> Option<Vec<u8>> {
    let value = match decision {
        Decision::Allow | Decision::AllowAlways | Decision::ApprovePlan(_) => {
            json!({ "reply": "once" })
        }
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

/// The Web UI's page a session shows on, as the plugin tells its client
/// (`web <url>`); None for the Desktop app or a terminal.
pub fn page(client: Option<&str>) -> Option<String> {
    let url = client?.strip_prefix("web ")?;
    (url.starts_with("http://") || url.starts_with("https://")).then(|| url.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    const APP: &str = "com.openbar.island";

    #[test]
    fn the_row_goes_after_the_persons_own_and_comes_out_whole() {
        let plugin = Path::new("/h/.dsh/openbar-x.mjs");
        // No file, and dsh's own empty list, take the row alone.
        let alone = installing(None, plugin, APP).unwrap();
        assert!(alone.starts_with(&vibe_start(APP)) && alone.ends_with(&(vibe_end(APP) + "\n")));
        assert!(alone.contains("      name: '/h/.dsh/openbar-x.mjs'"));
        assert_eq!(installing(Some("[]\n"), plugin, APP).unwrap(), alone);
        assert_eq!(removing(&alone, APP).unwrap(), "");
        // The person's entries stay first, and stay when the row goes.
        let own = "# mine\n- id: hmr\n  disabled: true\n";
        let with = installing(Some(own), plugin, APP).unwrap();
        assert!(with.starts_with(own) && with.contains("- insert:"));
        assert_eq!(installing(Some(&with), plugin, APP).unwrap(), with);
        assert_eq!(
            removing(&with, APP).unwrap(),
            "# mine\n- id: hmr\n  disabled: true\n"
        );
        // Comments alone keep a list dsh accepts.
        let commented = installing(Some("# a note\n[]\n"), plugin, APP).unwrap();
        assert_eq!(removing(&commented, APP).unwrap(), "# a note\n[]\n");
        // A flow list with entries in it is left to the person.
        assert!(installing(Some("[{id: hmr, disabled: true}]\n"), plugin, APP).is_none());
        // A quote in the path is doubled, as YAML's single quotes want.
        assert!(
            block(Path::new("/h/o'brien/.dsh/p.mjs"), APP).contains("'/h/o''brien/.dsh/p.mjs'")
        );
        assert!(removing("- id: hmr\n", APP).is_none());
    }

    #[test]
    fn install_and_remove_leave_the_persons_patch_as_it_was() {
        let folder = std::env::temp_dir().join(format!("openbar-dsh-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&folder);
        std::fs::create_dir_all(&folder).unwrap();
        let mine = "- id: hmr\n  disabled: true\n";
        std::fs::write(patch(&folder), mine).unwrap();
        assert_eq!(state(&folder, "/tmp/s", APP), State::Missing);
        install(&folder, "/tmp/s", APP).unwrap();
        assert_eq!(state(&folder, "/tmp/s", APP), State::Installed);
        assert_eq!(state(&folder, "/tmp/other", APP), State::Outdated);
        let code = String::from_utf8(std::fs::read(plugin(&folder, APP)).unwrap()).unwrap();
        assert!(code.contains("const SOCKET = \"/tmp/s\";") && !code.contains("__OPENBAR"));
        remove(&folder, APP).unwrap();
        assert_eq!(std::fs::read_to_string(patch(&folder)).unwrap(), mine);
        assert!(!plugin(&folder, APP).exists());
        // A patch the island made alone goes with its row.
        std::fs::remove_file(patch(&folder)).unwrap();
        install(&folder, "/tmp/s", APP).unwrap();
        remove(&folder, APP).unwrap();
        assert!(!patch(&folder).exists());
        let _ = std::fs::remove_dir_all(&folder);
    }

    #[test]
    fn answers_and_pages() {
        let text =
            |d: &Decision, q: &[Question]| reply(d, q).map(|r| String::from_utf8(r).unwrap());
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
        let asked = [Question {
            question: "Which color?".into(),
            header: None,
            options: Vec::new(),
            multi_select: false,
        }];
        let mut picked = std::collections::BTreeMap::new();
        picked.insert("Which color?".to_string(), vec!["Blue".to_string()]);
        assert_eq!(
            text(&Decision::Answer(picked), &asked).as_deref(),
            Some(r#"{"answers":{"Which color?":["Blue"]}}"#)
        );
        let mut other = std::collections::BTreeMap::new();
        other.insert("Something else?".to_string(), vec!["Blue".to_string()]);
        assert_eq!(text(&Decision::Answer(other), &asked), None);
        assert_eq!(
            page(Some("web http://127.0.0.1:3080/")).as_deref(),
            Some("http://127.0.0.1:3080/")
        );
        assert_eq!(page(Some("desktop")), None);
        assert_eq!(page(Some("web file:///etc")), None);
        assert_eq!(page(None), None);
    }
}
