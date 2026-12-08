// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! `openbar --agent-compat`: the Hooks page's own install, read and trust
//! steps without the window, for the nightly agent check (#407). It puts
//! the island's hooks, plugin or mod into an agent under `$HOME` exactly as
//! the app does, and says what the page would show for that row, so the
//! check runs Openbar's code rather than a copy of it.
//!
//! ```text
//! openbar --agent-compat install <agent> [--folder <dir>]
//! openbar --agent-compat state <agent> [--folder <dir>]
//! openbar --agent-compat trust <agent> --folder <dir>
//! ```
//!
//! `--folder` is a config folder the person added on the Hooks page (a
//! second Codex home, a `TRAECLI_HOME`). `trust` writes what Codex's or
//! TRAE CLI's hook review writes once the person trusts the island's hooks.
//! Each prints one JSON line and exits 0, or prints why it can't and exits 1.

use std::path::{Path, PathBuf};

use serde_json::{Value, json};

use super::page::{self, FolderSetting, Place, Target, codex_trust};
use super::{installer, page_service};
use crate::sessions::models::Provider;

/// What was asked, read from the arguments after `--agent-compat`.
#[derive(Debug, PartialEq, Eq)]
pub struct Request {
    pub action: Action,
    pub provider: Provider,
    pub folder: Option<PathBuf>,
}

#[derive(Debug, PartialEq, Eq, Clone, Copy)]
pub enum Action {
    Install,
    State,
    Trust,
}

/// The request in `args` (the whole command line), or why it isn't one.
pub fn parse(args: &[String]) -> Result<Request, String> {
    let at = args
        .iter()
        .position(|a| a == "--agent-compat")
        .ok_or("no --agent-compat")?;
    let rest = &args[at + 1..];
    let action = match rest.first().map(String::as_str) {
        Some("install") => Action::Install,
        Some("state") => Action::State,
        Some("trust") => Action::Trust,
        other => return Err(format!("unknown action {other:?}: install, state or trust")),
    };
    let key = rest.get(1).ok_or("no agent named")?;
    let provider = Provider::from_key(key)
        .filter(|p| *p != Provider::Custom)
        .ok_or_else(|| format!("unknown agent {key:?}"))?;
    let folder = match rest.iter().position(|a| a == "--folder") {
        Some(i) => Some(
            rest.get(i + 1)
                .filter(|f| !f.is_empty())
                .map(PathBuf::from)
                .ok_or("--folder needs a folder")?,
        ),
        None => None,
    };
    if action == Action::Trust {
        if !matches!(provider, Provider::Codex | Provider::Traecli) {
            return Err(format!("{key} has no hook review to trust"));
        }
        if folder.is_none() {
            return Err("trust needs --folder".into());
        }
    }
    if provider == Provider::Codex && folder.is_none() && action == Action::Install {
        // Codex's own home is heard through its app-server: nothing goes in.
        return Err("codex takes hooks only in a folder: pass --folder".into());
    }
    Ok(Request {
        action,
        provider,
        folder,
    })
}

pub fn main(args: &[String]) -> ! {
    let result = parse(args).and_then(|request| run(&request));
    match result {
        Ok(line) => {
            println!("{line}");
            std::process::exit(0)
        }
        Err(e) => {
            eprintln!("openbar --agent-compat: {e}");
            std::process::exit(1)
        }
    }
}

fn run(request: &Request) -> Result<Value, String> {
    let env = page_service::env().ok_or("no home folder or program path")?;
    let mut ctx = page_service::context(&env);
    if let Some(folder) = &request.folder {
        std::fs::create_dir_all(folder).map_err(|e| format!("{}: {e}", folder.display()))?;
        ctx.folders.push(FolderSetting {
            agent: request.provider.key().into(),
            path: folder.to_string_lossy().into_owned(),
            name: None,
        });
    }
    let find = |ctx: &page::Context| {
        row(
            &page::list(ctx),
            request.provider,
            request.folder.as_deref(),
        )
        .ok_or_else(|| format!("no Hooks page row for {}", request.provider.key()))
    };
    let target = find(&ctx)?;
    match request.action {
        Action::State => {}
        Action::Install => page::install(&target, &env)?,
        Action::Trust => {
            let folder = request.folder.as_deref().unwrap_or(Path::new(""));
            trust(request.provider, folder, &env.app)?;
        }
    }
    // Read again from disk, as the page would after the change.
    let mut again = page_service::context(&env);
    again.folders = ctx.folders;
    let mut line = report(&find(&again)?);
    // Where the island would listen, for a stand-in to take its place.
    line["endpoint"] = json!(env.endpoint);
    Ok(line)
}

/// The row the request is about: the agent's own, the first Claude
/// account's, or the one for the folder.
pub fn row(targets: &[Target], provider: Provider, folder: Option<&Path>) -> Option<Target> {
    targets
        .iter()
        .find(|t| {
            t.provider == provider
                && match (&t.place, folder) {
                    (Place::Claude(_), None) => true,
                    (Place::Agent(_, None), None) => true,
                    (Place::Agent(_, Some(own)), Some(asked)) => own == asked,
                    _ => false,
                }
        })
        .cloned()
}

