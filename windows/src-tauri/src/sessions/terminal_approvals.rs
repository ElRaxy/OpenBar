// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! Gemini CLI's and Copilot CLI's permission dialogs, answered from the
//! island (#417), as the Mac's AgentTerminalApprovals.swift.
//!
//! Gemini CLI runs `BeforeTool` before its policy check, and an `allow`
//! there only lets the call go on to the check, which still asks (0.72.1's
//! scheduler acts only on `deny` and `ask`). Copilot CLI's `preToolUse` and
//! `permissionRequest` can allow, but run before its own rules, its
//! approvals for a folder and its read-only commands, so a hook held there
//! would ask for calls Copilot allows by itself, and its dialog would not
//! show until the island let go.
//! So the island waits for the dialog itself: Gemini's `Notification`
//! (`ToolPermission`) and Copilot's `notification` (`permission_prompt`)
//! come as it opens, and the island answers it with the dialog's keys in
//! the session's terminal, while the dialog stays usable there. Whichever
//! answers first wins: the call running (`AfterTool`, `postToolUse`) or the
//! session's log saying the dialog was turned down closes the card.
//!
//! Both dialogs pick a choice by its number at once and turn the call down
//! with Escape: 1 allows once, 2 allows the same again (Gemini: for the
//! session; Copilot: the command in this folder), Escape says no and ends
//! the turn. The second choice isn't always there, so Always is offered
//! only where it is.

use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

use serde_json::{Map, Value};

use super::hook_message::Decision;
use super::models::{Permission, Provider, Time};
use crate::hosts::Key;

/// The oldest releases whose dialog was checked to take these keys and whose
/// hooks tell of it; an older one, or one whose version isn't known, keeps
/// its prompts in its terminal, as before.
pub const GEMINI_MINIMUM: &str = "0.66.0";
pub const COPILOT_MINIMUM: &str = "1.0.105";
pub const GEMINI_PACKAGE: &str = "@google/gemini-cli";

pub fn minimum(provider: Provider) -> Option<&'static str> {
    match provider {
        Provider::Gemini => Some(GEMINI_MINIMUM),
        Provider::Copilot => Some(COPILOT_MINIMUM),
        _ => None,
    }
}

/// Whether the island answers this release's dialog.
pub fn supports(provider: Provider, version: Option<&str>) -> bool {
    match (minimum(provider), version) {
        (Some(minimum), Some(version)) => at_least(version, minimum),
        _ => false,
    }
}

/// Compares the dotted numbers a version starts with: `1.0.122-3` reads as
/// 1.0.122. A version with no number at its start is never enough.
pub fn at_least(version: &str, minimum: &str) -> bool {
    let (Some(have), Some(need)) = (numbers(version), numbers(minimum)) else {
        return false;
    };
    for index in 0..have.len().max(need.len()) {
        let a = have.get(index).copied().unwrap_or(0);
        let b = need.get(index).copied().unwrap_or(0);
        if a != b {
            return a > b;
        }
    }
    true
}

pub fn numbers(version: &str) -> Option<Vec<u64>> {
    let trimmed = version.trim();
    let trimmed = trimmed.strip_prefix('v').unwrap_or(trimmed);
    let core: String = trimmed
        .chars()
        .take_while(|c| c.is_ascii_digit() || *c == '.')
        .collect();
    let parts: Vec<&str> = core.split('.').collect();
    if parts.is_empty() || parts.len() > 4 {
        return None;
    }
    parts
        .iter()
        .map(|part| {
            (!part.is_empty() && part.len() <= 9)
                .then(|| part.parse::<u64>().ok())
                .flatten()
        })
        .collect()
}

/// The keys that answer the dialog: its first choice, its second where it
/// offers one that allows again, or Escape.
pub fn keys(decision: &Decision, asked: &Permission) -> Option<Vec<Key>> {
    if !asked.questions.is_empty() {
        return None;
    }
    match decision {
        Decision::Allow => Some(vec![Key::Digit(1)]),
        Decision::AllowAlways if asked.offers_always => Some(vec![Key::Digit(2)]),
        Decision::Deny => Some(vec![Key::Escape]),
        _ => None,
    }
}

// MARK: Gemini CLI

