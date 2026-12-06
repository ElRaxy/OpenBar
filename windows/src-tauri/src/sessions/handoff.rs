// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! What a turn left behind (#404): the files it changed, the checks it ran
//! with how they went, and what is still open. Read on the machine from what
//! the agents already report, with no AI call. The rules are shared with the
//! Mac; both run `Tests/Fixtures/handoff-commands.json` and
//! `handoff-replies.json`.

use std::collections::{HashMap, HashSet};
use std::sync::LazyLock;

use regex::Regex;
use serde::Serialize;
use serde_json::{Map, Value};

use super::file_diff::{self, Change, FileDiff};
use super::models::{TaskProgress, TaskState, char_count, prefix, str_of};

/// Diffs kept for one turn, the latest ones.
pub const DIFFS_KEPT: usize = 30;
/// Characters kept of a check's command.
pub const LABEL_LIMIT: usize = 80;
/// Characters kept of a sentence read as an open item.
pub const SENTENCE_LIMIT: usize = 200;
/// Open items read from one reply.
pub const REPLY_ITEMS: usize = 20;
/// Tool ids remembered so a transcript read again counts nothing twice.
const SEEN_KEPT: usize = 10_000;

// MARK: Model

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum CheckKind {
    Test,
    Build,
    Lint,
    Typecheck,
    Format,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Outcome {
    Passed,
    Failed,
    /// It ended, but the agent never says whether it failed (Aider), or it
    /// was stopped or left running in the background.
    Unknown,
    Running,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct HandoffFile {
    /// Relative to the session's folder; only with previews on.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub path: Option<String>,
    pub added: i64,
    pub removed: i64,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct HandoffCheck {
    pub kind: CheckKind,
    /// The command's first line; only with previews on.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub label: Option<String>,
    pub outcome: Outcome,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub exit_code: Option<i64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum OpenSource {
    Task,
    Check,
    Reply,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct HandoffOpen {
    pub source: OpenSource,
    /// What is open, in the agent's words; only with previews on.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
}

/// What one turn changed, checked and left open, or the same across the
/// whole session.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Handoff {
    pub changed: Vec<HandoffFile>,
    pub changed_count: i64,
    pub added: i64,
    pub removed: i64,
    pub checks: Vec<HandoffCheck>,
    pub open: Vec<HandoffOpen>,
    pub open_count: i64,
    /// False with previews off, when the last reply was not read for open items.
    pub reply_read: bool,
    /// The turn's changes as diffs, with previews on.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub diffs: Option<Vec<FileDiff>>,
}

// MARK: What a tool brings

/// A check a shell tool runs, as known when it starts. Only the kind, a key
/// and, with previews, the first line of the command are kept.
#[derive(Clone, Debug, PartialEq)]
pub struct CheckRun {
    pub kind: CheckKind,
    pub key: u64,
    pub label: Option<String>,
    /// Left running in the background: its call ending says nothing of how it went.
    pub background: bool,
}

impl CheckRun {
    pub fn of(command: &str, previews: bool) -> Option<Self> {
        let kind = classify_command(command)?;
        Some(Self {
            kind,
            key: command_key(command),
            label: previews.then(|| label(command)).filter(|l| !l.is_empty()),
            background: false,
        })
    }
}

/// A file a tool changed: the path only to tell files apart, kept as text
/// with previews on.
#[derive(Clone, Debug, PartialEq)]
pub struct EditSeen {
    pub key: u64,
    pub path: Option<String>,
    pub added: i64,
    pub removed: i64,
    pub diff: Option<FileDiff>,
}

impl EditSeen {
    pub fn new(
        path: &str,
        added: i64,
        removed: i64,
        diff: Option<FileDiff>,
        previews: bool,
    ) -> Self {
        Self {
            key: fnv1a(path.as_bytes()),
            path: previews.then(|| path.to_owned()),
            added,
            removed,
            diff: diff.filter(|_| previews),
        }
    }
}

/// What a tool call adds to the handoff, carried with it from where its
/// input was read to where the session is kept.
#[derive(Clone, Debug, PartialEq)]
pub enum Seen {
    Check(CheckRun),
    /// Counted once the tool ends well (agents told of through hooks; Claude
    /// Code's edits come from its transcript instead).
    Edit(EditSeen),
}

/// The command a shell tool runs, from its input.
fn command_of(input: &Map<String, Value>) -> Option<String> {
    for key in ["command", "cmd", "commandLine", "script"] {
        match input.get(key) {
            Some(Value::String(text)) if !text.trim().is_empty() => return Some(text.clone()),
            Some(Value::Array(parts)) => {
                let parts: Vec<&str> = parts.iter().filter_map(Value::as_str).collect();
                if !parts.is_empty() {
                    return Some(parts.join(" "));
                }
            }
            _ => {}
        }
    }
    None
}

/// The check a Bash or PowerShell call runs, if it runs one.
pub fn check_of(tool: &str, input: &Map<String, Value>, previews: bool) -> Option<CheckRun> {
    if !matches!(tool, "Bash" | "PowerShell") {
        return None;
    }
    let command = command_of(input)?;
    let mut run = CheckRun::of(&shell_inner(&command), previews)?;
    run.background = input.get("run_in_background").and_then(Value::as_bool) == Some(true);
    Some(run)
}

/// The file an Edit or Write call of an agent heard through hooks changes,
/// with its lines read from the call alone (no file is read).
pub fn edit_of(tool: &str, input: &Map<String, Value>, previews: bool) -> Option<EditSeen> {
    if !matches!(tool, "Edit" | "MultiEdit" | "Write" | "NotebookEdit") {
        return None;
    }
    let diff = file_diff::diffs_with(tool, input, None, &|_| None, &|_| false)
        .into_iter()
        .next();
    let path = match &diff {
        Some(diff) => diff.path.clone(),
        None => [
            "file_path",
            "filePath",
            "path",
            "absolute_path",
            "notebook_path",
        ]
        .iter()
        .find_map(|key| str_of(input.get(*key)).filter(|p| !p.is_empty()))?
        .to_owned(),
    };
    let (added, removed) = diff
        .as_ref()
        .map_or((0, 0), |d| (d.added as i64, d.removed as i64));
    Some(EditSeen::new(&path, added, removed, diff, previews))
}

/// What a tool call of an agent heard through hooks brings to the handoff.
pub fn seen_of(tool: &str, input: &Map<String, Value>, previews: bool) -> Option<Box<Seen>> {
    check_of(tool, input, previews)
        .map(Seen::Check)
        .or_else(|| edit_of(tool, input, previews).map(Seen::Edit))
        .map(Box::new)
}

/// A Claude Code edit's diff, from its result's patch (with previews only).
pub fn patch_diff(outcome: &Map<String, Value>, path: &str) -> Option<FileDiff> {
    let diff = match outcome.get("structuredPatch").and_then(Value::as_array) {
        Some(hunks) if !hunks.is_empty() => {
            let mut text = String::new();
            for hunk in hunks {
                let n = |key: &str| hunk.get(key).and_then(Value::as_i64).unwrap_or(0);
                text.push_str(&format!(
                    "@@ -{},{} +{},{} @@\n",
                    n("oldStart"),
                    n("oldLines"),
                    n("newStart"),
                    n("newLines")
                ));
                for line in hunk
                    .get("lines")
                    .and_then(Value::as_array)
                    .into_iter()
                    .flatten()
                    .filter_map(Value::as_str)
                {
                    text.push_str(line);
                    text.push('\n');
                }
            }
            file_diff::patch(path, &text, None).into_iter().next()
        }
        _ if str_of(outcome.get("type")) == Some("create") => file_diff::patch(
            path,
            str_of(outcome.get("content")).unwrap_or(""),
            Some(Change::Add),
        )
        .into_iter()
        .next(),
        _ => None,
    }?;
    file_diff::limited(vec![diff]).into_iter().next()
}

// MARK: Ledger

#[derive(Clone, Debug, PartialEq)]
struct FileEntry {
    key: u64,
    path: Option<String>,
    added: i64,
    removed: i64,
}

#[derive(Clone, Debug, PartialEq)]
struct CheckEntry {
    /// The call that ran it last, which its end names.
    tool: String,
    key: u64,
    kind: CheckKind,
    label: Option<String>,
    outcome: Outcome,
    exit_code: Option<i64>,
    background: bool,
}

/// What a stretch of a session changed and checked: one turn, or all of it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Ledger {
    files: Vec<FileEntry>,
    checks: Vec<CheckEntry>,
    diffs: Vec<FileDiff>,
}

impl Ledger {
    pub fn is_empty(&self) -> bool {
        self.files.is_empty() && self.checks.is_empty()
    }

    fn edited(&mut self, edit: &EditSeen, diffs: bool) {
        match self.files.iter_mut().find(|f| f.key == edit.key) {
            Some(file) => {
                file.added += edit.added;
                file.removed += edit.removed;
                if file.path.is_none() {
                    file.path = edit.path.clone();
                }
            }
            None => self.files.push(FileEntry {
                key: edit.key,
                path: edit.path.clone(),
                added: edit.added,
                removed: edit.removed,
            }),
        }
        if diffs && let Some(diff) = &edit.diff {
            self.diffs.push(diff.clone());
            if self.diffs.len() > DIFFS_KEPT {
                let excess = self.diffs.len() - DIFFS_KEPT;
                self.diffs.drain(..excess);
            }
        }
    }

    /// The latest run of a command wins, and stands where it ran.
    fn started(&mut self, tool: &str, run: &CheckRun) {
        self.checks.retain(|c| c.key != run.key);
        self.checks.push(CheckEntry {
            tool: tool.to_owned(),
            key: run.key,
            kind: run.kind,
            label: run.label.clone(),
            outcome: Outcome::Running,
            exit_code: None,
            background: run.background,
        });
    }

    fn finished(&mut self, tool: &str, outcome: Outcome, exit_code: Option<i64>) {
        if let Some(check) = self.checks.iter_mut().find(|c| c.tool == tool) {
            check.outcome = if check.background && outcome == Outcome::Passed {
                Outcome::Unknown
            } else {
                outcome
            };
            if exit_code.is_some() {
                check.exit_code = exit_code;
            }
        }
    }

    /// The turn ended: a check still running was stopped with it, unless it
    /// went on in the background.
    fn settle(&mut self) {
        for check in &mut self.checks {
            if check.outcome == Outcome::Running && !check.background {
                check.outcome = Outcome::Unknown;
            }
        }
    }

    fn purge(&mut self) {
        for file in &mut self.files {
            file.path = None;
        }
        for check in &mut self.checks {
            check.label = None;
        }
        self.diffs.clear();
    }

    /// The handoff this ledger reads as, with what is open.
    fn build(
        &self,
        open: &[HandoffOpen],
        reply_read: bool,
        cwd: &str,
        previews: bool,
    ) -> Option<Handoff> {
        let mut open = open.to_vec();
        // A check that failed last is open, after the tasks and before the reply.
        let at = open
            .iter()
            .position(|o| o.source == OpenSource::Reply)
            .unwrap_or(open.len());
        let failed: Vec<HandoffOpen> = self
            .checks
            .iter()
            .filter(|c| c.outcome == Outcome::Failed)
            .map(|c| HandoffOpen {
                source: OpenSource::Check,
                text: c.label.clone().filter(|_| previews),
            })
            .collect();
        open.splice(at..at, failed);
        if self.files.is_empty() && self.checks.is_empty() && open.is_empty() {
            return None;
        }
        let changed: Vec<HandoffFile> = self
            .files
            .iter()
            .map(|f| HandoffFile {
                path: f
                    .path
                    .as_deref()
                    .filter(|_| previews)
                    .map(|p| relative(p, cwd)),
                added: f.added,
                removed: f.removed,
            })
            .collect();
        Some(Handoff {
            changed_count: changed.len() as i64,
            added: self.files.iter().map(|f| f.added).sum(),
            removed: self.files.iter().map(|f| f.removed).sum(),
            changed,
            checks: self
                .checks
                .iter()
                .map(|c| HandoffCheck {
                    kind: c.kind,
                    label: c.label.clone().filter(|_| previews),
                    outcome: c.outcome,
                    exit_code: c.exit_code,
                })
                .collect(),
            open_count: open.len() as i64,
            open,
            reply_read,
            // Each file named as the session's folder sees it, as `changed` does.
            diffs: (previews && !self.diffs.is_empty()).then(|| {
                self.diffs
                    .iter()
                    .map(|diff| FileDiff {
                        path: relative(&diff.path, cwd),
                        ..diff.clone()
                    })
                    .collect()
            }),
        })
    }
}

/// A session's handoff state: the turn under way or last ended, the whole
/// session, and the edits waiting for their call to end.
#[derive(Clone, Debug, Default)]
pub struct Ledgers {
    pub turn: Ledger,
    pub whole: Ledger,
    /// The turn before the one begun last, for a turn that turns out never
    /// to have run (Claude Code busy a moment writing a recap).
    before: Option<Ledger>,
    pending: HashMap<String, EditSeen>,
    /// Edits and checks already counted, by their call.
    seen: HashSet<String>,
}

impl Ledgers {
    /// A turn begins: its ledger starts empty.
    pub fn begin(&mut self) {
        self.whole.settle();
        self.before = Some(std::mem::take(&mut self.turn));
        self.pending.clear();
    }

    /// The turn last begun never ran: the one before it stands again.
    pub fn restore(&mut self) {
        if let Some(before) = self.before.take()
            && self.turn.is_empty()
        {
            self.turn = before;
        }
    }

    /// The turn ended.
    pub fn end(&mut self) {
        self.turn.settle();
        self.whole.settle();
    }

    /// First time only: a transcript read again from its start tells of
    /// every call once more.
    fn first(&mut self, id: &str) -> bool {
        if id.is_empty() {
            return true;
        }
        if self.seen.len() >= SEEN_KEPT {
            self.seen.clear();
        }
        self.seen.insert(id.to_owned())
    }

    /// A file changed, by the call `id`.
    pub fn edited(&mut self, id: &str, edit: EditSeen) {
        if !self.first(&format!("edit:{id}")) {
            return;
        }
        self.turn.edited(&edit, true);
        self.whole.edited(&edit, false);
    }

    /// A call began that runs a check, or will change a file once it ends well.
    pub fn started(&mut self, tool: &str, seen: Seen) {
        match seen {
            Seen::Check(run) => {
                if !self.first(&format!("check:{tool}")) {
                    return;
                }
                self.turn.started(tool, &run);
                self.whole.started(tool, &run);
            }
            Seen::Edit(edit) => {
                self.pending.insert(tool.to_owned(), edit);
            }
        }
    }

    /// The call ended: failed, ended well, or None when the agent never says.
    pub fn finished(&mut self, tool: &str, failed: Option<bool>, exit_code: Option<i64>) {
        let outcome = match failed {
            Some(true) => Outcome::Failed,
            Some(false) => Outcome::Passed,
            None => Outcome::Unknown,
        };
        self.turn.finished(tool, outcome, exit_code);
        self.whole.finished(tool, outcome, exit_code);
        if let Some(edit) = self.pending.remove(tool)
            && failed != Some(true)
        {
            self.edited(tool, edit);
        }
    }

    /// Previews went off: every path, command and diff goes.
    pub fn purge(&mut self) {
        self.turn.purge();
        self.whole.purge();
        if let Some(before) = &mut self.before {
            before.purge();
        }
        for edit in self.pending.values_mut() {
            edit.path = None;
            edit.diff = None;
        }
    }

    /// The handoff of the last turn and of the whole session, once the turn
    /// ended; none while a turn runs, nor for a turn that did nothing.
    pub fn handoffs(
        &self,
        ended: bool,
        tasks: Option<&TaskProgress>,
        last_text: Option<&str>,
        cwd: &str,
        previews: bool,
    ) -> (Option<Handoff>, Option<Handoff>) {
        if !ended {
            return (None, None);
        }
        let open = open_items(tasks, last_text.filter(|_| previews), previews);
        let turn = self.turn.build(&open, previews, cwd, previews);
        let mut whole = self.whole.build(&open, previews, cwd, previews);
        if let Some(whole) = &mut whole {
            // The diffs stay with the turn's handoff, which pages through them.
            whole.diffs = None;
        }
        (turn, whole)
    }
}

/// What is open before the checks: the tasks not done, then the reply's
/// items (with previews), each after the checks go in between.
fn open_items(
    tasks: Option<&TaskProgress>,
    reply: Option<&str>,
    previews: bool,
) -> Vec<HandoffOpen> {
    let mut open = Vec::new();
    let mut titles: HashSet<String> = HashSet::new();
    if let Some(tasks) = tasks {
        let listed: Vec<_> = tasks
            .items
            .iter()
            .filter(|i| i.state != TaskState::Done)
            .collect();
        if previews && !tasks.items.is_empty() {
            for item in listed {
                titles.insert(item.title.to_lowercase());
                open.push(HandoffOpen {
                    source: OpenSource::Task,
                    text: Some(item.title.clone()).filter(|t| !t.is_empty()),
                });
            }
        } else {
            for _ in 0..(tasks.total - tasks.done).max(0) {
                open.push(HandoffOpen {
                    source: OpenSource::Task,
                    text: None,
                });
            }
        }
    }
    if let Some(reply) = reply {
        for item in parse_open_items(reply) {
            if titles.contains(&item.to_lowercase()) {
                continue;
            }
            open.push(HandoffOpen {
                source: OpenSource::Reply,
                text: Some(item),
            });
        }
    }
    open
}

/// The path as the session's folder sees it.
fn relative(path: &str, cwd: &str) -> String {
    let cwd = cwd.trim_end_matches(['/', '\\']);
    if !cwd.is_empty()
        && let Some(rest) = path.strip_prefix(cwd)
        && let Some(rest) = rest.strip_prefix(['/', '\\'])
        && !rest.is_empty()
    {
        return rest.to_owned();
    }
    path.to_owned()
}

// MARK: Commands

/// FNV-1a, 64 bits.
pub fn fnv1a(bytes: &[u8]) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for byte in bytes {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    hash
}

/// The key two runs of one command share: its words, however spaced.
pub fn command_key(command: &str) -> u64 {
    fnv1a(
        command
            .split_whitespace()
            .collect::<Vec<_>>()
            .join(" ")
            .as_bytes(),
    )
}

/// The command's first line, clipped.
pub fn label(command: &str) -> String {
    let line = command.trim().lines().next().unwrap_or("").trim();
    if char_count(line) > LABEL_LIMIT {
        format!("{}…", prefix(line, LABEL_LIMIT - 1))
    } else {
        line.to_owned()
    }
}

/// The command a shell runs for `bash -lc '…'`, `sh -c "…"` and the like,
/// as Codex states its commands; anything else as it came.
pub fn shell_inner(command: &str) -> String {
    let trimmed = command.trim();
    let mut words = trimmed.splitn(3, char::is_whitespace);
    let (Some(shell), Some(flag), Some(rest)) = (words.next(), words.next(), words.next()) else {
        return trimmed.to_owned();
    };
    let shell = basename(shell);
    if !matches!(shell.as_str(), "bash" | "sh" | "zsh" | "dash" | "fish")
        || !matches!(flag, "-c" | "-lc" | "-ic" | "-cl")
    {
        return trimmed.to_owned();
    }
    let rest = rest.trim();
    for quote in ['\'', '"'] {
        if let Some(inner) = rest.strip_prefix(quote).and_then(|r| r.strip_suffix(quote)) {
            return inner.to_owned();
        }
    }
    rest.to_owned()
}

/// A tool's name as it is run: its file's name, lowercased, without the
/// Windows ending.
fn basename(word: &str) -> String {
    let name = word
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or(word)
        .to_lowercase();
    for end in [".exe", ".cmd", ".bat"] {
        if let Some(stem) = name.strip_suffix(end) {
            return stem.to_owned();
        }
    }
    name
}

/// What kind of check a shell command runs, from the first of its parts
/// that runs one; none for a command that runs no check.
pub fn classify_command(command: &str) -> Option<CheckKind> {
    command
        .replace("&&", "\n")
        .replace("||", "\n")
        .split([';', '|', '\n', '\r'])
        .find_map(classify_segment)
}

fn is_assignment(word: &str) -> bool {
    let Some((name, _)) = word.split_once('=') else {
        return false;
    };
    let mut chars = name.chars();
    chars
        .next()
        .is_some_and(|c| c.is_ascii_alphabetic() || c == '_')
        && chars.all(|c| c.is_ascii_alphanumeric() || c == '_')
}

fn is_redirection(word: &str) -> bool {
    word.starts_with('>')
        || word.starts_with('<')
        || word.starts_with("2>")
        || word.starts_with("1>")
        || word.starts_with("&>")
}

fn classify_segment(segment: &str) -> Option<CheckKind> {
    // Redirections go, with the file a bare `>` names.
    let mut words: Vec<&str> = Vec::new();
    let mut skip_next = false;
    for word in segment.split_whitespace() {
        if skip_next {
            skip_next = false;
            continue;
        }
        if is_redirection(word) {
            skip_next = word.ends_with('>') || word.ends_with('<');
            continue;
        }
        words.push(word);
    }
    let mut words: &[&str] = &words;
    // Settings, then wrappers, as long as they lead.
    loop {
        while words.first().is_some_and(|w| is_assignment(w)) {
            words = &words[1..];
        }
        let first = words.first()?;
        let head = basename(first);
        let second = words.get(1).copied();
        match head.as_str() {
            "sudo" | "time" | "nice" | "npx" | "bunx" | "pnpx" | "xvfb-run" | "env" => {
                words = &words[1..];
                while words.first().is_some_and(|w| w.starts_with('-')) {
                    words = &words[1..];
                }
            }
            "timeout" => {
                words = &words[1..];
                while words.first().is_some_and(|w| w.starts_with('-')) {
                    words = &words[1..];
                }
                if !words.is_empty() {
                    words = &words[1..];
                }
            }
            "bundle" | "pnpm" | "yarn" if second == Some("exec") => words = &words[2..],
            "bun" if second == Some("x") => words = &words[2..],
            "uv" | "poetry" | "pipenv" | "pdm" if second == Some("run") => words = &words[2..],
            "python" | "python3" | "py" if second == Some("-m") && words.len() > 2 => {
                words = &words[2..];
            }
            _ => break,
        }
    }
    let tool = basename(words.first()?);
    let args: Vec<&str> = words[1..].to_vec();
    let has = |flag: &str| args.contains(&flag);
    let plain: Vec<&str> = args
        .iter()
        .copied()
        .filter(|a| !a.starts_with('-') && !a.starts_with('+'))
        .collect();
    let first = plain.first().copied();
    use CheckKind::*;
    match tool.as_str() {
        "npm" | "yarn" | "pnpm" | "bun" => package_script(&tool, &args),
        "tsc" | "vue-tsc" => Some(Typecheck),
        "vitest" | "jest" | "mocha" | "ava" | "karma" => Some(Test),
        "playwright" => (first == Some("test")).then_some(Test),
        "cypress" => (first == Some("run")).then_some(Test),
        "eslint" | "oxlint" | "stylelint" | "swiftlint" | "flake8" | "pylint" | "rubocop"
        | "golangci-lint" => Some(Lint),
        "ruff" => match first {
            None | Some("check") => Some(Lint),
            Some("format") => has("--check").then_some(Format),
            _ => None,
        },
        "biome" => matches!(first, Some("lint" | "check")).then_some(Lint),
        "prettier" => {
            (has("--check") || has("-c") || has("--list-different") || has("-l")).then_some(Format)
        }
        "black" => has("--check").then_some(Format),
        "gofmt" => has("-l").then_some(Format),
        "mypy" | "pyright" => Some(Typecheck),
        "pytest" | "py.test" | "tox" | "nox" | "unittest" => Some(Test),
        "swift" => match first {
            Some("test") => Some(Test),
            Some("build") => Some(Build),
            _ => None,
        },
        "xcodebuild" => Some(
            if args
                .iter()
                .any(|a| *a == "test" || *a == "test-without-building")
            {
                Test
            } else {
                Build
            },
        ),
        "cargo" => match first {
            Some("test" | "nextest" | "t") => Some(Test),
            Some("build" | "b") => Some(Build),
            Some("check" | "c") => Some(Typecheck),
            Some("clippy") => Some(Lint),
            Some("fmt") => has("--check").then_some(Format),
            _ => None,
        },
        "go" => match first {
            Some("test") => Some(Test),
            Some("build") => Some(Build),
            Some("vet") => Some(Lint),
            _ => None,
        },
        "make" | "just" | "task" => {
            let mut target = None;
            let mut rest = args.iter();
            while let Some(arg) = rest.next() {
                if matches!(
                    *arg,
                    "-C" | "-f" | "--file" | "--directory" | "-I" | "-o" | "-W"
                ) {
                    rest.next();
                } else if arg.starts_with('-')
                    || is_assignment(arg)
                    || arg.chars().all(|c| c.is_ascii_digit())
                {
                    continue;
                } else {
                    target = Some(*arg);
                    break;
                }
            }
            match target {
                None | Some("build" | "all") => Some(Build),
                Some("test" | "tests" | "check") => Some(Test),
                Some("lint") => Some(Lint),
                Some("typecheck") => Some(Typecheck),
                _ => None,
            }
        }
        "gradle" | "gradlew" => plain.iter().find_map(|task| {
            let task = task.rsplit(':').next().unwrap_or(task);
            match task {
                "test" | "check" => Some(Test),
                "lint" => Some(Lint),
                _ if task == "build" || task.starts_with("assemble") => Some(Build),
                _ => None,
            }
        }),
        "mvn" | "mvnw" => plain.iter().find_map(|goal| match *goal {
            "test" | "verify" => Some(Test),
            "package" | "compile" | "install" => Some(Build),
            _ => None,
        }),
        "dotnet" => match first {
            Some("test") => Some(Test),
            Some("build") => Some(Build),
            _ => None,
        },
        "rspec" | "phpunit" | "pest" | "ctest" => Some(Test),
        "rake" | "rails" | "mix" => (first == Some("test")).then_some(Test),
        "deno" => match first {
            Some("test") => Some(Test),
            Some("lint") => Some(Lint),
            Some("check") => Some(Typecheck),
            _ => None,
        },
        "cmake" => has("--build").then_some(Build),
        "bazel" | "bazelisk" => match first {
            Some("test") => Some(Test),
            Some("build") => Some(Build),
            _ => None,
        },
        "build.sh" | "build.ps1" | "build" => Some(if args.iter().any(|a| a.contains("test")) {
            Test
        } else {
            Build
        }),
        "test.sh" => Some(Test),
        _ => None,
    }
}

/// A package manager's script: what `npm test`, `yarn lint` or `bun run
/// typecheck` runs, by the script's name.
fn package_script(tool: &str, args: &[&str]) -> Option<CheckKind> {
    let mut rest = args.iter().copied().filter(|a| !a.starts_with('-'));
    let mut script = rest.next()?;
    let ran = matches!(script, "run" | "run-script");
    if ran {
        script = rest.next()?;
    }
    let script = script.to_lowercase();
    // `npm ci` and its kin install; only `yarn ci` runs a script by that name.
    if !ran && script == "ci" && tool != "yarn" {
        return None;
    }
    let script = if script == "t" {
        "test".to_owned()
    } else {
        script
    };
    let head = script.split(':').next().unwrap_or(&script);
    use CheckKind::*;
    match head {
        "test" | "tests" | "e2e" | "spec" | "check" | "verify" | "ci" => Some(Test),
        "typecheck" | "type-check" | "types" | "check-types" | "tsc" => Some(Typecheck),
        "lint" | "eslint" => Some(Lint),
        "build" | "compile" => Some(Build),
        "format" | "fmt" | "prettier" => script.contains("check").then_some(Format),
        _ => None,
    }
}

// MARK: Replies

/// Headings that open a list of what is still to do, in every language
/// Openbar speaks.
const TODO_PHRASES: &[&str] = &[
    // en
    "next steps",
    "next step",
    "still to do",
    "to do",
    "todo",
    "remaining",
    "remaining work",
    "remaining tasks",
    "follow-ups",
    "follow ups",
    "follow-up",
    "followups",
    "what's left",
    "what is left",
    "open items",
    "outstanding",
    "left to do",
    "not done yet",
    "pending",
    // pt-BR
    "próximos passos",
    "ainda falta",
    "pendências",
    "pendente",
    "a fazer",
    "o que falta",
    "tarefas restantes",
    // es
    "próximos pasos",
    "siguientes pasos",
    "pendiente",
    "pendientes",
    "por hacer",
    "queda por hacer",
    "lo que falta",
    "tareas pendientes",
    // fr
    "prochaines étapes",
    "étapes suivantes",
    "reste à faire",
    "à faire",
    "ce qui reste",
    "points restants",
    "en attente",
    // de
    "nächste schritte",
    "noch zu tun",
    "offen",
    "offene punkte",
    "ausstehend",
    "was noch fehlt",
    "verbleibend",
    // it
    "prossimi passi",
    "passi successivi",
    "da fare",
    "ancora da fare",
    "cosa manca",
    "in sospeso",
    // ru
    "следующие шаги",
    "дальнейшие шаги",
    "осталось сделать",
    "что осталось",
    "нужно сделать",
    // uk
    "наступні кроки",
    "подальші кроки",
    "залишилось зробити",
    "що залишилось",
    "потрібно зробити",
    // sk
    "ďalšie kroky",
    "zostáva urobiť",
    "čo zostáva",
    "treba urobiť",
    // tr
    "sonraki adımlar",
    "yapılacaklar",
    "kalan işler",
    "eksikler",
    // ja
    "次のステップ",
    "次の手順",
    "残タスク",
    "残作業",
    "未対応",
    "今後の作業",
    "やること",
    // ko
    "다음 단계",
    "남은 작업",
    "할 일",
    "후속 작업",
    // zh-Hans
    "下一步",
    "后续步骤",
    "待办",
    "待办事项",
    "剩余工作",
    "未完成",
    // zh-TW / zh-HK
    "後續步驟",
    "待辦",
    "待辦事項",
    "剩餘工作",
    // pl
    "następne kroki",
    "kolejne kroki",
    "do zrobienia",
    "zostało do zrobienia",
    "pozostało",
    "co zostało",
];

/// Sentences that say something is still to do.
static CUES: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(concat!(
        "(?i)",
        // en
        r"still needs? to|still ha(?:ve|s) to",
        r"|not yet (?:deployed|tested|verified|run|pushed|merged|released|checked)",
        r"|remains? to be (?:done|deployed|tested)",
        r"|(?:is|are) still (?:pending|missing|required|open)",
        // de
        r"|muss noch|müssen noch|noch nicht (?:deployt|getestet|geprüft|veröffentlicht)",
        // fr
        r"|il reste à|il faut encore|pas encore (?:déployé|testé|vérifié)",
        // es
        r"|todavía hay que|aún falta|falta (?:desplegar|probar)",
        // pt
        r"|ainda falta|ainda precisa",
        // it
        r"|bisogna ancora|resta da|non ancora (?:testato|distribuito|verificato)",
        // ru, uk, sk, tr
        r"|ещё нужно|еще нужно|ещё не|еще не",
        r"|ще потрібно|ще не",
        r"|ešte treba|ešte nie je",
        r"|hâlâ gerek|henüz (?:test|dağıtıl)",
        // ja, ko, zh, pl
        r"|まだ.*必要|未(?:テスト|デプロイ)",
        r"|아직.*필요",
        r"|还需要|還需要|尚未",
        r"|trzeba jeszcze|jeszcze nie (?:wdrożon|przetestowan|sprawdzon)",
    ))
    .expect("cue pattern")
});

/// A list item: its indent, whether it is a checkbox and ticked, and its text.
struct ListItem<'a> {
    indent: usize,
    checkbox: Option<bool>,
    text: &'a str,
}

