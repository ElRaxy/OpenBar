// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! OpenClaw, the personal agent (`openclaw`, #316), as the Mac's
//! AgentOpenClaw.swift. One gateway runs every session, whether its turn
//! came from the terminal UI (`openclaw tui`), the Control UI or a chat app.
//! The island puts a plugin of its own into the gateway: a folder in
//! `<state>/extensions` and an entry in `openclaw.json` that enables it and
//! lets it hear the turns (`allowConversationAccess`), which OpenClaw keeps
//! from plugins it didn't ship.
//!
//! The plugin (openclaw-plugin.js) tells the island what each session does.
//! While the island runs it is also an approval client of the gateway, as
//! the gateway's owner with its token: the island's answer goes back with
//! `approval.resolve`, and a reply with `chat.send`. OpenClaw asks for none
//! unless the person turned its exec approvals on.

use std::path::{Path, PathBuf};

use serde_json::{Map, Value, json};

use super::hook_agents::installer::{State, own_name};
use crate::hooks::installer as claude;

const PLUGIN: &str = include_str!("openclaw-plugin.js");

fn env_dir(name: &str) -> Option<PathBuf> {
    std::env::var_os(name)
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
}

/// OpenClaw's state folder: `OPENCLAW_STATE_DIR`, or `.openclaw` (with a
/// profile, `.openclaw-<profile>`) in `OPENCLAW_HOME` or the home folder.
pub fn folder(home: &Path) -> PathBuf {
    if let Some(state) = env_dir("OPENCLAW_STATE_DIR") {
        return state;
    }
    let base = env_dir("OPENCLAW_HOME").unwrap_or_else(|| home.to_path_buf());
    match std::env::var("OPENCLAW_PROFILE") {
        Ok(profile) if !profile.is_empty() && profile != "default" => {
            base.join(format!(".openclaw-{profile}"))
        }
        _ => base.join(".openclaw"),
    }
}

/// The config the gateway reads: `OPENCLAW_CONFIG_PATH`, or `openclaw.json`
/// in the state folder.
pub fn config(home: &Path) -> PathBuf {
    env_dir("OPENCLAW_CONFIG_PATH").unwrap_or_else(|| folder(home).join("openclaw.json"))
}

/// The plugin's id, which names its folder too: the app's, so builds of the
/// island each have their own.
pub fn id(app: &str) -> String {
    own_name(app)
}

/// The island's plugin folder in a state folder.
pub fn plugin(folder: &Path, app: &str) -> PathBuf {
    folder.join("extensions").join(id(app))
}

/// The plugin's code, the file the Hooks page shows.
pub fn entry(folder: &Path, app: &str) -> PathBuf {
    plugin(folder, app).join("index.js")
}

pub fn source(endpoint: &str, app: &str) -> Vec<u8> {
    let literal = serde_json::to_string(endpoint).unwrap_or_else(|_| "\"\"".into());
    PLUGIN
        .replace("\"__OPENBAR_SOCKET__\"", &literal)
        .replace("__OPENBAR_MARKER__", &claude::marker(app))
        .replace("__OPENBAR_ID__", &id(app))
        .into_bytes()
}

fn pretty(value: &Value) -> Vec<u8> {
    let mut data = serde_json::to_vec_pretty(&claude::sorted(value)).unwrap_or_default();
    data.push(b'\n');
    data
}

pub fn manifest(app: &str) -> Vec<u8> {
    pretty(&json!({
        "id": id(app),
        "name": "Openbar",
        "description": "Shows OpenClaw's sessions in Openbar's Dynamic Island.",
        "activation": { "onStartup": true },
        "configSchema": { "type": "object", "additionalProperties": false, "properties": {} },
    }))
}

pub fn package(app: &str) -> Vec<u8> {
    pretty(&json!({
        "name": id(app),
        "version": "1.0.0",
        "private": true,
        "type": "module",
        "openclaw": { "extensions": ["./index.js"] },
    }))
}

// MARK: Config

