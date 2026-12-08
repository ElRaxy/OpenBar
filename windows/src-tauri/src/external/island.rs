// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

//! The island's side of `openbar notify` and `openbar ask` (#410): the
//! notices and questions it holds, the connection each question waits on,
//! and what the Sessions list is sent of them ("external://items").

use std::sync::{LazyLock, Mutex, Once};
use std::time::Duration;

use serde::Serialize;
use tauri::{AppHandle, Emitter, Wry};

use super::protocol::{self, Hook, Level, RateLimit, Request};
use crate::hooks::transport::HookConnection;
use crate::sessions::quiet::{self, Mode, Quiet};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum Kind {
    Notice,
    Question,
}

/// One notice or question as the list shows it.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct View {
    pub id: String,
    pub kind: Kind,
    pub source: String,
    /// Left out with Show previews off.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
    /// Empty with Show previews off.
    pub text: String,
    /// Show previews is off: the row names only its source.
    pub private: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub project: Option<String>,
    /// The project's name, as a session in that folder shows it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub project_name: Option<String>,
    pub level: Level,
    pub options: Vec<String>,
    pub yes_no: bool,
    /// Epoch seconds it came at.
    pub at: f64,
    /// A question's end, in epoch seconds.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub deadline: Option<f64>,
    /// Muted with its folder.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub quiet: Option<Quiet>,
}

struct Held {
    id: String,
    request: Request,
    at: f64,
    /// The asker's connection, for a question.
    connection: Option<HookConnection>,
    /// The asker's process, to drop its question when it is gone.
    peer: Option<u32>,
}

impl Held {
    fn kind(&self) -> Kind {
        match self.request.hook {
            Hook::Notify => Kind::Notice,
            Hook::Ask => Kind::Question,
        }
    }
}

pub struct Store {
    items: Vec<Held>,
    limit: RateLimit,
    enabled: bool,
    previews: bool,
    next: u64,
    app: Option<AppHandle<Wry>>,
    /// The muted and hidden folders (Settings › Sessions).
    rules: Box<dyn Fn() -> Vec<quiet::Rule> + Send>,
}

/// A reply to write once the store is let go of: the asker may be slow to read.
type Outgoing = Vec<(HookConnection, Vec<u8>)>;

impl Default for Store {
    fn default() -> Store {
        Store::new()
    }
}

impl Store {
    pub fn new() -> Store {
        Store {
            items: Vec::new(),
            limit: RateLimit::default(),
            enabled: true,
            previews: false,
            next: 0,
            app: None,
            rules: Box::new(quiet::rules),
        }
    }

    fn mode(&self, project: Option<&str>) -> Option<Mode> {
        project.and_then(|p| quiet::folder_mode(&(self.rules)(), p, None))
    }

    /// One request. A reply that can go at once is returned with the
    /// connection; a question keeps its connection until answered.
    pub fn receive(
        &mut self,
        payload: &[u8],
        connection: HookConnection,
        now: f64,
    ) -> Option<(HookConnection, Vec<u8>)> {
        if !self.enabled {
            // Sessions are off: nobody is listening, as if there were no island.
            return None;
        }
        let request = match protocol::decode(payload) {
            Ok(request) => request,
            Err(refusal) => {
                let reply = protocol::refusal_reply(
                    protocol::hook_of(payload),
                    refusal.reason(),
                    Some(refusal.detail()),
                );
                return Some((connection, reply));
            }
        };
        let hook = request.hook;
        if !self.limit.admit(&request.source, now) {
            return Some((
                connection,
                protocol::refusal_reply(Some(hook), "rate-limited", None),
            ));
        }
        let hidden = self.mode(request.project.as_deref()) == Some(Mode::Hide);
        let peer = connection.peer_pid.or(request.pid);
        match hook {
            Hook::Notify => {
                if !hidden {
                    // A repeat of a notice still shown takes its place.
                    self.items.retain(|h| {
                        !(h.request.hook == Hook::Notify
                            && h.request.level == request.level
                            && h.request.source.to_lowercase() == request.source.to_lowercase()
                            && h.request.title == request.title
                            && h.request.text == request.text
                            && h.request.project == request.project)
                    });
                    self.push(request, now, None, peer);
                    let notices: Vec<String> = self
                        .items
                        .iter()
                        .filter(|h| h.kind() == Kind::Notice)
                        .map(|h| h.id.clone())
                        .collect();
                    if notices.len() > protocol::MAX_NOTICES {
                        let drop = &notices[..notices.len() - protocol::MAX_NOTICES];
                        self.items.retain(|h| !drop.contains(&h.id));
                    }
                }
                Some((connection, protocol::notify_reply(None)))
            }
            Hook::Ask => {
                if hidden {
                    return Some((
                        connection,
                        protocol::answer_reply(None, Some("hidden"), None),
                    ));
                }
                if self
                    .items
                    .iter()
                    .filter(|h| h.kind() == Kind::Question)
                    .count()
                    >= protocol::MAX_QUESTIONS
                {
                    return Some((connection, protocol::answer_reply(None, Some("busy"), None)));
                }
                self.push(request, now, Some(connection), peer);
                None
            }
        }
    }

