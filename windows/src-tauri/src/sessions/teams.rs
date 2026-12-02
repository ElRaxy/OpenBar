// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! Claude Code agent teams (#311). Every session with teams on has one team,
//! `session-<first 8 characters of its id>`, kept in
//! `<config>/teams/<team>/config.json` while the lead runs and removed when
//! it exits; the team's task list is `<config>/tasks/<team>/<id>.json`.
//! Teammates run inside the lead (its subagents, named by `agent_type`) or
//! each in a tmux or iTerm2 pane of its own, as a separate `claude` started
//! with `--agent-name`, `--team-name` and `--parent-session-id` that keeps
//! no registry record. See docs/claude-sessions-spike.md, "Agent teams".

use std::collections::{BTreeMap, HashMap};
use std::path::{Path, PathBuf};

use serde::Serialize;
use serde_json::Value;

use super::models::{Subagent, TaskProgress, TaskState, Time};

/// The lead's own entry in a team's members.
const LEAD_TYPE: &str = "team-lead";
/// The lead's notice when a pane teammate's ask waits in its terminal.
pub const WORKER_ASK: &str = "worker_permission_prompt";
/// How long a teammate's ask outlasts the lead's registry not yet saying it waits.
pub const ASK_SLACK: f64 = 10.0;

/// The team a session leads, named as Claude Code names it.
pub fn team_name(session_id: &str) -> String {
    let head: String = session_id.chars().take(8).collect();
    format!("session-{head}")
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() {
                c.to_ascii_lowercase()
            } else {
                '-'
            }
        })
        .collect()
}

/// The team's config file under a Claude config folder.
pub fn config_path(claude: &Path, session_id: &str) -> PathBuf {
    claude
        .join("teams")
        .join(team_name(session_id))
        .join("config.json")
}

/// The team's task list under a Claude config folder.
pub fn tasks_folder(claude: &Path, session_id: &str) -> PathBuf {
    claude.join("tasks").join(team_name(session_id))
}

/// Where a teammate runs, when not inside its lead.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Pane {
    Tmux,
    Iterm2,
}

/// A teammate as the team's config names it.
#[derive(Clone, Debug, PartialEq)]
pub struct Member {
    pub name: String,
    pub agent_type: String,
    pub color: Option<String>,
    pub pane: Option<Pane>,
    /// Pane teammates only: false once one rests or fails.
    pub active: Option<bool>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Config {
    pub name: String,
    /// The teammates, the lead left out.
    pub members: Vec<Member>,
}

/// The team the session leads, from its config file, when the file names
/// that session as its lead.
pub fn parse_config(data: &[u8], session_id: &str) -> Option<Config> {
    let value: Value = serde_json::from_slice(data).ok()?;
    let json = value.as_object()?;
    if json.get("leadSessionId").and_then(Value::as_str) != Some(session_id) {
        return None;
    }
    let text = |m: &serde_json::Map<String, Value>, key: &str| {
        m.get(key)
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
            .map(str::to_owned)
    };
    let members = json
        .get("members")
        .and_then(Value::as_array)
        .map(|list| {
            list.iter()
                .filter_map(Value::as_object)
                .filter(|m| text(m, "agentType").as_deref() != Some(LEAD_TYPE))
                .filter_map(|m| {
                    let name = text(m, "name")?;
                    let pane = match text(m, "backendType").as_deref() {
                        Some("tmux") => Some(Pane::Tmux),
                        Some("iterm2") => Some(Pane::Iterm2),
                        _ => None,
                    };
                    Some(Member {
                        agent_type: text(m, "agentType")
                            .unwrap_or_else(|| "general-purpose".into()),
                        color: text(m, "color"),
                        pane,
                        active: m.get("isActive").and_then(Value::as_bool),
                        name,
                    })
                })
                .take(64)
                .collect()
        })
        .unwrap_or_default();
    Some(Config {
        name: text(json, "name").unwrap_or_else(|| team_name(session_id)),
        members,
    })
}

/// "researcher needs permission for Bash": the lead's notice when a pane
/// teammate's ask waits in the lead's terminal.
pub fn worker_ask(message: &str) -> Option<(String, String)> {
    let (name, tool) = message.split_once(" needs permission for ")?;
    let name = name.trim();
    let tool = tool.trim().trim_end_matches('.');
    (!name.is_empty() && !tool.is_empty()).then(|| (name.to_owned(), tool.to_owned()))
}

/// A pane teammate's process, from its command line.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PaneArgs {
    pub name: String,
    pub team: String,
    pub lead_session: String,
}