/// Whether the dialog the keys answer is on the terminal's screen, read just
/// before they are pressed, and for Always whether its second choice allows
/// again: a dialog answered meanwhile, in the terminal, never gets keys meant
/// for it (Escape would cancel Gemini's running turn, a digit would land in
/// its prompt).
/// None when the text read shows nothing of the agent at all, as a console's
/// main buffer while a full-screen program draws on another (Copilot CLI on
/// Windows): then the session's log is the check.
pub fn dialog_shows(
    provider: Provider,
    always: bool,
    lines: &[String],
    subject: &str,
) -> Option<bool> {
    let bottom: Vec<&str> = lines
        .iter()
        .map(|l| l.trim())
        .filter(|l| !l.is_empty())
        .collect();
    let bottom = &bottom[bottom.len().saturating_sub(30)..];
    let has = |choice: &str| bottom.iter().any(|l| l.contains(choice));
    // The dialog must name what the card asks about: another call's that
    // opened meanwhile is never answered with this one's keys.
    let needle = screen_needle(subject);
    let named = needle.is_empty() || has(&needle);
    let (shown, marks): (bool, &[&str]) = match provider {
        Provider::Gemini => (
            named && has("1. Allow once") && (!always || has("2. Allow")),
            &[
                "1. Allow once",
                "Type your message",
                "workspace (/directory)",
                "? for shortcuts",
                "esc to cancel",
            ],
        ),
        Provider::Copilot => (
            named && has("1. Yes") && (!always || has("2. Yes, and")),
            &[
                "1. Yes",
                "Do you want",
                "esc to cancel",
                "/ commands",
                "ctrl+e",
                "Copilot",
            ],
        ),
        _ => return Some(false),
    };
    // Only a Windows console can show a buffer other than the agent's.
    (shown || marks.iter().any(|m| has(m)) || !cfg!(windows)).then_some(shown)
}

/// The part of a card's subject a dialog shows whole on one line, however
/// narrow the terminal: a file's name, or a command's first 20 characters.
pub fn screen_needle(subject: &str) -> String {
    let line = subject.lines().next().unwrap_or("").trim();
    let name = if !line.contains(' ') && line.contains(['/', '\\']) {
        line.rsplit(['/', '\\']).next().unwrap_or(line)
    } else {
        line
    };
    name.chars().take(20).collect()
}

/// Whether Gemini's dialog for these details has "Allow for this session"
/// second (its ToolConfirmationMessage): a shell command, a file edit or a
/// fetch, but not an edit of a build file, which Gemini won't let be allowed
/// for good. Its hooks don't say which commands carry flags Gemini doesn't
/// trust: where the terminal's screen can be read, the island checks the
/// second choice before pressing it (`dialog_shows`); elsewhere "2" there
/// answers no, which runs nothing.
pub fn gemini_offers_always(details: &Map<String, Value>) -> bool {
    let kind = details.get("type").and_then(Value::as_str);
    if !matches!(kind, Some("exec" | "edit" | "info")) {
        return false;
    }
    if details.get("isModifying").and_then(Value::as_bool) == Some(true)
        || details.get("isBuildFile").and_then(Value::as_bool) == Some(true)
    {
        return false;
    }
    if ["untrustedFlags", "modifiedBuildFiles"].iter().any(|flag| {
        details
            .get(*flag)
            .and_then(Value::as_array)
            .is_some_and(|list| !list.is_empty())
    }) {
        return false;
    }
    !(kind == Some("edit")
        && details
            .get("filePath")
            .or_else(|| details.get("fileName"))
            .and_then(Value::as_str)
            .is_some_and(is_gemini_build_file))
}

/// Gemini's build files (`isBuildFile` in its core): an edit of one is never
/// allowed for the session.
const GEMINI_BUILD_FILES: &[&str] = &[
    "BUILD",
    "BUILD.bazel",
    "WORKSPACE",
    "WORKSPACE.bazel",
    "MODULE.bazel",
    ".bazelrc",
    ".blazerc",
    "Makefile",
    "makefile",
    "GNUmakefile",
    "CMakeLists.txt",
    "package.json",
    "package-lock.json",
    "pnpm-lock.yaml",
    "yarn.lock",
    "bun.lockb",
    "setup.py",
    "setup.cfg",
    "pyproject.toml",
    "go.mod",
    "go.sum",
    "Cargo.toml",
    "Cargo.lock",
    "pom.xml",
    "build.gradle",
    "build.gradle.kts",
    "settings.gradle",
    "settings.gradle.kts",
    "Dockerfile",
    "Containerfile",
];

pub fn is_gemini_build_file(path: &str) -> bool {
    let name = path.rsplit(['/', '\\']).next().unwrap_or(path);
    if GEMINI_BUILD_FILES.contains(&name)
        || name.starts_with("Dockerfile.")
        || name.starts_with("Containerfile.")
    {
        return true;
    }
    name.rsplit_once('.').is_some_and(|(_, ext)| {
        matches!(
            ext.to_lowercase().as_str(),
            "bzl" | "bazel" | "bzlmod" | "mk" | "cmake"
        )
    })
}