/// Whether the config holds the island's entry, and lets it load where the
/// person keeps a `plugins.allow` list.
pub fn config_holds(settings: &Value, app: &str) -> bool {
    let name = id(app);
    let plugins = settings.get("plugins");
    let own = plugins
        .and_then(|p| p.get("entries"))
        .and_then(|e| e.get(&name));
    let on = own.and_then(|o| o.get("enabled")) == Some(&Value::Bool(true));
    let hears =
        own.and_then(|o| o.pointer("/hooks/allowConversationAccess")) == Some(&Value::Bool(true));
    let allow: Vec<&str> = plugins
        .and_then(|p| p.get("allow"))
        .and_then(Value::as_array)
        .map(|a| a.iter().filter_map(Value::as_str).collect())
        .unwrap_or_default();
    on && hears && (allow.is_empty() || allow.contains(&name.as_str()))
}

/// The config with the island's entry, every other key as it was. A
/// `plugins.allow` list the person keeps gets the plugin's id too.
pub fn config_installing(settings: &Value, app: &str) -> Value {
    let name = id(app);
    let mut settings = settings.as_object().cloned().unwrap_or_default();
    let mut plugins = settings
        .get("plugins")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    let mut entries = plugins
        .get("entries")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    let mut own = entries
        .get(&name)
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    own.insert("enabled".into(), Value::Bool(true));
    let mut hooks = own
        .get("hooks")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    hooks.insert("allowConversationAccess".into(), Value::Bool(true));
    own.insert("hooks".into(), Value::Object(hooks));
    entries.insert(name.clone(), Value::Object(own));
    plugins.insert("entries".into(), Value::Object(entries));
    if let Some(allow) = plugins.get_mut("allow").and_then(Value::as_array_mut)
        && !allow.is_empty()
        && !allow.iter().any(|v| v.as_str() == Some(name.as_str()))
    {
        allow.push(Value::String(name));
    }
    settings.insert("plugins".into(), Value::Object(plugins));
    Value::Object(settings)
}

/// The config without the island's entry or its id in `plugins.allow`.
pub fn config_removing(settings: &Value, app: &str) -> Value {
    let name = id(app);
    let Some(mut plugins) = settings.get("plugins").and_then(Value::as_object).cloned() else {
        return settings.clone();
    };
    let mut settings: Map<String, Value> = settings.as_object().cloned().unwrap_or_default();
    if let Some(entries) = plugins.get_mut("entries").and_then(Value::as_object_mut) {
        entries.remove(&name);
    }
    if let Some(allow) = plugins.get_mut("allow").and_then(Value::as_array_mut) {
        allow.retain(|v| v.as_str() != Some(name.as_str()));
    }
    settings.insert("plugins".into(), Value::Object(plugins));
    Value::Object(settings)
}

// MARK: Installing

/// Installed when the plugin's files are the current ones and the config
/// holds its entry; outdated when anything of the island's is there.
pub fn state(folder: &Path, config: &Path, endpoint: &str, app: &str) -> State {
    let Ok(settings) = claude::read(config) else {
        return State::Unreadable;
    };
    let plugin = plugin(folder, app);
    let code = std::fs::read(plugin.join("index.js")).ok();
    let current = code.as_deref() == Some(source(endpoint, app).as_slice())
        && std::fs::read(plugin.join("openclaw.plugin.json")).ok() == Some(manifest(app))
        && std::fs::read(plugin.join("package.json")).ok() == Some(package(app));
    if current && config_holds(&settings, app) {
        return State::Installed;
    }
    let entry = settings.pointer(&format!(
        "/plugins/entries/{}",
        id(app).replace('~', "~0").replace('/', "~1")
    ));
    if code.is_some() || entry.is_some() {
        State::Outdated
    } else {
        State::Missing
    }
}