pub fn pane_args<S: AsRef<str>>(args: &[S]) -> Option<PaneArgs> {
    let value = |flag: &str| {
        args.iter()
            .position(|a| a.as_ref() == flag)
            .and_then(|i| args.get(i + 1))
            .map(|v| v.as_ref().to_owned())
            .filter(|v| !v.is_empty())
    };
    let lead_session = value("--parent-session-id")?;
    let agent_id = value("--agent-id");
    let name = value("--agent-name").or_else(|| {
        agent_id
            .as_ref()
            .and_then(|id| id.split('@').next().map(str::to_owned))
    })?;
    let team = value("--team-name").or_else(|| {
        agent_id
            .as_ref()
            .and_then(|id| id.split_once('@').map(|(_, t)| t.to_owned()))
    })?;
    Some(PaneArgs {
        name,
        team,
        lead_session,
    })
}

/// Whether a subagent of the lead is the in-process teammate `name`: its
/// hooks name the teammate as their agent type, and its id starts with it.
pub fn is_teammate(agent: &Subagent, name: &str) -> bool {
    agent.agent_type == name
        || agent
            .id
            .strip_prefix('a')
            .and_then(|rest| rest.strip_prefix(name))
            .is_some_and(|rest| rest.starts_with('-'))
}

// MARK: What the island shows

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum MateState {
    Working,
    Idle,
    Waiting,
    Failed,
    ShutDown,
}

/// windows/src/sessions/types.ts `Teammate`.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Teammate {
    pub name: String,
    pub agent_type: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub color: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pane: Option<Pane>,
    pub state: MateState,
    pub since: Time,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub task: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub asks: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub activity: Option<String>,
    /// The held ask it is waiting on, when the island can answer it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub request_id: Option<String>,
}

/// windows/src/sessions/types.ts `Team`.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Team {
    pub name: String,
    pub members: Vec<Teammate>,
}

/// A pane teammate as its own hooks tell it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct PaneMate {
    pub working: bool,
    pub activity: Option<String>,
    pub ended: bool,
    pub failed: bool,
    pub last: Time,
}

/// What the engine keeps of a session's team between snapshots.
#[derive(Clone, Debug, Default)]
pub struct TeamState {
    pub config: Option<Config>,
    /// Teammates that left the config while the team lives: shut down.
    pub gone: BTreeMap<String, (Member, Time)>,
    pub panes: HashMap<String, PaneMate>,
    /// A pane teammate's ask waiting in the lead's terminal: who, what, when.
    pub worker_ask: Option<(String, String, Time)>,
    /// Which subagent each held ask came from.
    pub asks: HashMap<String, String>,
    /// When each teammate's shown state began.
    pub states: HashMap<String, (MateState, Time)>,
}

impl TeamState {
    /// A new reading of the config: members that left it are kept as gone.
    pub fn read(&mut self, config: Config, now: Time) {
        if let Some(before) = &self.config {
            for member in &before.members {
                if !config.members.iter().any(|m| m.name == member.name) {
                    self.gone
                        .entry(member.name.clone())
                        .or_insert_with(|| (member.clone(), now));
                }
            }
        }
        for member in &config.members {
            self.gone.remove(&member.name);
        }
        self.config = Some(config);
    }

    pub fn has_members(&self) -> bool {
        self.config.as_ref().is_some_and(|c| !c.members.is_empty()) || !self.gone.is_empty()
    }