    fn push(
        &mut self,
        request: Request,
        at: f64,
        connection: Option<HookConnection>,
        peer: Option<u32>,
    ) {
        self.next += 1;
        // With Show previews off, the words are never kept, only who sent them.
        let mut request = request;
        if !self.previews {
            request.title = None;
            request.text.clear();
        }
        self.items.push(Held {
            id: format!("ext-{}-{}", (at * 1000.0) as u64, self.next),
            request,
            at,
            connection,
            peer,
        });
    }

    /// The person picked `answer` for a question, or closed it (None); a
    /// notice clicked away. False when it is gone already or the choice is not one of its own.
    pub fn answer(&mut self, id: &str, answer: Option<&str>, out: &mut Outgoing) -> bool {
        let Some(at) = self.items.iter().position(|h| h.id == id) else {
            return false;
        };
        let held = &self.items[at];
        if let Some(choice) = answer
            && (held.kind() == Kind::Notice || !held.request.options.iter().any(|o| o == choice))
        {
            return false;
        }
        let mut held = self.items.remove(at);
        if let Some(connection) = held.connection.take() {
            let reply = match answer {
                Some(choice) => protocol::answer_reply(Some(choice), None, None),
                None => protocol::answer_reply(None, Some("dismissed"), None),
            };
            out.push((connection, reply));
        }
        true
    }

    /// Time passing: questions out of time answer "timeout", ones whose
    /// asker is gone are dropped, notices past their life clear. True when anything changed.
    pub fn tick(&mut self, now: f64, running: impl Fn(u32) -> bool, out: &mut Outgoing) -> bool {
        let before = self.items.len();
        let mut kept = Vec::with_capacity(before);
        for mut held in self.items.drain(..) {
            match held.kind() {
                Kind::Notice if now - held.at >= protocol::NOTICE_LIFETIME => {}
                Kind::Question if now >= held.at + held.request.timeout as f64 => {
                    if let Some(connection) = held.connection.take() {
                        out.push((
                            connection,
                            protocol::answer_reply(None, Some("timeout"), None),
                        ));
                    }
                }
                Kind::Question if held.peer.is_some_and(|p| !running(p)) => {}
                _ => kept.push(held),
            }
        }
        self.items = kept;
        self.items.len() != before
    }

    /// Folder rules changed: what now sits in a hidden folder goes, a question answering "hidden".
    pub fn rules_changed(&mut self, out: &mut Outgoing) -> bool {
        let before = self.items.len();
        let mut kept = Vec::with_capacity(before);
        let items = std::mem::take(&mut self.items);
        for mut held in items {
            if self.mode(held.request.project.as_deref()) == Some(Mode::Hide) {
                if let Some(connection) = held.connection.take() {
                    out.push((
                        connection,
                        protocol::answer_reply(None, Some("hidden"), None),
                    ));
                }
            } else {
                kept.push(held);
            }
        }
        self.items = kept;
        self.items.len() != before
    }