/// Gemini's settings.json for a session, from its transcript path
/// (`<home>/.gemini/tmp/<project>/chats/session-….jsonl`).
pub fn gemini_settings(transcript: &str) -> Option<PathBuf> {
    let path = Path::new(transcript);
    let chats = path.parent()?;
    if chats.file_name()? != "chats" {
        return None;
    }
    let tmp = chats.parent()?.parent()?;
    if tmp.file_name()? != "tmp" {
        return None;
    }
    Some(tmp.parent()?.join("settings.json"))
}

/// Whether Gemini offers "Allow for this session" in `folder` at all: not
/// with `security.disableAlwaysAllow` or `admin.secureModeEnabled` on, and
/// with folder trust on (Gemini's default) only in a folder its
/// `trustedFolders.json` trusts. Settings it can't read as JSON (comments
/// included) offer nothing.
pub fn gemini_allows_always(settings: &Path, folder: &str) -> bool {
    let json = if settings.exists() {
        let Ok(data) = std::fs::read(settings) else {
            return false;
        };
        let Ok(json) = crate::hooks::installer::parse(&data) else {
            return false;
        };
        json
    } else {
        Value::Object(Map::new())
    };
    let security = json.get("security");
    if security
        .and_then(|s| s.get("disableAlwaysAllow"))
        .and_then(Value::as_bool)
        == Some(true)
        || json
            .get("admin")
            .and_then(|a| a.get("secureModeEnabled"))
            .and_then(Value::as_bool)
            == Some(true)
    {
        return false;
    }
    let trust = security
        .and_then(|s| s.get("folderTrust"))
        .and_then(|t| t.get("enabled"))
        .and_then(Value::as_bool)
        .unwrap_or(true);
    if !trust {
        return true;
    }
    let file = settings.with_file_name("trustedFolders.json");
    let Some(rules) = std::fs::read(&file)
        .ok()
        .and_then(|data| crate::hooks::installer::parse(&data).ok())
    else {
        return false;
    };
    let rules: Vec<(String, String)> = rules
        .as_object()
        .map(|m| {
            m.iter()
                .filter_map(|(k, v)| v.as_str().map(|v| (k.clone(), v.to_owned())))
                .collect()
        })
        .unwrap_or_default();
    gemini_trusts(&rules, folder)
}

/// Gemini's `isPathTrusted`: the longest rule whose folder holds this one
/// decides; `TRUST_PARENT` trusts the folder above its path.
pub fn gemini_trusts(rules: &[(String, String)], folder: &str) -> bool {
    let clean = |path: &Path| {
        let real = std::fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
        let text = real.to_string_lossy().replace('\\', "/");
        let text = text.strip_prefix("//?/").unwrap_or(&text).to_owned();
        if cfg!(windows) {
            text.to_lowercase()
        } else {
            text
        }
    };
    let target = clean(Path::new(folder));
    let mut best: Option<(usize, &str)> = None;
    for (path, level) in rules {
        let effective = if level == "TRUST_PARENT" {
            Path::new(path).parent().unwrap_or(Path::new(path))
        } else {
            Path::new(path)
        };
        let effective = clean(effective);
        let base = effective.trim_end_matches('/');
        if !(target == effective || target.starts_with(&format!("{base}/"))) {
            continue;
        }
        if best.is_none_or(|(length, _)| path.len() > length) {
            best = Some((path.len(), level.as_str()));
        }
    }
    matches!(best, Some((_, "TRUST_FOLDER" | "TRUST_PARENT")))
}

/// The version of the Gemini CLI a process runs, read from the package.json
/// above its script (`node …/@google/gemini-cli/…`).
pub fn gemini_version(arguments: &[String]) -> Option<String> {
    arguments
        .iter()
        .skip(1)
        .filter(|a| Path::new(a).is_absolute() && a.contains("gemini"))
        .find_map(|a| package_version_above(Path::new(a), GEMINI_PACKAGE))
}

/// The installed `gemini`'s version: npm's `gemini.cmd` on Windows sits
/// beside the package's `node_modules`; elsewhere the command links into it.
pub fn installed_gemini_version(command: &Path) -> Option<String> {
    let dir = command.parent()?;
    let beside = dir
        .join("node_modules")
        .join("@google")
        .join("gemini-cli")
        .join("package.json");
    package_name_version(&beside, GEMINI_PACKAGE)
        .or_else(|| shim_target(command).and_then(|t| package_version_above(&t, GEMINI_PACKAGE)))
        .or_else(|| package_version_above(command, GEMINI_PACKAGE))
}