pub fn report(target: &Target) -> Value {
    json!({
        "agent": target.provider.key(),
        "file": target.file.as_ref().map(|f| f.to_string_lossy().into_owned()),
        "state": target.state,
        "present": target.present,
    })
}

/// Writes the trust Codex's or TRAE CLI's hook review keeps once the person
/// trusts every hook of the island's in `folder`, beside what the config
/// already holds.
fn trust(provider: Provider, folder: &Path, app: &str) -> Result<(), String> {
    let file = folder.join("hooks.json");
    let settings = installer::read(&file).map_err(|e| e.to_string())?;
    let marker = installer::marker(app);
    let (expected, config) = match provider {
        Provider::Codex => (
            codex_trust::expected(&file, &settings, &marker),
            folder.join("config.toml"),
        ),
        _ => {
            let path = codex_trust::real_path(&file);
            let expected = crate::sessions::trae::expected_trust(&settings, &marker)
                .into_iter()
                .map(|(key, hash)| (format!("{path}:{key}"), hash))
                .collect();
            (expected, crate::sessions::trae::cli_config(folder))
        }
    };
    if expected.is_empty() {
        return Err(format!("no hooks of the island's in {}", file.display()));
    }
    let before = std::fs::read_to_string(&config).unwrap_or_default();
    std::fs::write(&config, trusting(&before, &expected))
        .map_err(|e| format!("{}: {e}", config.display()))
}