fn list_item(line: &str) -> Option<ListItem<'_>> {
    let body = line.trim_start();
    let indent: usize = line[..line.len() - body.len()]
        .chars()
        .map(|c| if c == '\t' { 4 } else { 1 })
        .sum();
    let rest = if let Some(rest) = ["- ", "* ", "+ ", "• "]
        .iter()
        .find_map(|marker| body.strip_prefix(marker))
    {
        rest
    } else {
        let digits = body.chars().take_while(char::is_ascii_digit).count();
        if digits == 0 {
            return None;
        }
        let after = &body[digits..];
        after
            .strip_prefix(". ")
            .or_else(|| after.strip_prefix(") "))?
    };
    let rest = rest.trim_start();
    let (checkbox, text) = if let Some(text) = rest.strip_prefix("[ ]") {
        (Some(false), text)
    } else if let Some(text) = rest
        .strip_prefix("[x]")
        .or_else(|| rest.strip_prefix("[X]"))
    {
        (Some(true), text)
    } else {
        (None, rest)
    };
    Some(ListItem {
        indent,
        checkbox,
        text,
    })
}

/// A heading's text: `## Next steps`, a line that is only `**Next steps:**`,
/// or a short line ending in a colon.
fn heading(line: &str) -> Option<String> {
    let line = line.trim();
    if line.is_empty() {
        return None;
    }
    let hashes = line.chars().take_while(|c| *c == '#').count();
    if (1..=6).contains(&hashes) {
        let rest = &line[hashes..];
        if rest.is_empty() || rest.starts_with(char::is_whitespace) {
            return Some(rest.trim().to_owned());
        }
    }
    let unwrapped = line.strip_suffix(':').unwrap_or(line);
    for mark in ["**", "__"] {
        if let Some(inner) = unwrapped
            .strip_prefix(mark)
            .and_then(|r| r.strip_suffix(mark))
            && !inner.trim().is_empty()
            && !inner.contains(mark)
        {
            return Some(inner.to_owned());
        }
    }
    if char_count(line) <= 60 && (line.ends_with(':') || line.ends_with('：')) {
        return Some(line.to_owned());
    }
    None
}