/// The script an npm shim (`gemini.cmd`, `gemini.ps1`, or the shell one in
/// `node_modules/.bin`) runs: the path it names under `@google/gemini-cli`,
/// relative to the shim's own folder (`%dp0%`, `$basedir`).
pub fn shim_target(shim: &Path) -> Option<PathBuf> {
    let meta = std::fs::metadata(shim).ok()?;
    if !meta.is_file() || meta.len() > 64 * 1024 {
        return None;
    }
    let text = String::from_utf8_lossy(&std::fs::read(shim).ok()?).into_owned();
    let normalized = text.replace('\\', "/");
    let marker = "@google/gemini-cli/";
    let at = normalized.find(marker)?;
    let start = normalized[..at]
        .rfind(['"', '\'', ' ', '='])
        .map_or(0, |i| i + 1);
    let end = normalized[at..]
        .find(['"', '\'', ' ', '\n', '\r'])
        .map_or(normalized.len(), |i| at + i);
    let raw = &normalized[start..end];
    let dir = shim.parent()?.to_string_lossy().replace('\\', "/");
    let path = ["%dp0%", "%~dp0", "$basedir", "${basedir}", "$PSScriptRoot"]
        .iter()
        .fold(raw.to_owned(), |path, token| path.replace(token, &dir));
    let path = PathBuf::from(path.replace("//", "/"));
    path.is_absolute().then_some(path)
}

/// The version in the nearest package.json named `name` above `path`,
/// links followed.
pub fn package_version_above(path: &Path, name: &str) -> Option<String> {
    let resolved = std::fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
    let mut folder = resolved.parent();
    for _ in 0..8 {
        let here = folder?;
        if let Some(version) = package_name_version(&here.join("package.json"), name) {
            return Some(version);
        }
        folder = here.parent();
    }
    None
}

fn package_name_version(manifest: &Path, name: &str) -> Option<String> {
    let json: Value = serde_json::from_slice(&std::fs::read(manifest).ok()?).ok()?;
    (json.get("name").and_then(Value::as_str) == Some(name))
        .then(|| {
            json.get("version")
                .and_then(Value::as_str)
                .map(str::to_owned)
        })
        .flatten()
}

// MARK: Copilot CLI

/// Copilot's file tools under Claude Code's argument names, so a request
/// and its diff read as Claude Code's: `path`, `old_str`, `new_str`,
/// `file_text`.
pub fn copilot_arguments(input: &Map<String, Value>) -> Map<String, Value> {
    let mut claude = input.clone();
    for (theirs, ours) in [
        ("path", "file_path"),
        ("old_str", "old_string"),
        ("new_str", "new_string"),
        ("file_text", "content"),
    ] {
        if !claude.contains_key(ours)
            && let Some(value) = input.get(theirs)
        {
            claude.insert(ours.to_owned(), value.clone());
        }
    }
    claude
}

/// The session's log, which tells of its permission prompts.
pub fn copilot_events(folder: &Path, session: &str) -> Option<PathBuf> {
    (!session.is_empty()
        && session.len() <= 128
        && !session.contains(['/', '\\'])
        && !session.contains(".."))
    .then(|| {
        folder
            .join("session-state")
            .join(session)
            .join("events.jsonl")
    })
}

/// What Copilot's last `permission.requested` says of the dialog it opens:
/// its id and whether its second choice approves the command for this
/// folder (a shell command's prompt that can offer it).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CopilotAsk {
    pub request: String,
    pub offers_always: bool,
}

/// Copilot may write the line a moment after its notification ran, so one
/// from before the card (`since`) is another prompt's.
pub fn copilot_ask(lines: &[String], since: Option<Time>) -> Option<CopilotAsk> {
    let (json, request) = lines.iter().rev().find_map(|line| {
        if !line.contains("\"permission.requested\"") {
            return None;
        }
        let json: Value = serde_json::from_str(line).ok()?;
        (json.get("type").and_then(Value::as_str) == Some("permission.requested")).then_some(())?;
        let request = json.get("data")?.get("requestId")?.as_str()?.to_owned();
        Some((json, request))
    })?;
    if let Some(since) = since {
        let stamp = super::hook_agents::timestamp(json.get("timestamp"))?;
        if stamp < since - 1.0 {
            return None;
        }
    }
    let data = json.get("data")?;
    let prompt = data.get("promptRequest");
    let always = prompt.and_then(|p| p.get("kind")).and_then(Value::as_str) == Some("commands")
        && prompt
            .and_then(|p| p.get("canOfferSessionApproval"))
            .and_then(Value::as_bool)
            == Some(true);
    Some(CopilotAsk {
        request,
        offers_always: always,
    })
}