    /// Whether a subagent of the lead is one of its in-process teammates.
    pub fn is_mate(&self, agent: &Subagent) -> bool {
        self.config
            .iter()
            .flat_map(|c| c.members.iter())
            .chain(self.gone.values().map(|(m, _)| m))
            .any(|m| m.pane.is_none() && is_teammate(agent, &m.name))
    }

    /// A pane teammate on a turn, for the lead's phase.
    pub fn pane_working(&self) -> bool {
        self.config.as_ref().is_some_and(|c| {
            c.members.iter().any(|m| {
                m.pane.is_some()
                    && self
                        .panes
                        .get(&m.name)
                        .map_or(m.active == Some(true), |p| p.working && !p.ended)
            })
        })
    }
}

/// Whether a pane teammate's transcript ends on an API error: its last
/// message is the error, with nothing asked of it since. Reads the file's end.
pub fn ends_on_error(path: &Path) -> bool {
    use std::io::{Read, Seek, SeekFrom};
    let Ok(mut file) = std::fs::File::open(path) else {
        return false;
    };
    let size = file.metadata().map(|m| m.len()).unwrap_or(0);
    let start = size.saturating_sub(64 * 1024);
    if file.seek(SeekFrom::Start(start)).is_err() {
        return false;
    }
    let mut tail = Vec::new();
    if file.read_to_end(&mut tail).is_err() {
        return false;
    }
    last_turn_failed(&tail)
}

/// The same, on the bytes of a transcript's end.
pub fn last_turn_failed(tail: &[u8]) -> bool {
    for line in tail.split(|&b| b == b'\n').rev() {
        let Ok(Value::Object(json)) = serde_json::from_slice::<Value>(line) else {
            continue;
        };
        match json.get("type").and_then(Value::as_str) {
            Some("assistant") => {
                return json.get("isApiErrorMessage").and_then(Value::as_bool) == Some(true);
            }
            Some("user") => return false,
            _ => {}
        }
    }
    false
}

/// The subject of the task `name` owns and is on, from the team's list.
pub fn task_of(tasks: Option<&TaskProgress>, name: &str) -> Option<String> {
    tasks?
        .items
        .iter()
        .find(|i| i.state == TaskState::Current && i.owner.as_deref() == Some(name))
        .map(|i| i.title.clone())
}

#[cfg(test)]
mod tests {
    use super::*;