/// A heading as the phrases are written: no emphasis, no closing colon or
/// punctuation, lowercase.
fn normalized_heading(text: &str) -> String {
    let text: String = text
        .chars()
        .filter(|c| !matches!(c, '*' | '_' | '`'))
        .collect();
    text.trim()
        .trim_end_matches(|c: char| {
            c.is_whitespace()
                || matches!(
                    c,
                    ':' | '：' | '.' | '。' | '!' | '！' | '?' | '？' | '…' | ';' | ','
                )
        })
        .to_lowercase()
}

fn is_cjk(text: &str) -> bool {
    text.chars().any(|c| c as u32 >= 0x3000)
}

fn opens_todo(heading: &str) -> bool {
    let text = normalized_heading(heading);
    TODO_PHRASES.iter().any(|phrase| {
        if text == *phrase {
            return true;
        }
        let Some(rest) = text.strip_prefix(phrase) else {
            return false;
        };
        is_cjk(phrase) || rest.chars().next().is_some_and(|c| !c.is_alphanumeric())
    })
}

/// An item as it reads: no emphasis, trimmed.
fn item_text(text: &str) -> String {
    text.replace("**", "").replace("__", "").trim().to_owned()
}

/// A paragraph's sentences, each with its closing mark.
fn sentences(line: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut current = String::new();
    let mut chars = line.chars().peekable();
    while let Some(c) = chars.next() {
        current.push(c);
        let ends = match c {
            '。' | '！' | '？' => true,
            '.' | '!' | '?' => chars.peek().is_none_or(|n| n.is_whitespace()),
            _ => false,
        };
        if ends {
            out.push(std::mem::take(&mut current));
        }
    }
    out.push(current);
    out.into_iter()
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty())
        .collect()
}