// MARK: Answered in the agent

/// How the agent's own dialog was answered, as its log tells.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Settled {
    Allowed,
    Denied,
}

/// Whether the session's log says the dialog shown since `since` was
/// answered there: Gemini writes "Request cancelled." when it's turned down
/// (no hook runs then); Copilot writes `permission.completed`.
pub fn settled(
    provider: Provider,
    lines: &[String],
    since: Time,
    request: Option<&str>,
) -> Option<Settled> {
    let earliest = since - 1.0;
    for line in lines.iter().rev() {
        match provider {
            Provider::Gemini => {
                if !line.contains("Request cancelled.") {
                    continue;
                }
                let Ok(json) = serde_json::from_str::<Value>(line) else {
                    continue;
                };
                let Some(stamp) = super::hook_agents::timestamp(json.get("timestamp")) else {
                    continue;
                };
                if stamp >= earliest
                    && json.get("type").and_then(Value::as_str) == Some("info")
                    && json.get("content").and_then(Value::as_str) == Some("Request cancelled.")
                {
                    return Some(Settled::Denied);
                }
            }
            Provider::Copilot => {
                if !line.contains("\"permission.completed\"") {
                    continue;
                }
                let Ok(json) = serde_json::from_str::<Value>(line) else {
                    continue;
                };
                if json.get("type").and_then(Value::as_str) != Some("permission.completed") {
                    continue;
                }
                let Some(stamp) = super::hook_agents::timestamp(json.get("timestamp")) else {
                    continue;
                };
                if stamp < earliest {
                    continue;
                }
                let data = json.get("data");
                if let (Some(request), Some(id)) = (
                    request,
                    data.and_then(|d| d.get("requestId"))
                        .and_then(Value::as_str),
                ) && request != id
                {
                    continue;
                }
                let kind = data
                    .and_then(|d| d.get("result"))
                    .and_then(|r| r.get("kind"))
                    .and_then(Value::as_str)
                    .unwrap_or("");
                return Some(
                    if kind.starts_with("denied") || kind == "cancelled" || kind == "reject" {
                        Settled::Denied
                    } else {
                        Settled::Allowed
                    },
                );
            }
            _ => return None,
        }
    }
    None
}