    /// Sessions turned on or off. Off lets every asker go with nothing, as an island that quit would.
    pub fn set_enabled(&mut self, on: bool) -> bool {
        if self.enabled == on {
            return false;
        }
        self.enabled = on;
        if !on {
            self.items.clear();
        }
        true
    }

    /// Show previews turned off forgets the words of the rows already shown,
    /// as the Mac does: turning it back on brings back nothing kept.
    pub fn set_previews(&mut self, on: bool) -> bool {
        let changed = self.previews != on;
        self.previews = on;
        if !on {
            for held in &mut self.items {
                held.request.title = None;
                held.request.text.clear();
            }
        }
        changed
    }

    pub fn views(&self) -> Vec<View> {
        let rules = (self.rules)();
        self.items
            .iter()
            .map(|h| {
                let r = &h.request;
                let mode = r
                    .project
                    .as_deref()
                    .and_then(|p| quiet::folder_mode(&rules, p, None));
                View {
                    id: h.id.clone(),
                    kind: h.kind(),
                    source: r.source.clone(),
                    title: if self.previews { r.title.clone() } else { None },
                    text: if self.previews {
                        r.text.clone()
                    } else {
                        String::new()
                    },
                    // A row that came, or stayed, while previews were off has no words.
                    private: !self.previews || r.text.is_empty(),
                    project: r.project.clone(),
                    project_name: r
                        .project
                        .as_deref()
                        .map(crate::sessions::models::project_name),
                    level: r.level,
                    options: r.options.clone(),
                    yes_no: r.yes_no,
                    at: h.at,
                    deadline: (h.kind() == Kind::Question).then_some(h.at + r.timeout as f64),
                    quiet: mode.map(|mode| Quiet {
                        mode,
                        by_folder: true,
                    }),
                }
            })
            .collect()
    }
}

static STORE: LazyLock<Mutex<Store>> = LazyLock::new(|| Mutex::new(Store::new()));
static TICKER: Once = Once::new();

fn now() -> f64 {
    crate::sessions::service::now()
}

/// Whether the asker's process is still there. A process the island may not
/// open (an elevated terminal, the island not) counts as there: only a pid
/// that names no process at all is gone.
#[cfg(windows)]
fn asker_alive(pid: u32) -> bool {
    use windows::Win32::Foundation::{CloseHandle, ERROR_INVALID_PARAMETER, WAIT_TIMEOUT};
    use windows::Win32::System::Threading::{
        OpenProcess, PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_SYNCHRONIZE, WaitForSingleObject,
    };
    unsafe {
        match OpenProcess(
            PROCESS_SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION,
            false,
            pid,
        ) {
            Ok(handle) => {
                let alive = WaitForSingleObject(handle, 0) == WAIT_TIMEOUT;
                let _ = CloseHandle(handle);
                alive
            }
            Err(e) => e.code() != ERROR_INVALID_PARAMETER.to_hresult(),
        }
    }
}

#[cfg(not(windows))]
fn asker_alive(pid: u32) -> bool {
    crate::hosts::process::is_running(pid)
}

fn publish(store: &Store) {
    if let Some(app) = &store.app {
        let _ = app.emit("external://items", store.views());
    }
}

fn send(out: Outgoing) {
    for (connection, reply) in out {
        let _ = connection.reply(&reply);
    }
}