/// Writes the plugin's folder, then its entry beside the person's in the
/// config, a copy of which is kept first. A folder of that name that isn't
/// the island's is left alone.
pub fn install(folder: &Path, config: &Path, endpoint: &str, app: &str) -> Result<(), String> {
    // An unreadable config (one with comments, which JSON5 allows) is left to the person.
    claude::read(config).map_err(|e| e.to_string())?;
    let plugin = plugin(folder, app);
    let marker = claude::marker(app);
    if let Ok(existing) = std::fs::read(plugin.join("index.js"))
        && !String::from_utf8_lossy(&existing).contains(&marker)
    {
        return Err(format!("{} is not the island's", plugin.display()));
    }
    std::fs::create_dir_all(&plugin).map_err(|e| e.to_string())?;
    for (name, data) in [
        ("package.json", package(app)),
        ("openclaw.plugin.json", manifest(app)),
        ("index.js", source(endpoint, app)),
    ] {
        let path = plugin.join(name);
        if std::fs::read(&path).ok().as_deref() == Some(data.as_slice()) {
            continue;
        }
        let temporary = plugin.join(format!(".{name}.openbar-new"));
        std::fs::write(&temporary, &data).map_err(|e| e.to_string())?;
        std::fs::rename(&temporary, &path).map_err(|e| {
            let _ = std::fs::remove_file(&temporary);
            e.to_string()
        })?;
    }
    claude::update(config, |s| config_installing(s, app)).map_err(|e| e.to_string())
}

/// Takes the island's entry out of the config, a copy kept, and its plugin
/// folder away, so OpenClaw finds nothing of it left.
pub fn remove(folder: &Path, config: &Path, app: &str) -> Result<(), String> {
    if config.exists() {
        claude::update(config, |s| config_removing(s, app)).map_err(|e| e.to_string())?;
    }
    let plugin = plugin(folder, app);
    match std::fs::read(plugin.join("index.js")) {
        Ok(code) if String::from_utf8_lossy(&code).contains(&claude::marker(app)) => {
            std::fs::remove_dir_all(&plugin).map_err(|e| e.to_string())
        }
        _ => Ok(()),
    }
}

// MARK: Its terminal

/// Whether a command line is OpenClaw's terminal UI. On Linux the Node
/// process wrote its title, `openclaw`, over its arguments (the gateway's
/// is `openclaw-gateway`); on Windows the command line stays whole, naming
/// OpenClaw's script and `tui` (or its alias `terminal`).
pub fn is_terminal(command_line: &str) -> bool {
    let line = command_line.trim_matches(|c: char| c.is_whitespace() || c == '\0');
    if line == "openclaw" {
        return true;
    }
    let lower = line.to_ascii_lowercase();
    let mut words = lower.split_whitespace().map(|w| w.trim_matches('"'));
    let runs_openclaw = lower.contains("openclaw.mjs")
        || lower.contains("openclaw\\")
        || lower.contains("openclaw/");
    runs_openclaw && words.any(|w| w == "tui" || w == "terminal")
}

/// OpenClaw's terminal UIs running now. On Windows `openclaw` starts itself
/// again under the first process with the same arguments, so one terminal
/// UI is a chain of them: only the first of each counts.
pub fn terminals() -> Vec<u32> {
    let image = if cfg!(windows) { "node.exe" } else { "node" };
    let found: Vec<u32> = crate::hosts::process::pids_named(image)
        .into_iter()
        .filter(|&pid| {
            crate::hosts::process::metadata(pid).is_some_and(|m| is_terminal(&m.command_line))
        })
        .collect();
    let parent = |pid: u32| {
        crate::hosts::process::ancestors(pid).and_then(|chain| chain.get(1).map(|e| e.pid))
    };
    first_of_chains(&found, parent)
}

/// The processes in `found` whose parent is not one of them, in order.
pub fn first_of_chains(found: &[u32], parent: impl Fn(u32) -> Option<u32>) -> Vec<u32> {
    let mut first: Vec<u32> = found
        .iter()
        .copied()
        .filter(|&pid| parent(pid).is_none_or(|up| !found.contains(&up)))
        .collect();
    first.sort_unstable();
    first
}