/// The open items a reply names: the list under a heading like "Next steps",
/// unchecked boxes, and sentences that say something still needs doing.
pub fn parse_open_items(reply: &str) -> Vec<String> {
    let mut items: Vec<String> = Vec::new();
    let mut known: HashSet<String> = HashSet::new();
    let mut add = |text: String, items: &mut Vec<String>| {
        if text.is_empty() || items.len() >= REPLY_ITEMS {
            return;
        }
        if known.insert(text.to_lowercase()) {
            items.push(text);
        }
    };
    let mut fence: Option<&str> = None;
    // Inside a todo section, the indent of its first item once it has one.
    let mut section: Option<Option<usize>> = None;
    for line in reply.lines() {
        let trimmed = line.trim_start();
        // Code blocks go first, fences and all.
        if let Some(mark) = fence {
            if trimmed.starts_with(mark) {
                fence = None;
            }
            continue;
        }
        if let Some(mark) = ["```", "~~~"].into_iter().find(|m| trimmed.starts_with(m)) {
            fence = Some(mark);
            continue;
        }
        if trimmed.is_empty() {
            continue;
        }
        if let Some(item) = list_item(line) {
            match &mut section {
                Some(indent) => {
                    let first = *indent.get_or_insert(item.indent);
                    if item.indent <= first && item.checkbox != Some(true) {
                        add(item_text(item.text), &mut items);
                    }
                }
                None => {
                    if item.checkbox == Some(false) {
                        add(item_text(item.text), &mut items);
                    }
                }
            }
            continue;
        }
        if let Some(text) = heading(line) {
            section = opens_todo(&text).then_some(None);
            continue;
        }
        // Lines indented under an item belong to it.
        if section.is_some() {
            if line.starts_with(char::is_whitespace) {
                continue;
            }
            section = None;
        }
        for sentence in sentences(line) {
            if CUES.is_match(&sentence) {
                let text = if char_count(&sentence) > SENTENCE_LIMIT {
                    prefix(&sentence, SENTENCE_LIMIT).to_owned()
                } else {
                    sentence
                };
                add(text, &mut items);
            }
        }
    }
    items
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sessions::models::TaskItem;
    use serde_json::json;

    #[derive(serde::Deserialize)]
    struct Cases<T> {
        cases: Vec<T>,
    }

    #[derive(serde::Deserialize)]
    struct CommandCase {
        command: String,
        kind: Option<String>,
    }

    #[derive(serde::Deserialize)]
    struct ReplyCase {
        name: String,
        reply: String,
        items: Vec<String>,
    }

    fn kind_name(kind: Option<CheckKind>) -> Option<String> {
        kind.map(|k| {
            serde_json::to_value(k)
                .unwrap()
                .as_str()
                .unwrap()
                .to_owned()
        })
    }

    #[test]
    fn every_shared_command_case_classifies_as_the_mac_does() {
        let cases: Cases<CommandCase> = serde_json::from_str(include_str!(
            "../../../../Tests/Fixtures/handoff-commands.json"
        ))
        .unwrap();
        assert!(cases.cases.len() > 50);
        let wrong: Vec<String> = cases
            .cases
            .iter()
            .filter(|c| kind_name(classify_command(&c.command)) != c.kind)
            .map(|c| {
                format!(
                    "{:?}: {:?}, expected {:?}",
                    c.command,
                    kind_name(classify_command(&c.command)),
                    c.kind
                )
            })
            .collect();
        assert!(wrong.is_empty(), "{wrong:#?}");
    }

    #[test]
    fn every_shared_reply_case_reads_as_the_mac_does() {
        let cases: Cases<ReplyCase> = serde_json::from_str(include_str!(
            "../../../../Tests/Fixtures/handoff-replies.json"
        ))
        .unwrap();
        assert!(cases.cases.len() > 20);
        let wrong: Vec<String> = cases
            .cases
            .iter()
            .filter(|c| parse_open_items(&c.reply) != c.items)
            .map(|c| format!("{}: {:?}", c.name, parse_open_items(&c.reply)))
            .collect();
        assert!(wrong.is_empty(), "{wrong:#?}");
    }

    #[test]
    fn commands_beyond_the_shared_cases() {
        assert_eq!(classify_command("npm ci"), None, "npm ci installs");
        assert_eq!(classify_command("npm run ci"), Some(CheckKind::Test));
        assert_eq!(
            classify_command("make -C windows test"),
            Some(CheckKind::Test)
        );
        assert_eq!(
            classify_command("mvn clean install"),
            Some(CheckKind::Build)
        );
        assert_eq!(
            classify_command("./gradlew clean :app:test"),
            Some(CheckKind::Test)
        );
        assert_eq!(classify_command("cargo.exe test"), Some(CheckKind::Test));
        assert_eq!(
            classify_command("npm test > out.log"),
            Some(CheckKind::Test)
        );
        assert_eq!(classify_command("make > build.log"), Some(CheckKind::Build));
        assert_eq!(classify_command(""), None);
        assert_eq!(classify_command("   "), None);
        assert_eq!(shell_inner("/bin/bash -lc 'cargo test'"), "cargo test");
        assert_eq!(shell_inner("zsh -c \"npm run lint\""), "npm run lint");
        assert_eq!(shell_inner("npm test"), "npm test");
    }

    #[test]
    fn keys_ignore_spacing_and_labels_are_clipped() {
        assert_eq!(command_key("npm   test"), command_key(" npm test\n"));
        assert_ne!(command_key("npm test"), command_key("npm run test"));
        // FNV-1a's published value for "a".
        assert_eq!(fnv1a(b"a"), 0xaf63_dc4c_8601_ec8c);
        let long = format!("cargo test {}", "x".repeat(200));
        assert_eq!(char_count(&label(&long)), LABEL_LIMIT);
        assert_eq!(label("npm test\necho done"), "npm test");
    }

    fn run(command: &str, previews: bool) -> Seen {
        Seen::Check(CheckRun::of(command, previews).unwrap())
    }

    fn edit(path: &str, added: i64, removed: i64, previews: bool) -> EditSeen {
        let diff = previews.then(|| FileDiff {
            path: path.to_owned(),
            added: added as usize,
            removed: removed as usize,
            ..Default::default()
        });
        EditSeen::new(path, added, removed, diff, previews)
    }

    #[test]
    fn nothing_done_is_no_handoff() {
        let ledgers = Ledgers::default();
        assert_eq!(ledgers.handoffs(true, None, None, "/p", true), (None, None));
        assert_eq!(
            ledgers.handoffs(true, None, Some("All done. Tests pass."), "/p", true),
            (None, None)
        );
    }

    #[test]
    fn a_running_turn_has_no_handoff_yet() {
        let mut ledgers = Ledgers::default();
        ledgers.begin();
        ledgers.edited("t1", edit("/p/a.ts", 3, 1, true));
        assert_eq!(
            ledgers.handoffs(false, None, None, "/p", true),
            (None, None)
        );
        assert!(ledgers.handoffs(true, None, None, "/p", true).0.is_some());
    }

    #[test]
    fn a_turn_counts_its_files_and_lines_and_starts_over_with_the_next() {
        let mut ledgers = Ledgers::default();
        ledgers.begin();
        ledgers.edited("t1", edit("/p/src/a.ts", 3, 1, true));
        ledgers.edited("t2", edit("/p/src/a.ts", 2, 0, true));
        ledgers.edited("t3", edit("/p/b.ts", 1, 1, true));
        ledgers.end();
        let (turn, whole) = ledgers.handoffs(true, None, None, "/p", true);
        let turn = turn.unwrap();
        assert_eq!(turn.changed_count, 2);
        assert_eq!((turn.added, turn.removed), (6, 2));
        assert_eq!(turn.changed[0].path.as_deref(), Some("src/a.ts"));
        assert_eq!((turn.changed[0].added, turn.changed[0].removed), (5, 1));
        assert_eq!(turn.diffs.as_ref().map(Vec::len), Some(3));
        assert!(
            whole.unwrap().diffs.is_none(),
            "the session's handoff carries no diffs"
        );

        // Read again from the start, the same calls count nothing twice.
        ledgers.edited("t1", edit("/p/src/a.ts", 3, 1, true));
        assert_eq!(
            ledgers
                .handoffs(true, None, None, "/p", true)
                .0
                .unwrap()
                .added,
            6
        );

        ledgers.begin();
        ledgers.edited("t4", edit("/p/c.ts", 1, 0, true));
        ledgers.end();
        let (turn, whole) = ledgers.handoffs(true, None, None, "/p", true);
        assert_eq!(turn.unwrap().changed_count, 1, "a new turn starts empty");
        let whole = whole.unwrap();
        assert_eq!(whole.changed_count, 3, "the session keeps every file");
        assert_eq!((whole.added, whole.removed), (7, 2));
    }

    #[test]
    fn diffs_keep_the_latest_thirty() {
        let mut ledgers = Ledgers::default();
        for i in 0..40 {
            ledgers.edited(&format!("t{i}"), edit(&format!("/p/{i}.ts"), 1, 0, true));
        }
        let turn = ledgers.handoffs(true, None, None, "/p", true).0.unwrap();
        let diffs = turn.diffs.unwrap();
        assert_eq!(diffs.len(), DIFFS_KEPT);
        assert_eq!(
            diffs[0].path, "10.ts",
            "named as the session's folder sees it"
        );
        assert_eq!(turn.changed_count, 40);
    }

    #[test]
    fn the_latest_run_of_a_check_wins_and_moves_to_the_end() {
        let mut ledgers = Ledgers::default();
        ledgers.begin();
        ledgers.started("c1", run("npm test", true));
        ledgers.finished("c1", Some(true), Some(1));
        ledgers.started("c2", run("cargo clippy", true));
        ledgers.finished("c2", Some(false), Some(0));
        ledgers.started("c3", run("npm  test", true));
        ledgers.finished("c3", Some(false), Some(0));
        // The first run's end, heard late, changes nothing.
        ledgers.finished("c1", Some(true), Some(1));
        ledgers.end();
        let turn = ledgers.handoffs(true, None, None, "/p", true).0.unwrap();
        let checks: Vec<(CheckKind, Outcome)> =
            turn.checks.iter().map(|c| (c.kind, c.outcome)).collect();
        assert_eq!(
            checks,
            vec![
                (CheckKind::Lint, Outcome::Passed),
                (CheckKind::Test, Outcome::Passed)
            ]
        );
        assert_eq!(
            turn.open_count, 0,
            "a check that passed at last is not open"
        );
        assert_eq!(turn.checks[1].label.as_deref(), Some("npm  test"));
        assert_eq!(turn.checks[1].exit_code, Some(0));
    }

    #[test]
    fn a_failed_check_is_open_between_the_tasks_and_the_reply() {
        let mut ledgers = Ledgers::default();
        ledgers.begin();
        ledgers.started("c1", run("npm run typecheck", true));
        ledgers.finished("c1", Some(true), Some(2));
        ledgers.end();
        let tasks = TaskProgress {
            done: 1,
            total: 3,
            current: None,
            items: vec![
                TaskItem {
                    title: "Write the parser".into(),
                    state: TaskState::Done,
                    owner: None,
                },
                TaskItem {
                    title: "Deploy to staging".into(),
                    state: TaskState::Current,
                    owner: None,
                },
                TaskItem {
                    title: "Tell the team".into(),
                    state: TaskState::Pending,
                    owner: None,
                },
            ],
        };
        let reply = "## Next steps\n- deploy to staging\n- Watch the logs";
        let turn = ledgers
            .handoffs(true, Some(&tasks), Some(reply), "/p", true)
            .0
            .unwrap();
        let open: Vec<(OpenSource, Option<&str>)> = turn
            .open
            .iter()
            .map(|o| (o.source, o.text.as_deref()))
            .collect();
        assert_eq!(
            open,
            vec![
                (OpenSource::Task, Some("Deploy to staging")),
                (OpenSource::Task, Some("Tell the team")),
                (OpenSource::Check, Some("npm run typecheck")),
                (OpenSource::Reply, Some("Watch the logs")),
            ]
        );
        assert_eq!(turn.open_count, 4);
        assert!(turn.reply_read);
        assert_eq!(turn.checks[0].exit_code, Some(2));
    }

    #[test]
    fn open_items_alone_make_a_handoff() {
        let ledgers = Ledgers::default();
        let tasks = TaskProgress {
            done: 1,
            total: 3,
            ..Default::default()
        };
        // Previews off: the list's items are not kept, its counts are.
        let turn = ledgers
            .handoffs(
                true,
                Some(&tasks),
                Some("## Next steps\n- Deploy"),
                "/p",
                false,
            )
            .0
            .unwrap();
        assert_eq!(turn.open_count, 2);
        assert!(
            turn.open
                .iter()
                .all(|o| o.source == OpenSource::Task && o.text.is_none())
        );
        assert!(!turn.reply_read, "the reply is not read with previews off");
        assert_eq!(turn.changed_count, 0);
    }

    #[test]
    fn previews_off_keeps_counts_and_kinds_only() {
        let mut ledgers = Ledgers::default();
        ledgers.begin();
        ledgers.edited("t1", edit("/p/a.ts", 2, 1, true));
        ledgers.started("c1", run("cargo test", true));
        ledgers.finished("c1", Some(true), Some(101));
        ledgers.end();
        ledgers.purge();
        let (turn, whole) =
            ledgers.handoffs(true, None, Some("We still need to deploy."), "/p", false);
        for handoff in [turn.unwrap(), whole.unwrap()] {
            assert_eq!(handoff.changed_count, 1);
            assert_eq!((handoff.added, handoff.removed), (2, 1));
            assert!(handoff.changed.iter().all(|f| f.path.is_none()));
            assert!(handoff.checks.iter().all(|c| c.label.is_none()));
            assert!(handoff.open.iter().all(|o| o.text.is_none()));
            assert_eq!(handoff.open_count, 1, "only the failed check");
            assert!(handoff.diffs.is_none());
            assert!(!handoff.reply_read);
            let json = serde_json::to_string(&handoff).unwrap();
            assert!(!json.contains("a.ts") && !json.contains("cargo"), "{json}");
        }
        // Previews back on: what was purged stays gone.
        let turn = ledgers.handoffs(true, None, None, "/p", true).0.unwrap();
        assert!(turn.changed[0].path.is_none() && turn.checks[0].label.is_none());
        assert!(turn.diffs.is_none());
    }

    #[test]
    fn an_agent_that_never_says_how_a_command_went_leaves_it_unknown() {
        let mut ledgers = Ledgers::default();
        ledgers.begin();
        ledgers.started("a1", run("pytest", true));
        ledgers.finished("a1", None, None);
        ledgers.started("a2", run("ruff check .", true));
        // Stopped before it ended.
        ledgers.end();
        let turn = ledgers.handoffs(true, None, None, "/p", true).0.unwrap();
        assert!(turn.checks.iter().all(|c| c.outcome == Outcome::Unknown));
        assert_eq!(turn.open_count, 0);
    }

    #[test]
    fn a_check_left_in_the_background_says_nothing_by_its_call_ending() {
        let input = json!({"command": "npm test", "run_in_background": true});
        let check = check_of("Bash", input.as_object().unwrap(), true).unwrap();
        assert!(check.background);
        let mut ledgers = Ledgers::default();
        ledgers.started("b1", Seen::Check(check));
        ledgers.finished("b1", Some(false), None);
        ledgers.end();
        let turn = ledgers.handoffs(true, None, None, "/p", true).0.unwrap();
        assert_eq!(turn.checks[0].outcome, Outcome::Unknown);
    }

    #[test]
    fn hook_agents_edits_count_once_their_call_ends_well() {
        let write = json!({"file_path": "/p/new.ts", "content": "a\nb\n"});
        let replace = json!({"file_path": "/p/a.ts", "old_string": "x", "new_string": "y\nz"});
        let mut ledgers = Ledgers::default();
        ledgers.begin();
        ledgers.started(
            "w",
            *seen_of("Write", write.as_object().unwrap(), true).unwrap(),
        );
        ledgers.started(
            "e",
            *seen_of("Edit", replace.as_object().unwrap(), true).unwrap(),
        );
        ledgers.started(
            "f",
            *seen_of("Edit", replace.as_object().unwrap(), true).unwrap(),
        );
        ledgers.finished("w", Some(false), None);
        ledgers.finished("e", None, None);
        ledgers.finished("f", Some(true), None);
        ledgers.end();
        let turn = ledgers.handoffs(true, None, None, "/p", true).0.unwrap();
        assert_eq!(turn.changed_count, 2);
        assert_eq!((turn.added, turn.removed), (4, 1));
        assert_eq!(turn.diffs.map(|d| d.len()), Some(2));
        assert!(seen_of("Read", replace.as_object().unwrap(), true).is_none());
        assert!(seen_of("Bash", json!({"command": "ls"}).as_object().unwrap(), true).is_none());
    }

    #[test]
    fn a_turn_that_never_ran_gives_the_last_one_back() {
        let mut ledgers = Ledgers::default();
        ledgers.begin();
        ledgers.edited("t1", edit("/p/a.ts", 1, 0, true));
        ledgers.end();
        ledgers.begin();
        ledgers.restore();
        assert_eq!(
            ledgers
                .handoffs(true, None, None, "/p", true)
                .0
                .unwrap()
                .changed_count,
            1
        );
    }

    #[test]
    fn a_claude_patch_reads_as_a_diff() {
        let outcome = json!({"filePath": "/p/a.ts", "structuredPatch": [
            {"oldStart": 1, "oldLines": 2, "newStart": 1, "newLines": 3, "lines": [" keep", "-old", "+new", "+more"]}
        ]});
        let diff = patch_diff(outcome.as_object().unwrap(), "/p/a.ts").unwrap();
        assert_eq!((diff.added, diff.removed), (2, 1));
        assert_eq!(diff.path, "/p/a.ts");
        let created = json!({"type": "create", "filePath": "/p/b.ts", "content": "a\nb\nc", "structuredPatch": []});
        let diff = patch_diff(created.as_object().unwrap(), "/p/b.ts").unwrap();
        assert_eq!((diff.added, diff.change), (3, Change::Add));
    }

    #[test]
    fn serializes_as_the_island_reads_it() {
        let mut ledgers = Ledgers::default();
        ledgers.begin();
        ledgers.edited("t1", edit("/p/src/a.ts", 3, 1, false));
        ledgers.started("c1", run("npm test", true));
        ledgers.finished("c1", Some(true), Some(1));
        ledgers.end();
        let turn = ledgers.handoffs(true, None, None, "/p", true).0.unwrap();
        let value = serde_json::to_value(&turn).unwrap();
        assert_eq!(
            value,
            json!({
                "changed": [{"added": 3, "removed": 1}],
                "changedCount": 1,
                "added": 3,
                "removed": 1,
                "checks": [{"kind": "test", "label": "npm test", "outcome": "failed", "exitCode": 1}],
                "open": [{"source": "check", "text": "npm test"}],
                "openCount": 1,
                "replyRead": true,
            })
        );
    }
}