/// A request from `openbar notify`/`ask`, a script or an MCP client, off the hooks' channel.
pub fn receive(app: &AppHandle<Wry>, connection: HookConnection) {
    // Only this computer's own processes: not a remote host's forwarded
    // hooks, nor a container's relay.
    if !connection.is_local() {
        return;
    }
    TICKER.call_once(|| {
        let _ = std::thread::Builder::new()
            .name("external-notices".into())
            .spawn(|| {
                loop {
                    std::thread::sleep(Duration::from_secs(1));
                    let mut out = Vec::new();
                    let mut store = STORE.lock().unwrap();
                    if !store.items.is_empty() && store.tick(now(), asker_alive, &mut out) {
                        publish(&store);
                    }
                    drop(store);
                    send(out);
                }
            });
    });
    let payload = connection.payload.clone();
    let mut store = STORE.lock().unwrap();
    store.app.get_or_insert_with(|| app.clone());
    let before: Vec<String> = store.items.iter().map(|h| h.id.clone()).collect();
    let reply = store.receive(&payload, connection, now());
    if store.items.iter().map(|h| &h.id).ne(before.iter()) {
        publish(&store);
    }
    drop(store);
    if let Some((connection, reply)) = reply {
        let _ = connection.reply(&reply);
    }
}

pub fn set_enabled(on: bool) {
    let mut store = STORE.lock().unwrap();
    if store.set_enabled(on) {
        publish(&store);
    }
}

pub fn set_previews(on: bool) {
    let mut store = STORE.lock().unwrap();
    if store.set_previews(on) {
        publish(&store);
    }
}

pub fn rules_changed() {
    let mut out = Vec::new();
    let mut store = STORE.lock().unwrap();
    // Mute marks follow the rules too, so the list is sent either way.
    store.rules_changed(&mut out);
    publish(&store);
    drop(store);
    send(out);
}

/// What the list shows now, for an island that just loaded.
#[tauri::command]
pub fn external_items() -> Vec<View> {
    STORE.lock().unwrap().views()
}