/// The config with a `[hooks.state."<key>"]` table for each hook, as the
/// review writes them. A key trusted by an older hash gets the new one in
/// its own table, since TOML takes a table once; one trusted by this hash
/// is left as it is.
pub fn trusting(config: &str, expected: &std::collections::BTreeMap<String, String>) -> String {
    let held = codex_trust::trusted_hashes(config);
    let mut lines: Vec<String> = config.lines().map(str::to_owned).collect();
    let mut added = String::new();
    for (key, hash) in expected {
        if held.get(key) == Some(hash) {
            continue;
        }
        // A Windows path's backslashes are escaped in a TOML key, as Codex writes them.
        let quoted = key.replace('\\', "\\\\").replace('"', "\\\"");
        let header = format!("[hooks.state.\"{quoted}\"]");
        let line = format!("trusted_hash = \"{hash}\"");
        if held.contains_key(key)
            && let Some(at) = lines.iter().position(|l| l.trim() == header)
        {
            let end = lines[at + 1..]
                .iter()
                .position(|l| l.trim_start().starts_with('['))
                .map_or(lines.len(), |i| at + 1 + i);
            match (at + 1..end).find(|i| lines[*i].trim_start().starts_with("trusted_hash")) {
                Some(i) => lines[i] = line,
                None => lines.insert(at + 1, line),
            }
            continue;
        }
        added.push_str(&format!("\n{header}\n{line}\n"));
    }
    let mut out = lines.join("\n");
    if !out.is_empty() && (config.ends_with('\n') || !added.is_empty()) {
        out.push('\n');
    }
    out + &added
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn reads_each_action_and_its_agent() {
        let request = parse(&args(&["openbar", "--agent-compat", "install", "gemini"])).unwrap();
        assert_eq!(request.action, Action::Install);
        assert_eq!(request.provider, Provider::Gemini);
        assert_eq!(request.folder, None);
        let request = parse(&args(&[
            "openbar",
            "--agent-compat",
            "trust",
            "codex",
            "--folder",
            "/tmp/c",
        ]))
        .unwrap();
        assert_eq!(request.action, Action::Trust);
        assert_eq!(request.folder, Some(PathBuf::from("/tmp/c")));
        assert_eq!(
            parse(&args(&["x", "--agent-compat", "state", "claude"]))
                .unwrap()
                .action,
            Action::State
        );
    }

    #[test]
    fn turns_away_what_it_cannot_do() {
        let fails = |list: &[&str]| parse(&args(list)).unwrap_err();
        assert!(fails(&["x", "--agent-compat"]).contains("unknown action"));
        assert!(fails(&["x", "--agent-compat", "remove", "gemini"]).contains("unknown action"));
        assert!(fails(&["x", "--agent-compat", "install"]).contains("no agent"));
        assert!(fails(&["x", "--agent-compat", "install", "nope"]).contains("unknown agent"));
        assert!(
            fails(&["x", "--agent-compat", "install", "custom"]).contains("unknown agent"),
            "a tool added by hand is not an agent"
        );
        assert!(
            fails(&["x", "--agent-compat", "install", "gemini", "--folder"])
                .contains("needs a folder")
        );
        assert!(
            fails(&["x", "--agent-compat", "trust", "gemini", "--folder", "/f"])
                .contains("no hook review")
        );
        assert!(fails(&["x", "--agent-compat", "trust", "codex"]).contains("needs --folder"));
        assert!(fails(&["x", "--agent-compat", "install", "codex"]).contains("--folder"));
    }

    #[test]
    fn trusting_adds_each_hook_once_beside_the_persons_config() {
        let mut expected = std::collections::BTreeMap::new();
        expected.insert(
            "/h/hooks.json:stop:0:0".to_string(),
            "sha256:aa".to_string(),
        );
        expected.insert(
            "/h/hooks.json:pre_tool_use:0:0".to_string(),
            "sha256:bb".to_string(),
        );
        let config = "model = \"gpt-5\"";
        let once = trusting(config, &expected);
        assert!(once.starts_with("model = \"gpt-5\"\n"), "{once}");
        let held = codex_trust::trusted_hashes(&once);
        assert_eq!(held.len(), 2);
        assert_eq!(held["/h/hooks.json:stop:0:0"], "sha256:aa");
        assert_eq!(
            trusting(&once, &expected),
            once,
            "trusting twice changes nothing"
        );
        // A hook whose hash changed is trusted anew.
        expected.insert(
            "/h/hooks.json:stop:0:0".to_string(),
            "sha256:cc".to_string(),
        );
        let again = trusting(&once, &expected);
        assert!(
            again.contains("sha256:cc") && !again.contains("sha256:aa"),
            "{again}"
        );
        assert_eq!(
            again
                .matches(r#"[hooks.state."/h/hooks.json:stop:0:0"]"#)
                .count(),
            1,
            "TOML takes a table once: {again}"
        );
        assert_eq!(
            codex_trust::trusted_hashes(&again)["/h/hooks.json:stop:0:0"],
            "sha256:cc"
        );
        assert!(again.starts_with("model = \"gpt-5\"\n"));
    }

    /// The nightly check's stand-in island answers with these; they must
    /// stay what the island itself sends.
    #[test]
    fn the_stand_ins_answers_are_the_islands() {
        use crate::sessions::hook_message::{Decision, reply};
        let answers: Value = serde_json::from_str(include_str!(
            "../../../../.github/agent-compat/answers.json"
        ))
        .unwrap();
        let island = |decision| {
            serde_json::from_slice::<Value>(&reply(&decision, None, None, None)).unwrap()
        };
        assert_eq!(answers["claude"]["allow"], island(Decision::Allow));
        assert_eq!(answers["claude"]["deny"], island(Decision::Deny));
        // Codex's hooks take Claude Code's answers.
        assert_eq!(answers["codex"], answers["claude"]);
        // OpenCode's plugin, and Kilo Code's and MiMo Code's, which are forks of it.
        let plugin =
            |bytes: Option<Vec<u8>>| serde_json::from_slice::<Value>(&bytes.unwrap()).unwrap();
        for (agent, allow, deny) in [
            (
                "opencode",
                crate::sessions::hook_agents::opencode_reply(&Decision::Allow),
                crate::sessions::hook_agents::opencode_reply(&Decision::Deny),
            ),
            (
                "kilo",
                crate::sessions::kilo::reply(&Decision::Allow, &[]),
                crate::sessions::kilo::reply(&Decision::Deny, &[]),
            ),
            (
                "mimo",
                crate::sessions::mimo::reply(&Decision::Allow, &[]),
                crate::sessions::mimo::reply(&Decision::Deny, &[]),
            ),
        ] {
            assert_eq!(answers[agent]["allow"], plugin(allow), "{agent}");
            assert_eq!(answers[agent]["deny"], plugin(deny), "{agent}");
        }
    }

    #[test]
    fn picks_the_row_asked_for() {
        let target = |provider, place| Target {
            id: String::new(),
            provider,
            name: String::new(),
            folder: PathBuf::new(),
            file: None,
            whole_file: false,
            manual: false,
            present: false,
            derived: crate::diagnostics::hook_records::State::Missing,
            state: page::Shown::Missing,
            can_reinstall: false,
            can_remove: false,
            failure: None,
            place,
        };
        let folder = PathBuf::from("/f");
        let rows = vec![
            target(Provider::Claude, Place::Claude(PathBuf::from("/c"))),
            target(Provider::Codex, Place::Agent(Provider::Codex, None)),
            target(
                Provider::Codex,
                Place::Agent(Provider::Codex, Some(folder.clone())),
            ),
            target(Provider::Gemini, Place::Agent(Provider::Gemini, None)),
        ];
        assert!(matches!(
            row(&rows, Provider::Claude, None).unwrap().place,
            Place::Claude(_)
        ));
        assert_eq!(
            row(&rows, Provider::Codex, Some(&folder)).unwrap().place,
            Place::Agent(Provider::Codex, Some(folder.clone()))
        );
        assert_eq!(
            row(&rows, Provider::Codex, None).unwrap().place,
            Place::Agent(Provider::Codex, None)
        );
        assert!(row(&rows, Provider::Gemini, Some(&folder)).is_none());
        assert!(row(&rows, Provider::Kilo, None).is_none());
    }
}