/// The last lines of a log, at most `limit` bytes of it.
pub fn tail(path: &Path, limit: u64) -> Vec<String> {
    // The path comes from a hook: only a plain file is read, and only its end.
    if !std::fs::symlink_metadata(path).is_ok_and(|m| m.is_file()) {
        return Vec::new();
    }
    let Ok(mut file) = std::fs::File::open(path) else {
        return Vec::new();
    };
    let Ok(size) = file.seek(SeekFrom::End(0)) else {
        return Vec::new();
    };
    let start = size.saturating_sub(limit);
    if file.seek(SeekFrom::Start(start)).is_err() {
        return Vec::new();
    }
    let mut data = Vec::new();
    if file.take(limit).read_to_end(&mut data).is_err() {
        return Vec::new();
    }
    let text = String::from_utf8_lossy(&data);
    let mut lines: Vec<String> = text
        .split('\n')
        .filter(|l| !l.is_empty())
        .map(str::to_owned)
        .collect();
    // A cut first line is no whole record.
    if start > 0 && !lines.is_empty() {
        lines.remove(0);
    }
    lines
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn permission(always: bool) -> Permission {
        Permission::new("r", "Bash", Some("make"), always, 0.0)
    }

    #[test]
    fn versions_gate_the_island() {
        assert!(supports(Provider::Gemini, Some("0.72.1")));
        assert!(supports(Provider::Gemini, Some("0.66.0")));
        assert!(!supports(Provider::Gemini, Some("0.65.9")));
        assert!(!supports(Provider::Gemini, Some("0.26.0")));
        assert!(supports(Provider::Copilot, Some("1.0.122")));
        assert!(supports(Provider::Copilot, Some("1.0.105")));
        assert!(!supports(Provider::Copilot, Some("1.0.104")));
        assert!(!supports(Provider::Copilot, None));
        assert!(!supports(Provider::Copilot, Some("")));
        assert!(!supports(Provider::Copilot, Some("unknown")));
        assert!(!supports(Provider::Claude, Some("9.9.9")));
        assert!(at_least("1.0.122-3", "1.0.122"));
        assert!(at_least("v0.70.0", "0.66.0"));
        assert!(at_least("1.1", "1.0.105"));
        assert!(at_least("0.66", "0.66.0"));
        assert!(!at_least("1.0", "1.0.105"));
        assert!(!at_least("1..2", "1.0.0"));
        assert!(!at_least("99999999999.0", "1.0.0"));
    }

    #[test]
    fn keys_answer_the_dialog() {
        assert_eq!(
            keys(&Decision::Allow, &permission(false)),
            Some(vec![Key::Digit(1)])
        );
        assert_eq!(
            keys(&Decision::Deny, &permission(false)),
            Some(vec![Key::Escape])
        );
        assert_eq!(
            keys(&Decision::AllowAlways, &permission(true)),
            Some(vec![Key::Digit(2)])
        );
        assert_eq!(keys(&Decision::AllowAlways, &permission(false)), None);
        let mut question = permission(false);
        question.questions = vec![super::super::models::Question::default()];
        assert_eq!(keys(&Decision::Allow, &question), None);
    }

    #[test]
    fn the_dialog_must_still_be_on_screen() {
        let lines = |l: &[&str]| l.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        let gemini = lines(&[
            "│ Allow execution of [Shell]?",
            "│ ● 1. Allow once",
            "│   2. Allow for this session",
            "│   3. No, suggest changes (esc)",
        ]);
        let editor = lines(&[
            "│ ● 1. Allow once",
            "│   2. Modify with external editor",
            "│   3. No, suggest changes (esc)",
        ]);
        let idle = lines(&[" >   Type your message or @path/to/file"]);
        let copilot = lines(&[
            "│ ❯ 1. Yes",
            "│   2. Yes, and don't ask again for `rm` in this directory",
            "│   3. No, and tell Copilot what to do differently (Esc to stop)",
        ]);
        assert_eq!(
            dialog_shows(Provider::Gemini, true, &gemini, ""),
            Some(true)
        );
        assert_eq!(
            dialog_shows(Provider::Gemini, false, &editor, ""),
            Some(true)
        );
        assert_eq!(
            dialog_shows(Provider::Gemini, true, &editor, ""),
            Some(false)
        );
        assert_eq!(
            dialog_shows(Provider::Gemini, false, &idle, ""),
            Some(false)
        );
        assert_eq!(
            dialog_shows(Provider::Copilot, true, &copilot, ""),
            Some(true)
        );
        // A Windows console's other buffer shows nothing of the agent: its log
        // is the check there; any other screen read is the one shown.
        assert_eq!(
            dialog_shows(Provider::Copilot, false, &lines(&["C:\\\\vors>"]), ""),
            if cfg!(windows) { None } else { Some(false) }
        );
        assert_eq!(
            dialog_shows(
                Provider::Copilot,
                true,
                &lines(&["│ ❯ 1. Yes", "│   2. No (Esc)"]),
                ""
            ),
            Some(false)
        );
        // The dialog must name what the card asks about.
        assert_eq!(
            dialog_shows(Provider::Gemini, false, &gemini, "rm -rf build"),
            Some(false)
        );
        assert_eq!(screen_needle("/w/app/src/package.ts"), "package.ts");
        assert_eq!(screen_needle("C:\\\\w\\\\a.ts"), "a.ts");
        assert_eq!(
            screen_needle("npm run build -- --watch --verbose\nmore"),
            "npm run build -- --w"
        );
        assert_eq!(
            dialog_shows(Provider::Claude, false, &copilot, ""),
            Some(false)
        );
        let mut scrolled = gemini.clone();
        scrolled.extend(std::iter::repeat_n("output".to_string(), 40));
        assert_ne!(
            dialog_shows(Provider::Gemini, false, &scrolled, ""),
            Some(true)
        );
    }

    #[test]
    fn gemini_build_files_have_no_always() {
        let map = |v: Value| v.as_object().cloned().unwrap();
        for path in [
            "/w/package.json",
            "/w/Dockerfile.dev",
            "/w/tools/rules.MK",
            "C:\\w\\Cargo.toml",
        ] {
            assert!(
                !gemini_offers_always(&map(json!({"type": "edit", "filePath": path}))),
                "{path}"
            );
        }
        assert!(gemini_offers_always(&map(
            json!({"type": "edit", "filePath": "/w/src/package.ts"})
        )));
    }

    #[test]
    fn gemini_always_only_where_it_is_second() {
        let map = |v: Value| v.as_object().cloned().unwrap();
        assert!(gemini_offers_always(&map(
            json!({"type": "exec", "command": "make"})
        )));
        assert!(gemini_offers_always(&map(json!({"type": "edit"}))));
        assert!(gemini_offers_always(&map(json!({"type": "info"}))));
        assert!(gemini_offers_always(&map(
            json!({"type": "exec", "untrustedFlags": []})
        )));
        assert!(!gemini_offers_always(&map(
            json!({"type": "exec", "untrustedFlags": ["--x"]})
        )));
        assert!(!gemini_offers_always(&map(
            json!({"type": "exec", "modifiedBuildFiles": ["Makefile"]})
        )));
        assert!(!gemini_offers_always(&map(
            json!({"type": "edit", "isBuildFile": true})
        )));
        assert!(!gemini_offers_always(&map(json!({"type": "mcp"}))));
        assert!(!gemini_offers_always(&Map::new()));
    }

    #[test]
    fn gemini_settings_trust_and_version() {
        let transcript =
            "/home/someone/.gemini/tmp/work/chats/session-2026-12-07T23-05-a2f00832.jsonl";
        assert_eq!(
            gemini_settings(transcript),
            Some(PathBuf::from("/home/someone/.gemini/settings.json"))
        );
        assert_eq!(gemini_settings("/tmp/x.jsonl"), None);
        let dir = std::env::temp_dir().join(format!("openbar-417-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let settings = dir.join("settings.json");
        let project = dir.join("code").join("app");
        std::fs::create_dir_all(&project).unwrap();
        let project = project.to_string_lossy().into_owned();
        let code = dir.join("code").to_string_lossy().into_owned();
        // Folder trust is on by default: a folder no rule trusts gets no Always.
        assert!(!gemini_allows_always(&settings, &project));
        let trusted = dir.join("trustedFolders.json");
        let write_rules = |rules: Value| std::fs::write(&trusted, rules.to_string()).unwrap();
        write_rules(json!({ code.clone(): "TRUST_FOLDER" }));
        assert!(gemini_allows_always(&settings, &project));
        write_rules(json!({ code.clone(): "TRUST_FOLDER", project.clone(): "DO_NOT_TRUST" }));
        assert!(!gemini_allows_always(&settings, &project));
        write_rules(json!({ format!("{project}/x"): "TRUST_PARENT" }));
        assert!(gemini_allows_always(&settings, &project));
        std::fs::write(
            &settings,
            r#"{"security": {"folderTrust": {"enabled": false}}}"#,
        )
        .unwrap();
        assert!(gemini_allows_always(&settings, "/anywhere"));
        std::fs::write(
            &settings,
            r#"{"security": {"folderTrust": {"enabled": false}, "disableAlwaysAllow": true}}"#,
        )
        .unwrap();
        assert!(!gemini_allows_always(&settings, "/anywhere"));
        std::fs::write(
            &settings,
            r#"{"security": {"folderTrust": {"enabled": false}}, "admin": {"secureModeEnabled": true}}"#,
        )
        .unwrap();
        assert!(!gemini_allows_always(&settings, "/anywhere"));
        std::fs::write(&settings, "{not json").unwrap();
        assert!(!gemini_allows_always(&settings, "/anywhere"));

        let package = dir
            .join("npm")
            .join("node_modules")
            .join("@google")
            .join("gemini-cli");
        std::fs::create_dir_all(package.join("bundle")).unwrap();
        std::fs::write(
            package.join("package.json"),
            r#"{"name":"@google/gemini-cli","version":"0.72.1"}"#,
        )
        .unwrap();
        std::fs::write(package.join("bundle").join("gemini.js"), "").unwrap();
        std::fs::write(
            dir.join("npm").join("package.json"),
            r#"{"name":"other","version":"9.9.9"}"#,
        )
        .unwrap();
        let script = package
            .join("bundle")
            .join("gemini.js")
            .to_string_lossy()
            .into_owned();
        assert_eq!(
            gemini_version(&["node".into(), script]),
            Some("0.72.1".into())
        );
        assert_eq!(
            gemini_version(&["node".into(), "/nowhere/gemini.js".into()]),
            None
        );
        // npm's shim on Windows sits beside node_modules.
        let shim = dir.join("npm").join("gemini.cmd");
        std::fs::write(&shim, "@echo off").unwrap();
        assert_eq!(installed_gemini_version(&shim), Some("0.72.1".into()));
        // A shim in node_modules/.bin (npm --prefix) names the script beside it.
        let bin = dir.join("npm").join("node_modules").join(".bin");
        std::fs::create_dir_all(&bin).unwrap();
        let local = bin.join("gemini.cmd");
        std::fs::write(
            &local,
            "@ECHO off\r\nCALL :find_dp0\r\nendLocal & \"%_prog%\"  \"%dp0%\\..\\@google\\gemini-cli\\bundle\\gemini.js\" %*\r\n",
        )
        .unwrap();
        assert_eq!(installed_gemini_version(&local), Some("0.72.1".into()));
        let sh = bin.join("gemini-sh");
        std::fs::write(
            &sh,
            "#!/bin/sh\nexec node  \"$basedir/../@google/gemini-cli/bundle/gemini.js\" \"$@\"\n",
        )
        .unwrap();
        assert_eq!(installed_gemini_version(&sh), Some("0.72.1".into()));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn copilot_prompts_and_arguments() {
        assert_eq!(
            copilot_events(Path::new("/h/.copilot"), "e079"),
            Some(PathBuf::from("/h/.copilot/session-state/e079/events.jsonl"))
        );
        assert_eq!(copilot_events(Path::new("/h/.copilot"), "../x"), None);
        assert_eq!(copilot_events(Path::new("/h/.copilot"), ""), None);
        let lines = vec![
            r#"{"type":"hook.end","data":{},"timestamp":"2026-12-07T23:02:15.217Z"}"#.to_owned(),
            r#"{"type":"permission.requested","data":{"requestId":"ceea","promptRequest":{"kind":"commands","canOfferSessionApproval":true}},"timestamp":"2026-12-07T23:02:15.217Z"}"#.to_owned(),
        ];
        assert_eq!(
            copilot_ask(&lines, None),
            Some(CopilotAsk {
                request: "ceea".into(),
                offers_always: true
            })
        );
        // One logged before the card was shown is another prompt's.
        let asked =
            super::super::hook_agents::timestamp(Some(&json!("2026-12-07T23:02:15Z"))).unwrap();
        assert!(copilot_ask(&lines, Some(asked)).is_some());
        assert_eq!(copilot_ask(&lines, Some(asked + 60.0)), None);
        let write = vec![r#"{"type":"permission.requested","data":{"requestId":"w","promptRequest":{"kind":"write","canOfferSessionApproval":true}}}"#.to_owned()];
        assert_eq!(
            copilot_ask(&write, None).map(|a| a.offers_always),
            Some(false)
        );
        assert_eq!(copilot_ask(&["nope".to_owned()], None), None);
        let input = json!({"path": "/w/a.ts", "old_str": "a", "new_str": "b"});
        let claude = copilot_arguments(input.as_object().unwrap());
        assert_eq!(claude.get("file_path"), Some(&json!("/w/a.ts")));
        assert_eq!(claude.get("new_string"), Some(&json!("b")));
    }

    #[test]
    fn answers_in_the_agent_are_read_from_its_log() {
        let since =
            super::super::hook_agents::timestamp(Some(&json!("2026-12-07T23:05:49Z"))).unwrap();
        let gemini = vec![
            r#"{"id":"bf18","timestamp":"2026-12-07T23:05:49.828Z","type":"gemini","toolCalls":[{"status":"cancelled"}]}"#.to_owned(),
            r#"{"id":"7b41","timestamp":"2026-12-07T23:06:00.705Z","type":"info","content":"Request cancelled."}"#.to_owned(),
        ];
        assert_eq!(
            settled(Provider::Gemini, &gemini, since, None),
            Some(Settled::Denied)
        );
        assert_eq!(settled(Provider::Gemini, &gemini, since + 60.0, None), None);
        assert_eq!(settled(Provider::Gemini, &gemini[..1], since, None), None);
        let copilot = vec![r#"{"type":"permission.completed","data":{"requestId":"ceea","result":{"kind":"denied-interactively-by-user"}},"timestamp":"2026-12-07T23:05:55.231Z"}"#.to_owned()];
        assert_eq!(
            settled(Provider::Copilot, &copilot, since, Some("ceea")),
            Some(Settled::Denied)
        );
        assert_eq!(
            settled(Provider::Copilot, &copilot, since, Some("other")),
            None
        );
        let approved = vec![r#"{"type":"permission.completed","data":{"requestId":"a","result":{"kind":"approved-for-location"}},"timestamp":"2026-12-07T23:05:55.231Z"}"#.to_owned()];
        assert_eq!(
            settled(Provider::Copilot, &approved, since, None),
            Some(Settled::Allowed)
        );
        assert_eq!(settled(Provider::Claude, &copilot, since, None), None);

        let dir = std::env::temp_dir().join(format!("openbar-417-tail-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let log = dir.join("events.jsonl");
        std::fs::write(&log, format!("{}\nline two\nline three\n", "x".repeat(300))).unwrap();
        assert_eq!(
            tail(&log, 30),
            vec!["line two".to_owned(), "line three".to_owned()]
        );
        assert_eq!(tail(&log, 1 << 20).len(), 3);
        assert!(tail(&dir.join("none"), 100).is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