/// The terminal UI that shows the gateway's sessions: the only one running.
/// With several, none: nothing tells which session each shows.
pub fn terminal(among: &[u32]) -> Option<u32> {
    (among.len() == 1).then(|| among[0])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn its_terminal_ui_is_told_from_its_command_line() {
        assert!(is_terminal("openclaw"));
        assert!(is_terminal("openclaw   \0\0"));
        assert!(!is_terminal("openclaw-gateway"));
        assert!(is_terminal(
            r#""C:\Program Files\nodejs\node.exe" C:\Users\a\AppData\Roaming\npm\node_modules\openclaw\openclaw.mjs tui --session x"#
        ));
        assert!(is_terminal(
            r#"node C:\Users\a\AppData\Roaming\npm\node_modules\openclaw\openclaw.mjs terminal"#
        ));
        assert!(!is_terminal(
            r#"node C:\Users\a\AppData\Roaming\npm\node_modules\openclaw\openclaw.mjs gateway run"#
        ));
        assert!(!is_terminal("node server.js tui"));
        assert_eq!(terminal(&[7]), Some(7));
        assert_eq!(terminal(&[7, 8]), None);
        assert_eq!(terminal(&[]), None);
        // Windows: the shim's node, then the one it started again, then its child.
        let parents = |pid: u32| match pid {
            8508 => Some(2660),
            8296 => Some(8508),
            2660 => Some(196),
            _ => None,
        };
        assert_eq!(first_of_chains(&[2660, 8508, 8296], parents), vec![2660]);
        assert_eq!(
            first_of_chains(&[2660, 8508, 9000], parents),
            vec![2660, 9000]
        );
    }

    #[test]
    fn the_config_gets_the_entry_beside_the_persons_and_loses_it_again() {
        let person = json!({
            "gateway": { "port": 18789 },
            "plugins": { "entries": { "codex": { "config": { "x": 1 } } } }
        });
        let installed = config_installing(&person, "app");
        assert!(config_holds(&installed, "app"));
        assert_eq!(
            installed["plugins"]["entries"]["codex"],
            person["plugins"]["entries"]["codex"]
        );
        assert_eq!(installed["gateway"], person["gateway"]);
        let removed = config_removing(&installed, "app");
        assert_eq!(removed, person);
        assert!(!config_holds(&removed, "app"));
    }

    #[test]
    fn a_kept_allow_list_takes_the_plugin_too() {
        let person = json!({ "plugins": { "allow": ["memory-core"] } });
        let installed = config_installing(&person, "app");
        assert!(config_holds(&installed, "app"));
        let allow = installed["plugins"]["allow"].as_array().unwrap();
        assert_eq!(allow.len(), 2);
        let removed = config_removing(&installed, "app");
        assert_eq!(removed["plugins"]["allow"], person["plugins"]["allow"]);
        assert_eq!(removed["plugins"]["entries"], json!({}));
        // An empty list allows everything, and stays empty.
        let open = json!({ "plugins": { "allow": [] } });
        assert_eq!(
            config_installing(&open, "app")["plugins"]["allow"],
            json!([])
        );
    }

    #[test]
    fn install_and_remove_leave_the_persons_config_as_it_was() {
        let dir = std::env::temp_dir().join(format!("ob-openclaw-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let state = dir.join(".openclaw");
        std::fs::create_dir_all(&state).unwrap();
        let config = state.join("openclaw.json");
        std::fs::write(
            &config,
            br#"{"gateway":{"port":1},"plugins":{"entries":{}}}"#,
        )
        .unwrap();
        assert_eq!(
            super::state(&state, &config, "/tmp/x.sock", "app"),
            State::Missing
        );
        install(&state, &config, "/tmp/x.sock", "app").unwrap();
        assert_eq!(
            super::state(&state, &config, "/tmp/x.sock", "app"),
            State::Installed
        );
        let code = String::from_utf8(std::fs::read(entry(&state, "app")).unwrap()).unwrap();
        assert!(code.contains(r#"const SOCKET = "/tmp/x.sock""#) && !code.contains("__OPENBAR"));
        assert!(code.contains(&format!("id: \"{}\"", id("app"))));
        assert_eq!(
            super::state(&state, &config, "/tmp/other.sock", "app"),
            State::Outdated
        );
        remove(&state, &config, "app").unwrap();
        assert!(!plugin(&state, "app").exists());
        assert_eq!(
            claude::read(&config).unwrap(),
            json!({"gateway":{"port":1},"plugins":{"entries":{}}})
        );
        assert_eq!(
            super::state(&state, &config, "/tmp/x.sock", "app"),
            State::Missing
        );
        // A config with comments is left to the person.
        std::fs::write(&config, b"// mine\n{}").unwrap();
        assert!(install(&state, &config, "/tmp/x.sock", "app").is_err());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