    const CONFIG: &str = r#"{"name":"session-2464b545","createdAt":1796210855231,
      "leadAgentId":"team-lead@session-2464b545","leadSessionId":"2464b545-a278-4cf1-ace9-da71d6afa79a",
      "members":[
        {"agentId":"team-lead@session-2464b545","name":"team-lead","agentType":"team-lead","tmuxPaneId":"leader","backendType":"in-process"},
        {"agentId":"researcher@session-2464b545","name":"researcher","agentType":"general-purpose","color":"blue","tmuxPaneId":"in-process","backendType":"in-process"},
        {"agentId":"tester@session-2464b545","name":"tester","agentType":"qa-runner","color":"green","tmuxPaneId":"%2","backendType":"tmux","isActive":false}]}"#;

    #[test]
    fn names_the_team_as_claude_code_does() {
        assert_eq!(
            team_name("2464b545-a278-4cf1-ace9-da71d6afa79a"),
            "session-2464b545"
        );
        assert_eq!(team_name("AB_d"), "session-ab-d");
        assert!(
            config_path(Path::new("/h/.claude"), "2464b545-x")
                .ends_with("teams/session-2464b545/config.json")
        );
        assert!(
            tasks_folder(Path::new("/h/.claude"), "2464b545-x").ends_with("tasks/session-2464b545")
        );
    }

    #[test]
    fn reads_teammates_and_leaves_the_lead_out() {
        let config =
            parse_config(CONFIG.as_bytes(), "2464b545-a278-4cf1-ace9-da71d6afa79a").unwrap();
        assert_eq!(config.name, "session-2464b545");
        assert_eq!(config.members.len(), 2);
        assert_eq!(config.members[0].name, "researcher");
        assert_eq!(config.members[0].pane, None);
        assert_eq!(config.members[0].color.as_deref(), Some("blue"));
        assert_eq!(config.members[1].pane, Some(Pane::Tmux));
        assert_eq!(config.members[1].agent_type, "qa-runner");
        assert_eq!(config.members[1].active, Some(false));
    }

    #[test]
    fn ignores_a_config_of_another_lead_or_broken() {
        assert!(parse_config(CONFIG.as_bytes(), "someone-else").is_none());
        assert!(parse_config(b"{", "2464b545-a278-4cf1-ace9-da71d6afa79a").is_none());
        assert!(parse_config(b"[]", "x").is_none());
    }

    #[test]
    fn reads_the_worker_notice() {
        assert_eq!(
            worker_ask("researcher needs permission for Bash"),
            Some(("researcher".into(), "Bash".into()))
        );
        assert_eq!(worker_ask("Claude needs your permission"), None);
        assert_eq!(worker_ask(" needs permission for Bash"), None);
    }

    #[test]
    fn reads_a_pane_teammates_command_line() {
        let args = [
            "/u/.local/share/claude/versions/2.1.318",
            "--agent-id",
            "researcher@session-35a5ab0f",
            "--agent-name",
            "researcher",
            "--team-name",
            "session-35a5ab0f",
            "--agent-color",
            "blue",
            "--parent-session-id",
            "35a5ab0f-8169-45f3-9ab3-941c5bbc3be6",
        ];
        assert_eq!(
            pane_args(&args),
            Some(PaneArgs {
                name: "researcher".into(),
                team: "session-35a5ab0f".into(),
                lead_session: "35a5ab0f-8169-45f3-9ab3-941c5bbc3be6".into(),
            })
        );
        // Only the agent id: the name and team come from it.
        let short = [
            "claude",
            "--agent-id",
            "tester@session-1",
            "--parent-session-id",
            "lead",
        ];
        assert_eq!(
            pane_args(&short).map(|a| (a.name, a.team)),
            Some(("tester".into(), "session-1".into()))
        );
        assert_eq!(pane_args(&["claude", "--resume", "x"]), None);
    }

    #[test]
    fn knows_an_in_process_teammate_among_subagents() {
        let mate = Subagent::new("aresearcher-4e7318a99cc837d6", "researcher", 0.0);
        assert!(is_teammate(&mate, "researcher"));
        let untyped = Subagent::new("aresearcher-4e7318a99cc837d6", Subagent::UNTYPED, 0.0);
        assert!(is_teammate(&untyped, "researcher"));
        assert!(!is_teammate(&untyped, "research"));
        let other = Subagent::new("a1b2c3", "Explore", 0.0);
        assert!(!is_teammate(&other, "researcher"));
    }

    #[test]
    fn tells_a_transcript_that_ended_on_an_error() {
        let failed = br#"{"type":"user","message":{"role":"user","content":"go"}}
{"type":"attachment"}
{"type":"assistant","isApiErrorMessage":true,"error":"unknown","message":{"role":"assistant","model":"<synthetic>","stop_reason":"stop_sequence","content":[{"type":"text","text":"API Error: 400"}]}}
"#;
        assert!(last_turn_failed(failed));
        let went_on = [
            &failed[..],
            br#"{"type":"user","message":{"role":"user","content":"again"}}"#,
        ]
        .concat();
        assert!(!last_turn_failed(&went_on));
        assert!(!last_turn_failed(
            br#"{"type":"assistant","message":{"role":"assistant"}}"#
        ));
        assert!(!last_turn_failed(b""));
    }

    #[test]
    fn keeps_a_teammate_that_left_as_gone() {
        let mut state = TeamState::default();
        let full = parse_config(CONFIG.as_bytes(), "2464b545-a278-4cf1-ace9-da71d6afa79a").unwrap();
        state.read(full.clone(), 10.0);
        let mut fewer = full.clone();
        fewer.members.retain(|m| m.name != "tester");
        state.read(fewer, 20.0);
        assert_eq!(state.gone.get("tester").map(|g| g.1), Some(20.0));
        state.read(full, 30.0);
        assert!(state.gone.is_empty());
    }
}