/// The person answered a question (`answer` one of its choices), closed it
/// (none), or clicked a notice away.
#[tauri::command]
pub fn external_answer(id: String, answer: Option<String>) -> bool {
    let mut out = Vec::new();
    let mut store = STORE.lock().unwrap();
    let done = store.answer(&id, answer.as_deref(), &mut out);
    if done {
        publish(&store);
    }
    drop(store);
    send(out);
    done
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{Value, json};
    use std::sync::mpsc;

    /// A connection whose reply comes back on the channel.
    fn connection(pid: u32) -> (HookConnection, mpsc::Receiver<Vec<u8>>) {
        let (tx, rx) = mpsc::channel();
        let c = HookConnection::relayed(
            Vec::new(),
            Some(pid),
            Box::new(move |answer| {
                let _ = tx.send(answer);
            }),
        );
        (c, rx)
    }

    fn payload(hook: &str, event: Value) -> Vec<u8> {
        serde_json::to_vec(&json!({"openbar": "external", "v": 1, "hook": hook, "event": event}))
            .unwrap()
    }

    fn reply_of(store: &mut Store, hook: &str, event: Value, now: f64) -> Option<Value> {
        let (c, rx) = connection(7);
        let out = store.receive(&payload(hook, event), c, now);
        out.map(|(c, r)| {
            c.reply(&r).unwrap();
            serde_json::from_slice(&rx.recv().unwrap()).unwrap()
        })
    }

    #[test]
    fn a_notice_shows_and_answers_ok() {
        let mut store = Store::new();
        let reply = reply_of(
            &mut store,
            "notify",
            json!({"source": "CI", "text": "Deploy done", "title": "Deploy"}),
            100.0,
        );
        assert_eq!(reply, Some(json!({"ok": true})));
        let views = store.views();
        assert_eq!(views.len(), 1);
        assert_eq!(views[0].kind, Kind::Notice);
        assert!(
            views[0].private && views[0].text.is_empty() && views[0].title.is_none(),
            "previews start off"
        );
        store.set_previews(true);
        let views = store.views();
        assert!(
            views[0].private && views[0].text.is_empty(),
            "words not kept while previews were off stay gone"
        );
        store.answer(&views[0].id.clone(), None, &mut Vec::new());
        reply_of(
            &mut store,
            "notify",
            json!({"source": "CI", "text": "Deploy done", "title": "Deploy"}),
            100.5,
        );
        let views = store.views();
        assert_eq!(views[0].text, "Deploy done");
        assert_eq!(views[0].title.as_deref(), Some("Deploy"));
        // The same notice again takes the old one's place.
        reply_of(
            &mut store,
            "notify",
            json!({"source": "CI", "text": "Deploy done", "title": "Deploy"}),
            101.0,
        );
        assert_eq!(store.views().len(), 1);
        assert_eq!(store.views()[0].at, 101.0);
        // Previews off forgets them.
        store.set_previews(false);
        store.set_previews(true);
        assert!(store.views()[0].text.is_empty() && store.views()[0].private);
        // Clicked away.
        let id = store.views()[0].id.clone();
        let mut out = Vec::new();
        assert!(store.answer(&id, None, &mut out));
        assert!(out.is_empty() && store.views().is_empty());
    }

    #[test]
    fn a_question_waits_for_its_answer() {
        let mut store = Store::new();
        let (c, rx) = connection(7);
        let held = store.receive(
            &payload(
                "ask",
                json!({"source": "s", "text": "Ship?", "options": ["now", "later"]}),
            ),
            c,
            0.0,
        );
        assert!(held.is_none(), "an ask is held");
        let view = store.views().remove(0);
        assert_eq!(view.deadline, Some(300.0));
        let mut out = Vec::new();
        assert!(
            !store.answer(&view.id, Some("never"), &mut out),
            "only its own choices answer it"
        );
        assert!(store.answer(&view.id, Some("later"), &mut out));
        for (c, r) in out {
            c.reply(&r).unwrap();
        }
        assert_eq!(
            serde_json::from_slice::<Value>(&rx.recv().unwrap()).unwrap(),
            json!({"answer": "later"})
        );
        assert!(store.views().is_empty());
    }

    #[test]
    fn dismiss_timeout_and_a_gone_asker() {
        let mut store = Store::new();
        let (a, ra) = connection(1);
        let (b, rb) = connection(2);
        let (c, rc) = connection(3);
        store.receive(&payload("ask", json!({"source": "s", "text": "a"})), a, 0.0);
        store.receive(
            &payload("ask", json!({"source": "s", "text": "b", "timeout": 5})),
            b,
            0.0,
        );
        store.receive(&payload("ask", json!({"source": "s", "text": "c"})), c, 0.0);
        let first = store.views()[0].id.clone();
        let mut out = Vec::new();
        assert!(store.answer(&first, None, &mut out));
        // At 5 s the second times out; the third's asker (pid 3) is gone.
        assert!(store.tick(5.0, |pid| pid != 3, &mut out));
        assert!(store.views().is_empty());
        for (c, r) in out {
            c.reply(&r).unwrap();
        }
        let read = |rx: &mpsc::Receiver<Vec<u8>>| {
            serde_json::from_slice::<Value>(&rx.recv().unwrap()).unwrap()
        };
        assert_eq!(read(&ra), json!({"answer": null, "reason": "dismissed"}));
        assert_eq!(read(&rb), json!({"answer": null, "reason": "timeout"}));
        // Dropped without a word: an empty answer.
        assert_eq!(rc.recv().unwrap(), Vec::<u8>::new());
    }

    #[test]
    fn notices_clear_after_ten_minutes_and_keep_the_newest_twenty() {
        let mut store = Store::new();
        for i in 0..25 {
            reply_of(
                &mut store,
                "notify",
                json!({"source": format!("s{i}"), "text": "t"}),
                i as f64,
            );
        }
        let views = store.views();
        assert_eq!(views.len(), protocol::MAX_NOTICES);
        assert_eq!(views[0].source, "s5");
        let mut out = Vec::new();
        assert!(!store.tick(599.0, |_| true, &mut out));
        assert!(store.tick(605.0, |_| true, &mut out));
        assert_eq!(store.views()[0].source, "s6");
    }

    #[test]
    fn refusals_limits_and_sessions_off() {
        let mut store = Store::new();
        assert_eq!(
            reply_of(&mut store, "ask", json!({"source": "s"}), 0.0),
            Some(json!({"answer": null, "reason": "invalid", "detail": "text is required"}))
        );
        for i in 0..protocol::MAX_QUESTIONS {
            let (c, _rx) = connection(10);
            assert!(
                store
                    .receive(
                        &payload("ask", json!({"source": format!("q{i}"), "text": "t"})),
                        c,
                        0.0
                    )
                    .is_none()
            );
        }
        assert_eq!(
            reply_of(
                &mut store,
                "ask",
                json!({"source": "late", "text": "t"}),
                0.0
            ),
            Some(json!({"answer": null, "reason": "busy"}))
        );
        for _ in 0..protocol::RATE_LIMIT {
            reply_of(
                &mut store,
                "notify",
                json!({"source": "loop", "text": "t"}),
                1.0,
            );
        }
        assert_eq!(
            reply_of(
                &mut store,
                "notify",
                json!({"source": "LOOP", "text": "t"}),
                2.0
            ),
            Some(json!({"ok": false, "reason": "rate-limited"}))
        );
        assert!(store.set_enabled(false));
        assert!(store.views().is_empty());
        let (c, _rx) = connection(10);
        assert!(
            store
                .receive(
                    &payload("notify", json!({"source": "s", "text": "t"})),
                    c,
                    3.0
                )
                .is_none(),
            "no reply: no island"
        );
    }

    #[test]
    fn hidden_and_muted_folders() {
        let dir = std::env::temp_dir().join(format!("ob410-{}", std::process::id()));
        let hidden = dir.join("hidden");
        let muted = dir.join("muted");
        std::fs::create_dir_all(&hidden).unwrap();
        std::fs::create_dir_all(&muted).unwrap();
        let path = |p: &std::path::Path| p.to_string_lossy().into_owned();
        let rules = std::sync::Arc::new(Mutex::new(Vec::new()));
        let shared = rules.clone();
        let mut store = Store::new();
        store.rules = Box::new(move || shared.lock().unwrap().clone());
        *rules.lock().unwrap() = vec![
            quiet::Rule {
                path: quiet::normalize(&path(&hidden), false),
                remote: None,
                mode: Mode::Hide,
            },
            quiet::Rule {
                path: quiet::normalize(&path(&muted), false),
                remote: None,
                mode: Mode::Mute,
            },
        ];
        assert_eq!(
            reply_of(
                &mut store,
                "ask",
                json!({"source": "s", "text": "t", "project": path(&hidden.join("sub"))}),
                0.0
            ),
            Some(json!({"answer": null, "reason": "hidden"}))
        );
        assert_eq!(
            reply_of(
                &mut store,
                "notify",
                json!({"source": "s", "text": "t", "project": path(&hidden)}),
                0.0
            ),
            Some(json!({"ok": true}))
        );
        assert!(
            store.views().is_empty(),
            "a hidden folder's notice is dropped"
        );
        reply_of(
            &mut store,
            "notify",
            json!({"source": "s", "text": "t", "project": path(&muted)}),
            0.0,
        );
        assert_eq!(store.views()[0].quiet.map(|q| q.mode), Some(Mode::Mute));
        assert_eq!(store.views()[0].project_name.as_deref(), Some("muted"));
        // Hiding the muted folder lets its question go back.
        let (c, rx) = connection(11);
        store.receive(
            &payload(
                "ask",
                json!({"source": "s", "text": "t", "project": path(&muted)}),
            ),
            c,
            0.0,
        );
        *rules.lock().unwrap() = vec![quiet::Rule {
            path: quiet::normalize(&path(&muted), false),
            remote: None,
            mode: Mode::Hide,
        }];
        let mut out = Vec::new();
        assert!(store.rules_changed(&mut out));
        for (c, r) in out {
            c.reply(&r).unwrap();
        }
        assert_eq!(
            serde_json::from_slice::<Value>(&rx.recv().unwrap()).unwrap(),
            json!({"answer": null, "reason": "hidden"})
        );
        assert!(store.views().is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
