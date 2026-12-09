// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! Phone approvals through a Telegram bot (#214), as the Mac's
//! `TelegramBridge.swift` does them. While the person is away from the PC,
//! each request a session waits on goes to their phone with the island's
//! buttons; a tap or a typed reply comes back into the session the way the
//! island's does. Only the Telegram account linked in Settings, in its
//! private chat with the bot, is listened to.
//!
//! Three threads: one reads Telegram's updates, one sends (one call at a
//! time, a moment apart), one looks at the sessions when they change and
//! every few seconds. The network and the system are behind `Api` and
//! `Host`, so the logic is tested without either.

use std::collections::{BTreeMap, HashMap, HashSet, VecDeque};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::Duration;

use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use super::messages::{self, Action, Button, Footer, Message, Outcome, Picked, Settings};
use crate::sessions::background::RecentFolder;
use crate::sessions::hook_message::Decision;
use crate::sessions::models::{Permission, Provider, Session};

/// Why a Bot API call failed.
#[derive(Clone, Debug, PartialEq)]
pub enum Failure {
    /// The token was revoked or never was one.
    Unauthorized,
    /// Something else reads this bot's updates: a webhook, or Openbar on
    /// another computer with the same bot.
    Conflict,
    /// Too many calls; Telegram says how many seconds to wait.
    TooMany(u64),
    Refused(String),
    Network,
}

pub trait Transport: Send + Sync {
    fn call(&self, method: &str, body: &Value, timeout: Duration) -> Result<Value, Failure>;
}

/// Makes a transport for a bot's token.
pub trait Api: Send + Sync {
    fn connect(&self, token: &str) -> Arc<dyn Transport>;
}

/// What the bridge needs from the app and the system.
pub trait Host: Send + Sync {
    /// Answers a request as the island would, from the phone.
    fn decide(
        &self,
        session: &str,
        request: &str,
        decision: Decision,
        revision: Option<&str>,
    ) -> bool;
    /// Types a reply into a session: None when it went, else why not.
    fn reply(&self, session: &str, text: &str) -> Option<&'static str>;
    /// Codex's Always: every request of the turn under way is allowed.
    fn auto_allow(&self, session: &str);
    fn locked(&self) -> bool;
    fn idle(&self) -> f64;
    /// Minutes since midnight, local time.
    fn minute(&self) -> u32;
    /// The same of another moment, for the times a card shows.
    fn minute_at(&self, at: f64) -> u32;
    /// Today, 0 for Sunday, as quiet hours count days.
    fn weekday(&self) -> u32;
    /// Do Not Disturb, or none where the system doesn't tell.
    fn focus_on(&self) -> Option<bool>;
    fn now(&self) -> f64;
    fn computer(&self) -> String;
    /// Settings shows what changed.
    fn changed(&self, status: &Status);
    fn save(&self, stored: &Stored);
    fn save_token(&self, token: Option<&str>) -> bool;
    fn qr(&self, text: &str) -> Option<String>;
    /// Writes the switch to the prefs, as Settings shows it. Called with the
    /// bridge's state let go: the prefs come back through `set_settings`.
    fn set_enabled(&self, on: bool);
    /// Stops a session's turn as the island's Stop does: None when it went,
    /// else why not ("waiting", "idle", "unreachable").
    fn stop(&self, session: &str) -> Option<&'static str>;
    /// The folders New session offers, most recently used first.
    fn recent_folders(&self) -> Vec<RecentFolder>;
    /// The agents New session can start on this computer, in its order.
    fn startable(&self) -> Vec<Provider>;
    /// Starts a session in a folder with a prompt, as New session would:
    /// None when it started, else the problem's code or the agent's words.
    fn start(&self, folder: &RecentFolder, agent: Provider, prompt: &str) -> Option<String>;
}

/// The linked chat: only its person, in a private chat with the bot.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Link {
    pub chat: i64,
    pub user: i64,
    /// How the person goes by in Telegram, to show in Settings.
    pub name: String,
}

/// What stays on this computer between runs, beside the token in the secret store.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Stored {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bot: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub link: Option<Link>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LinkingStatus {
    pub code: String,
    pub link: String,
    pub expires: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub qr: Option<String>,
}

/// What Settings shows.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Status {
    pub supported: bool,
    pub bot: Option<String>,
    pub linked: Option<String>,
    pub linking: Option<LinkingStatus>,
    /// invalidToken, credentialFailed, tokenUnreadable, offline, conflict,
    /// revoked, blocked, codeExpired or tooManyTries.
    pub problem: Option<String>,
    pub checking: bool,
}

struct Linking {
    code: String,
    expires: f64,
    tries: u32,
}

/// A request's message on the phone.
struct Sent {
    serial: u64,
    session: String,
    request: String,
    revision: Option<String>,
    message: Option<i64>,
    text: String,
    picked: Picked,
    typed: BTreeMap<usize, String>,
    numbers: Vec<u64>,
    answering: bool,
    settled: bool,
}

/// A session's card while the person is away: one message a turn, edited
/// as the session goes on.
struct Card {
    serial: u64,
    turn: String,
    message: Option<i64>,
    /// What it says but for its footer's time; an edit goes only when this changes.
    content: String,
    edited_at: f64,
    /// An edit waiting for the card's message, or for its turn.
    owed: Option<Message>,
    numbers: Vec<u64>,
    paused: bool,
    /// No more edits: the turn ended, or the session went quiet or away.
    done: bool,
    /// The card gave way to the message about its turn's end.
    retired: bool,
}

/// At most one edit of a card this often, in seconds.
const CARD_INTERVAL: f64 = 4.0;

/// A session being started from the phone: its folder, then its agent,
/// then its prompt.
struct Starting {
    folder: RecentFolder,
    agent: Option<Provider>,
    /// The message asking for the prompt; a reply to it is the prompt.
    prompt: Option<i64>,
    since: f64,
}

enum Job {
    Send {
        body: Value,
        serial: Option<u64>,
        key: Option<String>,
        session: Option<String>,
    },
    Call {
        method: &'static str,
        body: Value,
    },
    /// A session's card; its message is kept for the edits that follow.
    Card {
        body: Value,
        session: String,
        serial: u64,
    },
    /// New session's question for the prompt.
    Prompt {
        body: Value,
        agent: Provider,
    },
}

/// What a handled update leaves to do once the state is let go.
enum Effect {
    Decide {
        key: String,
        session: String,
        request: String,
        decision: Decision,
        revision: Option<String>,
        outcome: Outcome,
    },
    AutoAllow(String),
    /// Linking turns the switch on.
    Enable,
    Reply {
        session: String,
        text: String,
        name: String,
        chat: i64,
    },
    /// A card's or the list's Stop.
    Stop {
        session: String,
        name: String,
        chat: i64,
    },
    /// /new: the folders to offer.
    Folders {
        chat: i64,
    },
    /// New session: the agents to offer once a folder is picked.
    Agents {
        folder: usize,
        chat: i64,
    },
    /// New session, with its prompt.
    Start {
        folder: RecentFolder,
        agent: Provider,
        prompt: String,
        chat: i64,
    },
}

struct State {
    settings: Settings,
    token: Option<String>,
    transport: Option<Arc<dyn Transport>>,
    bot: Option<String>,
    link: Option<Link>,
    linking: Option<Linking>,
    problem: Option<String>,
    checking: bool,
    revoked: bool,
    run: String,
    started: f64,
    offset: i64,
    listening: bool,
    listen_epoch: u64,
    sent: HashMap<String, Sent>,
    actions: HashMap<u64, (String, Action)>,
    next: u64,
    serial: u64,
    owed: HashMap<u64, String>,
    message_sessions: HashMap<i64, String>,
    order: VecDeque<i64>,
    ends: HashSet<String>,
    ends_ready: bool,
    sessions: Arc<Vec<Session>>,
    resync_at: Option<f64>,
    running: bool,
    /// Each session's card, by session.
    cards: HashMap<String, Card>,
    /// Where messages go after Write was tapped, until another session is picked.
    write_target: Option<String>,
    /// Messages typed while it wasn't clear where they go, by number.
    waiting_texts: BTreeMap<u64, String>,
    next_text: u64,
    starting: Option<Starting>,
    /// The folders /new last offered, in its buttons' order.
    start_folders: Vec<RecentFolder>,
    commands_set: bool,
    /// A token was given or taken away since the start, so a late read of
    /// the secret store no longer counts.
    token_settled: bool,
    /// The secret store answered, with a token or without one.
    token_read: bool,
    /// "Link a phone" came before the store answered: it links once the token is there.
    link_when_ready: bool,
    /// The sessions came since copying began, so they say how things stand:
    /// a look before them would take ends long past for news.
    snapshot: bool,
}

impl State {
    fn active(&self) -> bool {
        self.settings.enabled && self.token.is_some() && self.link.is_some() && !self.revoked
    }
    fn listens(&self) -> bool {
        self.running
            && self.token.is_some()
            && !self.revoked
            && (self.active() || self.linking.is_some())
    }
}

pub struct Bridge {
    host: Arc<dyn Host>,
    api: Arc<dyn Api>,
    state: Mutex<State>,
    poll_wake: Condvar,
    outbox: Mutex<VecDeque<Job>>,
    outbox_wake: Condvar,
    look: Mutex<bool>,
    look_wake: Condvar,
    copies: AtomicBool,
}

pub(super) fn key(session: &str, request: &str) -> String {
    format!("{session}\u{1}{request}")
}

pub(super) fn revision(ask: &Permission) -> Option<String> {
    ask.content.as_ref().map(|c| c.metadata(ask).revision)
}

fn int(value: &Value) -> Option<i64> {
    value.as_i64()
}

fn person(user: &Value) -> String {
    if let Some(name) = user["username"].as_str().filter(|n| !n.is_empty()) {
        return format!("@{name}");
    }
    let name = [user["first_name"].as_str(), user["last_name"].as_str()]
        .into_iter()
        .flatten()
        .collect::<Vec<_>>()
        .join(" ");
    if name.is_empty() {
        "Telegram".into()
    } else {
        name
    }
}

fn message_body(chat: i64, text: &str, buttons: Value) -> Value {
    json!({"chat_id": chat, "text": text, "parse_mode": "HTML",
           "link_preview_options": {"is_disabled": true},
           "reply_markup": {"inline_keyboard": buttons}})
}

pub(super) fn display_name(session: &Session) -> String {
    let name = session.name.trim();
    if name.is_empty() {
        session.project.clone()
    } else {
        name.to_owned()
    }
}

/// A button's key that names a session, not a request.
fn session_key(session: &str) -> String {
    format!("session\u{2}{session}")
}

fn session_of(key: &str) -> Option<&str> {
    key.strip_prefix("session\u{2}")
}

/// A turn's mark: when it started, or the session's own while none says.
fn turn_of(session: &Session) -> String {
    session
        .turn_started
        .map_or_else(|| "session".to_owned(), |t| t.to_string())
}

/// What the list shows: not the sample, nor a session the person hid.
fn listed(session: &Session) -> bool {
    session.id != crate::sessions::sample::ID
        && !session
            .quiet
            .is_some_and(|q| q.mode == crate::sessions::quiet::Mode::Hide)
}

/// The sessions a typed message could reach, as the list shows them.
fn reachable(sessions: &[Session]) -> Vec<&Session> {
    sessions
        .iter()
        .filter(|s| listed(s) && s.accepts_replies)
        .collect()
}

/// Sends the next look no later than `at`.
fn resync_by(state: &mut State, at: f64) {
    state.resync_at = Some(state.resync_at.map_or(at, |r| r.min(at)));
}

/// Keeps which session a sent message is about, for replies to it.
fn remember(state: &mut State, message: i64, session: String) {
    state.message_sessions.insert(message, session);
    state.order.push_back(message);
    if state.order.len() > 500
        && let Some(old) = state.order.pop_front()
    {
        state.message_sessions.remove(&old);
    }
}

fn forget(state: &mut State, numbers: Vec<u64>) {
    for n in numbers {
        state.actions.remove(&n);
    }
}

/// A message the next one the person types answers.
fn asking(chat: i64, text: &str, placeholder: &str) -> Value {
    let mut body = message_body(chat, text, json!([]));
    body["reply_markup"] = json!({"force_reply": true, "input_field_placeholder": placeholder});
    body
}

impl Bridge {
    pub fn new(
        host: Arc<dyn Host>,
        api: Arc<dyn Api>,
        stored: Stored,
        token: Option<String>,
        settings: Settings,
    ) -> Arc<Self> {
        let started = host.now();
        let transport = token.as_deref().map(|t| api.connect(t));
        Arc::new(Bridge {
            host,
            api,
            state: Mutex::new(State {
                settings,
                token,
                transport,
                bot: stored.bot,
                link: stored.link,
                linking: None,
                problem: None,
                checking: false,
                revoked: false,
                run: messages::new_run(),
                started,
                offset: 0,
                listening: false,
                listen_epoch: 0,
                sent: HashMap::new(),
                actions: HashMap::new(),
                next: 0,
                serial: 0,
                owed: HashMap::new(),
                message_sessions: HashMap::new(),
                order: VecDeque::new(),
                ends: HashSet::new(),
                ends_ready: false,
                sessions: Arc::new(Vec::new()),
                resync_at: None,
                running: false,
                cards: HashMap::new(),
                write_target: None,
                waiting_texts: BTreeMap::new(),
                next_text: 0,
                starting: None,
                start_folders: Vec::new(),
                commands_set: false,
                token_settled: false,
                token_read: false,
                link_when_ready: false,
                snapshot: false,
            }),
            poll_wake: Condvar::new(),
            outbox: Mutex::new(VecDeque::new()),
            outbox_wake: Condvar::new(),
            look: Mutex::new(false),
            look_wake: Condvar::new(),
            copies: AtomicBool::new(false),
        })
    }

    /// Starts the three threads; they run for the app's life.
    pub fn start(self: &Arc<Self>) {
        self.begin();
        let me = self.clone();
        thread::Builder::new()
            .name("phone-updates".into())
            .spawn(move || me.read_updates())
            .ok();
        let me = self.clone();
        thread::Builder::new()
            .name("phone-send".into())
            .spawn(move || me.send_jobs())
            .ok();
        let me = self.clone();
        thread::Builder::new()
            .name("phone-look".into())
            .spawn(move || me.look_loop())
            .ok();
    }

    /// Runs from now: with a phone linked already, Telegram lists the
    /// commands again, as it does right after linking.
    fn begin(&self) {
        let mut state = self.state.lock().unwrap();
        state.running = true;
        if state.link.is_some() {
            self.set_commands(&mut state);
        }
        self.refresh(&mut state);
    }

    /// The bot's token, read from the secret store once the bridge runs:
    /// reading may wait on the person (a locked keyring), and the app must
    /// not wait with it.
    pub fn token_loaded(&self, token: Option<String>) {
        let mut state = self.state.lock().unwrap();
        state.token_read = true;
        let Some(token) = token else {
            // A bot or a phone kept from before, and no token to go with it:
            // say so, instead of looking linked while nothing goes out.
            let waited = std::mem::take(&mut state.link_when_ready);
            if state.token.is_none()
                && !state.token_settled
                && (state.link.is_some() || state.bot.is_some() || waited)
            {
                state.problem = Some("tokenUnreadable".into());
                self.refresh(&mut state);
            }
            return;
        };
        if state.token.is_some() || state.token_settled {
            return;
        }
        state.transport = Some(self.api.connect(&token));
        state.token = Some(token);
        if state.link.is_some() {
            self.set_commands(&mut state);
        }
        if std::mem::take(&mut state.link_when_ready) && state.link.is_none() {
            self.begin_linking(&mut state);
        }
        self.refresh(&mut state);
        drop(state);
        self.wake_look();
    }

    // MARK: From the app

    /// The sessions as the island now shows them.
    pub fn publish(&self, sessions: &[Session]) {
        if !self.copies.load(Ordering::Relaxed) {
            return;
        }
        {
            let mut state = self.state.lock().unwrap();
            state.sessions = Arc::new(sessions.to_vec());
            state.snapshot = true;
        }
        self.wake_look();
    }

    pub fn set_settings(&self, settings: Settings) {
        let mut state = self.state.lock().unwrap();
        if state.settings == settings {
            return;
        }
        let was = state.active();
        state.settings = settings;
        if was && !state.active() {
            state.ends_ready = false;
        }
        self.refresh(&mut state);
        drop(state);
        self.wake_look();
    }

    pub fn status(&self) -> Status {
        let state = self.state.lock().unwrap();
        self.status_of(&state)
    }

    fn status_of(&self, state: &State) -> Status {
        Status {
            supported: true,
            bot: state.bot.clone(),
            linked: state.link.as_ref().map(|l| l.name.clone()),
            linking: state.linking.as_ref().and_then(|l| {
                let bot = state.bot.as_deref()?;
                let link = messages::link(bot, &l.code);
                Some(LinkingStatus {
                    code: l.code.clone(),
                    qr: self.host.qr(&link),
                    link,
                    expires: l.expires,
                })
            }),
            problem: state.problem.clone(),
            checking: state.checking,
        }
    }

    /// Whether to listen, copy snapshots, and tell Settings.
    fn refresh(&self, state: &mut State) {
        let listens = state.listens();
        if listens && !state.listening {
            // Nothing that came while no one listened is acted on later.
            state.listen_epoch += 1;
        }
        state.listening = listens;
        let copies = state.running && state.active();
        if self.copies.swap(copies, Ordering::Relaxed) != copies {
            state.snapshot = false;
        }
        self.poll_wake.notify_all();
        self.host.changed(&self.status_of(state));
    }

    /// Checks a token BotFather gave and keeps it in the secret store.
    pub fn use_token(&self, raw: &str) -> Status {
        let token = raw.trim().to_owned();
        if !valid_token(&token) {
            let mut state = self.state.lock().unwrap();
            state.problem = Some("invalidToken".into());
            self.refresh(&mut state);
            return self.status_of(&state);
        }
        {
            let mut state = self.state.lock().unwrap();
            state.checking = true;
            self.refresh(&mut state);
        }
        let transport = self.api.connect(&token);
        let me = transport.call("getMe", &json!({}), Duration::from_secs(20));
        // Kept before the state is taken again: the keyring may ask the
        // person first, and the sessions must not wait on it.
        let saved = me
            .as_ref()
            .is_ok_and(|me| me["username"].as_str().is_some_and(|n| !n.is_empty()))
            && self.host.save_token(Some(&token));
        let mut state = self.state.lock().unwrap();
        state.checking = false;
        match me {
            Ok(me) => match me["username"].as_str().filter(|n| !n.is_empty()) {
                Some(name) if saved => {
                    state.token_settled = true;
                    state.token = Some(token);
                    state.transport = Some(transport);
                    state.bot = Some(name.to_owned());
                    state.link = None;
                    state.revoked = false;
                    state.problem = None;
                    self.host.save(&Stored {
                        bot: state.bot.clone(),
                        link: None,
                    });
                    state.linking = Some(Linking {
                        code: messages::make_code(),
                        expires: self.host.now() + messages::CODE_VALID_FOR,
                        tries: 0,
                    });
                }
                Some(_) => state.problem = Some("credentialFailed".into()),
                None => state.problem = Some("invalidToken".into()),
            },
            Err(Failure::Network) => state.problem = Some("offline".into()),
            Err(_) => state.problem = Some("invalidToken".into()),
        }
        self.refresh(&mut state);
        self.status_of(&state)
    }

    pub fn start_linking(&self) -> Status {
        let mut state = self.state.lock().unwrap();
        if state.link.is_none() {
            if state.token.is_some() {
                self.begin_linking(&mut state);
            } else if state.token_read {
                // The store answered without a token: linking can't start.
                state.problem = Some("tokenUnreadable".into());
            } else {
                // Still reading it (the keyring may be asking first).
                state.link_when_ready = true;
            }
        }
        self.refresh(&mut state);
        self.status_of(&state)
    }

    fn begin_linking(&self, state: &mut State) {
        state.linking = Some(Linking {
            code: messages::make_code(),
            expires: self.host.now() + messages::CODE_VALID_FOR,
            tries: 0,
        });
        state.problem = None;
    }

    pub fn cancel_linking(&self) -> Status {
        let mut state = self.state.lock().unwrap();
        state.linking = None;
        self.refresh(&mut state);
        self.status_of(&state)
    }

    /// Unlinks the phone and forgets the bot: nothing more is sent or read.
    pub fn unlink(&self) -> Status {
        self.outbox.lock().unwrap().clear();
        let mut state = self.state.lock().unwrap();
        state.token = None;
        state.transport = None;
        state.link = None;
        state.bot = None;
        state.linking = None;
        state.problem = None;
        state.revoked = false;
        state.sent.clear();
        state.actions.clear();
        state.owed.clear();
        state.message_sessions.clear();
        state.order.clear();
        state.ends_ready = false;
        state.cards.clear();
        state.write_target = None;
        state.waiting_texts.clear();
        state.starting = None;
        state.start_folders.clear();
        state.commands_set = false;
        state.token_settled = true;
        state.settings.enabled = false;
        self.refresh(&mut state);
        let status = self.status_of(&state);
        drop(state);
        // Nothing is sent or read from here on; the store may take a while.
        self.host.save_token(None);
        self.host.save(&Stored::default());
        self.host.set_enabled(false);
        status
    }

    /// The test message, with buttons that answer nothing.
    pub fn send_test(&self) {
        let mut state = self.state.lock().unwrap();
        let Some(chat) = state.link.as_ref().map(|l| l.chat) else {
            return;
        };
        let (keyboard, _) = self.numbered(&mut state, &messages::test_buttons(), "test");
        self.enqueue(Job::Call {
            method: "sendMessage",
            body: message_body(chat, messages::TEST, json!(keyboard)),
        });
    }

    // MARK: Reading updates

    fn read_updates(self: Arc<Self>) {
        let mut drained = 0u64;
        let mut backoff = 2u64;
        loop {
            let (transport, epoch, offset) = {
                let mut state = self.state.lock().unwrap();
                while !state.listens() {
                    state = self.poll_wake.wait(state).unwrap();
                }
                let Some(transport) = state.transport.clone() else {
                    continue;
                };
                (transport, state.listen_epoch, state.offset)
            };
            if epoch != drained {
                match transport.call(
                    "getUpdates",
                    &json!({"offset": -1, "timeout": 0}),
                    Duration::from_secs(20),
                ) {
                    Ok(last) => {
                        if let Some(id) = last
                            .as_array()
                            .and_then(|l| l.last())
                            .and_then(|u| int(&u["update_id"]))
                        {
                            let mut state = self.state.lock().unwrap();
                            state.offset = state.offset.max(id + 1);
                        }
                        drained = epoch;
                    }
                    Err(failure) => self.failed(failure, &mut backoff),
                }
                continue;
            }
            match transport.call(
                "getUpdates",
                &json!({"offset": offset, "timeout": 50, "allowed_updates": ["message", "callback_query"]}),
                Duration::from_secs(65),
            ) {
                Ok(updates) => {
                    backoff = 2;
                    {
                        let mut state = self.state.lock().unwrap();
                        if matches!(state.problem.as_deref(), Some("offline" | "conflict")) {
                            state.problem = None;
                            self.refresh(&mut state);
                        }
                    }
                    for update in updates.as_array().into_iter().flatten() {
                        if let Some(id) = int(&update["update_id"]) {
                            let mut state = self.state.lock().unwrap();
                            state.offset = state.offset.max(id + 1);
                        }
                        self.handle(update);
                    }
                }
                Err(failure) => self.failed(failure, &mut backoff),
            }
        }
    }

    fn failed(&self, failure: Failure, backoff: &mut u64) {
        let wait = match &failure {
            Failure::Unauthorized => {
                let mut state = self.state.lock().unwrap();
                state.revoked = true;
                state.problem = Some("revoked".into());
                self.refresh(&mut state);
                return;
            }
            Failure::Conflict => {
                let mut state = self.state.lock().unwrap();
                state.problem = Some("conflict".into());
                self.refresh(&mut state);
                30
            }
            Failure::TooMany(wait) => *wait,
            Failure::Network | Failure::Refused(_) => {
                if failure == Failure::Network {
                    let mut state = self.state.lock().unwrap();
                    if state.problem.is_none() {
                        state.problem = Some("offline".into());
                        self.refresh(&mut state);
                    }
                }
                let wait = *backoff;
                *backoff = (*backoff * 2).min(60);
                wait
            }
        };
        thread::sleep(Duration::from_secs(wait));
    }

    /// One update: a message, or a tap on a button.
    pub fn handle(&self, update: &Value) {
        let effects = {
            let mut state = self.state.lock().unwrap();
            if update["message"].is_object() {
                self.handle_message(&mut state, &update["message"])
            } else if update["callback_query"].is_object() {
                self.handle_tap(&mut state, &update["callback_query"])
            } else {
                Vec::new()
            }
        };
        for effect in effects {
            self.perform(effect);
        }
    }

    fn handle_message(&self, state: &mut State, message: &Value) -> Vec<Effect> {
        let chat = &message["chat"];
        let from = &message["from"];
        let (Some(chat_id), Some(user_id)) = (int(&chat["id"]), int(&from["id"])) else {
            return Vec::new();
        };
        if chat["type"].as_str() != Some("private") || from["is_bot"].as_bool() == Some(true) {
            return Vec::new();
        }
        let text = message["text"].as_str().unwrap_or("");
        if state.link.is_none() && state.linking.is_some() {
            let Some(code) = messages::code_in(text) else {
                return Vec::new();
            };
            let now = self.host.now();
            let (expected, expires) = state
                .linking
                .as_ref()
                .map(|l| (l.code.clone(), l.expires))
                .unwrap();
            if now > expires {
                state.linking = None;
                state.problem = Some("codeExpired".into());
            } else if code == expected {
                let link = Link {
                    chat: chat_id,
                    user: user_id,
                    name: person(from),
                };
                state.link = Some(link);
                state.linking = None;
                state.problem = None;
                state.settings.enabled = true;
                state.ends_ready = false;
                self.host.save(&Stored {
                    bot: state.bot.clone(),
                    link: state.link.clone(),
                });
                self.say(chat_id, &messages::linked(&self.host.computer()));
                self.set_commands(state);
                self.refresh(state);
                return vec![Effect::Enable];
            } else {
                let tries = state.linking.as_mut().map_or(0, |l| {
                    l.tries += 1;
                    l.tries
                });
                if tries >= messages::CODE_TRIES {
                    state.linking = None;
                    state.problem = Some("tooManyTries".into());
                }
                self.say(chat_id, messages::WRONG_CODE);
            }
            self.refresh(state);
            return Vec::new();
        }
        // Anyone but the linked person, or a group, is not answered at all.
        let Some(link) = state.link.clone() else {
            return Vec::new();
        };
        if !state.active() || chat_id != link.chat || user_id != link.user {
            return Vec::new();
        }
        // The linked person wrote (pressed Start, say): the bot isn't blocked any more.
        if state.problem.as_deref() == Some("blocked") {
            state.problem = None;
            self.refresh(state);
        }
        // Nothing typed while Openbar was not running reaches a session later.
        if message["date"].as_f64().unwrap_or(0.0) < state.started - 120.0 {
            return Vec::new();
        }
        let reply_to = int(&message["reply_to_message"]["message_id"]);
        self.typed(state, text, reply_to, &link)
    }

    fn typed(
        &self,
        state: &mut State,
        raw: &str,
        reply_to: Option<i64>,
        link: &Link,
    ) -> Vec<Effect> {
        let text: String = raw.trim().chars().take(4000).collect();
        if text.is_empty() {
            return Vec::new();
        }
        if let Some(rest) = text.strip_prefix('/') {
            let command = rest
                .chars()
                .take_while(|c| !c.is_whitespace() && *c != '@')
                .collect::<String>()
                .to_lowercase();
            match command.as_str() {
                "start" => self.say(link.chat, &messages::linked(&self.host.computer())),
                "sessions" => self.list_sessions(state, link.chat),
                "new" => return vec![Effect::Folders { chat: link.chat }],
                _ => self.say(link.chat, messages::HELP),
            }
            return Vec::new();
        }
        // The prompt of a session being started from the phone.
        if let Some(starting) = &state.starting
            && let (Some(agent), Some(prompt)) = (starting.agent, starting.prompt)
            && (reply_to == Some(prompt)
                || (reply_to.is_none() && self.host.now() - starting.since < 600.0))
        {
            let folder = state.starting.take().map(|s| s.folder).unwrap();
            return vec![Effect::Start {
                folder,
                agent,
                prompt: text,
                chat: link.chat,
            }];
        }
        let sessions = state.sessions.clone();
        // A reply to a question's message is the person's own answer.
        if let Some(reply_to) = reply_to {
            let found = state
                .sent
                .iter()
                .find(|(_, s)| s.message == Some(reply_to))
                .map(|(k, _)| k.clone());
            if let Some(k) = found {
                let entry = state.sent.get_mut(&k).unwrap();
                let ask = sessions
                    .iter()
                    .find(|s| s.id == entry.session)
                    .and_then(|s| {
                        s.permission
                            .iter()
                            .chain(&s.later_asks)
                            .find(|p| p.request_id == entry.request)
                    })
                    .cloned();
                if let Some(ask) = ask.filter(|a| !a.questions.is_empty())
                    && !entry.settled
                    && !entry.answering
                {
                    let open = (0..ask.questions.len())
                        .find(|q| {
                            entry.picked.get(q).is_none_or(|p| p.is_empty())
                                && !entry.typed.contains_key(q)
                        })
                        .unwrap_or(0);
                    entry.typed.insert(open, text);
                    if let Some(answers) = messages::answers(&ask, &entry.picked, &entry.typed) {
                        let labels = messages::labels(&answers, &ask);
                        return self.answer(
                            state,
                            &k,
                            Decision::Answer(answers),
                            Outcome::Answered(labels),
                        );
                    }
                    self.say(link.chat, messages::PICK_THE_REST);
                    return Vec::new();
                }
            }
        }
        let target = match reply_to {
            Some(id) => match state.message_sessions.get(&id) {
                Some(session) => messages::reply_target(Some(session), &sessions),
                None => {
                    self.say(link.chat, messages::EARLIER_RUN);
                    return Vec::new();
                }
            },
            None => match state
                .write_target
                .as_ref()
                .filter(|id| sessions.iter().any(|s| &s.id == *id))
            {
                Some(id) => Some(id.clone()),
                None => messages::reply_target(None, &sessions),
            },
        };
        let Some(session) = target.and_then(|id| sessions.iter().find(|s| s.id == id).cloned())
        else {
            // Several could take it: the person picks, and the text waits.
            let open = reachable(&sessions);
            if reply_to.is_some() || open.is_empty() {
                self.say(link.chat, messages::NO_SESSION);
            } else {
                self.ask_which(state, text, &open, link.chat);
            }
            return Vec::new();
        };
        vec![Effect::Reply {
            name: display_name(&session),
            session: session.id,
            text,
            chat: link.chat,
        }]
    }

    /// Asks where a message goes, one button a session; the text waits.
    fn ask_which(&self, state: &mut State, text: String, sessions: &[&Session], chat: i64) {
        state.next_text += 1;
        let number = state.next_text;
        state.waiting_texts.insert(number, text);
        if state.waiting_texts.len() > 20 {
            state.waiting_texts.pop_first();
        }
        let mut keyboard = Vec::new();
        for session in sessions.iter().take(8) {
            let title = format!(
                "{} · {}",
                messages::agent_name(session.provider),
                display_name(session)
            );
            let row = [vec![Button {
                title,
                action: Action::Deliver(number),
            }]];
            keyboard.extend(self.numbered(state, &row, &session_key(&session.id)).0);
        }
        self.enqueue(Job::Call {
            method: "sendMessage",
            body: message_body(chat, messages::WHICH_ONE, json!(keyboard)),
        });
    }

    /// The commands Telegram lists under the message field, once a run.
    fn set_commands(&self, state: &mut State) {
        if state.commands_set || state.transport.is_none() {
            return;
        }
        state.commands_set = true;
        self.enqueue(Job::Call {
            method: "setMyCommands",
            body: json!({"commands": messages::commands(), "scope": {"type": "all_private_chats"}}),
        });
    }

    /// /sessions: what each one does, with Write and Stop.
    fn list_sessions(&self, state: &mut State, chat: i64) {
        let shown: Vec<Session> = state
            .sessions
            .iter()
            .filter(|s| listed(s))
            .take(12)
            .cloned()
            .collect();
        let named: Vec<(&Session, String)> = shown.iter().map(|s| (s, display_name(s))).collect();
        let text = messages::session_list(&named, &self.host.computer(), state.settings.hide_code);
        let mut keyboard = Vec::new();
        for (index, session) in shown.iter().enumerate() {
            let mut row = Vec::new();
            if session.accepts_replies {
                row.push(Button {
                    title: format!("{}. Write", index + 1),
                    action: Action::Write,
                });
            }
            if session.can_stop && session.phase.is_working() {
                row.push(Button {
                    title: format!("{}. Stop", index + 1),
                    action: Action::Stop,
                });
            }
            if !row.is_empty() {
                keyboard.extend(self.numbered(state, &[row], &session_key(&session.id)).0);
            }
        }
        // A reply to a list of one goes to that session.
        let only = match shown.as_slice() {
            [only] => Some(only.id.clone()),
            _ => None,
        };
        self.enqueue(Job::Send {
            body: message_body(chat, &text, json!(keyboard)),
            serial: None,
            key: None,
            session: only,
        });
    }

    /// A button that isn't a request's: a card's, a list's, New session's
    /// or the test's. None for a request's button.
    fn command(
        &self,
        state: &mut State,
        action: &Action,
        key: &str,
        query: &str,
        chat: i64,
    ) -> Option<Vec<Effect>> {
        let session = session_of(key)
            .and_then(|id| state.sessions.iter().find(|s| s.id == id))
            .cloned();
        match action {
            Action::Write => {
                let Some(session) = session.filter(|s| s.accepts_replies) else {
                    self.answer_tap(state, query, Some(messages::CANT_WRITE));
                    return Some(Vec::new());
                };
                self.answer_tap(state, query, None);
                state.write_target = Some(session.id.clone());
                let text = messages::writing(&display_name(&session));
                self.enqueue(Job::Send {
                    body: asking(chat, &text, "Message"),
                    serial: None,
                    key: None,
                    session: Some(session.id),
                });
            }
            Action::Stop => {
                let Some(session) = session else {
                    self.answer_tap(state, query, Some(messages::SETTLED));
                    return Some(Vec::new());
                };
                self.answer_tap(state, query, None);
                return Some(vec![Effect::Stop {
                    name: display_name(&session),
                    session: session.id,
                    chat,
                }]);
            }
            Action::Deliver(number) => {
                let Some((session, text)) =
                    session.and_then(|s| Some((s, state.waiting_texts.remove(number)?)))
                else {
                    self.answer_tap(state, query, Some(messages::SETTLED));
                    return Some(Vec::new());
                };
                self.answer_tap(state, query, None);
                state.write_target = Some(session.id.clone());
                return Some(vec![Effect::Reply {
                    name: display_name(&session),
                    session: session.id,
                    text,
                    chat,
                }]);
            }
            Action::NewIn(folder) => {
                self.answer_tap(state, query, None);
                return Some(vec![Effect::Agents {
                    folder: *folder,
                    chat,
                }]);
            }
            Action::NewWith(agent) => {
                self.answer_tap(state, query, None);
                self.picked_agent(state, *agent, chat);
            }
            Action::Test(allow) => {
                self.answer_tap(state, query, Some(messages::test_answered(*allow)));
            }
            _ => return None,
        }
        Some(Vec::new())
    }

    /// New session: the agent picked, so the prompt is asked for.
    fn picked_agent(&self, state: &mut State, agent: Provider, chat: i64) {
        let Some(starting) = state.starting.as_mut() else {
            return;
        };
        starting.agent = Some(agent);
        let text = messages::new_prompt(messages::agent_name(agent), &starting.folder.name);
        self.enqueue(Job::Prompt {
            body: asking(chat, &text, "Prompt"),
            agent,
        });
    }

    fn handle_tap(&self, state: &mut State, query: &Value) -> Vec<Effect> {
        let Some(id) = query["id"].as_str().map(str::to_owned) else {
            return Vec::new();
        };
        let Some(link) = state.link.clone() else {
            return Vec::new();
        };
        if int(&query["from"]["id"]) != Some(link.user)
            || int(&query["message"]["chat"]["id"]) != Some(link.chat)
        {
            return Vec::new();
        }
        let Some((run, number)) = query["data"].as_str().and_then(messages::parse_callback) else {
            self.answer_tap(state, &id, None);
            return Vec::new();
        };
        if run != state.run {
            self.answer_tap(state, &id, Some(messages::EARLIER_RUN));
            return Vec::new();
        }
        let found = state.actions.get(&number).cloned();
        if state.active()
            && let Some((k, action)) = &found
            && let Some(effects) = self.command(state, action, k, &id, link.chat)
        {
            return effects;
        }
        let live = found.as_ref().and_then(|(k, action)| {
            let entry = state.sent.get(k)?;
            if entry.settled || entry.answering || !state.active() {
                return None;
            }
            let session = state
                .sessions
                .iter()
                .find(|s| s.id == entry.session)?
                .clone();
            let ask = session
                .permission
                .iter()
                .chain(&session.later_asks)
                .find(|p| p.request_id == entry.request)?
                .clone();
            Some((k.clone(), action.clone(), session, ask))
        });
        let Some((k, action, session, ask)) = live else {
            self.answer_tap(state, &id, Some(messages::SETTLED));
            return Vec::new();
        };
        self.answer_tap(state, &id, None);
        match action {
            Action::Allow => {
                let outcome = if messages::is_plan(&ask) {
                    Outcome::PlanApproved(None)
                } else {
                    Outcome::Allowed
                };
                self.answer(state, &k, Decision::Allow, outcome)
            }
            Action::Always if session.codex_server() => {
                let mut effects = vec![Effect::AutoAllow(session.id.clone())];
                effects.extend(self.answer(state, &k, Decision::Allow, Outcome::Always));
                effects
            }
            Action::Always => self.answer(state, &k, Decision::AllowAlways, Outcome::Always),
            Action::Deny => self.answer(state, &k, Decision::Deny, Outcome::Denied),
            Action::KeepPlanning => self.answer(state, &k, Decision::Deny, Outcome::KeptPlanning),
            Action::Skip => self.answer(state, &k, Decision::Deny, Outcome::Skipped),
            Action::ApprovePlan(mode) => self.answer(
                state,
                &k,
                mode.map_or(Decision::Allow, Decision::ApprovePlan),
                Outcome::PlanApproved(mode.map(|m| messages::plan_label(m).to_owned())),
            ),
            Action::Pick(q, o) => {
                if q >= ask.questions.len() {
                    return Vec::new();
                }
                if messages::answers_on_tap(&ask) {
                    let picked = Picked::from([(q, [o].into())]);
                    let Some(answers) = messages::answers(&ask, &picked, &BTreeMap::new()) else {
                        return Vec::new();
                    };
                    let labels = messages::labels(&answers, &ask);
                    return self.answer(
                        state,
                        &k,
                        Decision::Answer(answers),
                        Outcome::Answered(labels),
                    );
                }
                let hide = state.settings.hide_code;
                let entry = state.sent.get_mut(&k).unwrap();
                let chosen = entry.picked.entry(q).or_default();
                if ask.questions[q].multi_select {
                    if !chosen.remove(&o) {
                        chosen.insert(o);
                    }
                } else {
                    *chosen = [o].into();
                    entry.typed.remove(&q);
                }
                let picked = entry.picked.clone();
                let message = entry.message;
                let old = std::mem::take(&mut entry.numbers);
                for n in old {
                    state.actions.remove(&n);
                }
                let buttons = messages::buttons(&ask, &session, hide, &picked);
                let keyboard = self.issue(state, &buttons, &k);
                if let Some(message) = message {
                    self.enqueue(Job::Call {
                        method: "editMessageReplyMarkup",
                        body: json!({"chat_id": link.chat, "message_id": message, "reply_markup": {"inline_keyboard": keyboard}}),
                    });
                }
                Vec::new()
            }
            Action::Send => {
                let entry = &state.sent[&k];
                let Some(answers) = messages::answers(&ask, &entry.picked, &entry.typed) else {
                    return Vec::new();
                };
                let labels = messages::labels(&answers, &ask);
                self.answer(
                    state,
                    &k,
                    Decision::Answer(answers),
                    Outcome::Answered(labels),
                )
            }
            // Not a request's: `command` took it.
            Action::Write
            | Action::Stop
            | Action::Deliver(_)
            | Action::NewIn(_)
            | Action::NewWith(_)
            | Action::Test(_) => Vec::new(),
        }
    }

    fn answer_tap(&self, state: &State, id: &str, text: Option<&str>) {
        let Some(transport) = state.transport.clone() else {
            return;
        };
        let mut body = json!({"callback_query_id": id});
        if let Some(text) = text {
            body["text"] = json!(text);
        }
        thread::spawn(move || {
            let _ = transport.call("answerCallbackQuery", &body, Duration::from_secs(10));
        });
    }

    /// Marks the request as being answered; the answer goes out once the state is let go.
    fn answer(
        &self,
        state: &mut State,
        k: &str,
        decision: Decision,
        outcome: Outcome,
    ) -> Vec<Effect> {
        let Some(entry) = state.sent.get_mut(k) else {
            return Vec::new();
        };
        entry.answering = true;
        vec![Effect::Decide {
            key: k.to_owned(),
            session: entry.session.clone(),
            request: entry.request.clone(),
            decision,
            revision: entry.revision.clone(),
            outcome,
        }]
    }

    fn perform(&self, effect: Effect) {
        match effect {
            Effect::AutoAllow(session) => self.host.auto_allow(&session),
            Effect::Enable => self.host.set_enabled(true),
            Effect::Decide {
                key,
                session,
                request,
                decision,
                revision,
                outcome,
            } => {
                let sent = self
                    .host
                    .decide(&session, &request, decision, revision.as_deref());
                let mut state = self.state.lock().unwrap();
                let Some(entry) = state.sent.get_mut(&key) else {
                    return;
                };
                entry.answering = false;
                let outcome = if sent {
                    outcome
                } else {
                    let now = state
                        .sessions
                        .iter()
                        .find(|s| s.id == session)
                        .and_then(|s| {
                            s.permission
                                .iter()
                                .chain(&s.later_asks)
                                .find(|p| p.request_id == request)
                        })
                        .map(revision_of);
                    if now.is_some_and(|r| r != revision) {
                        Outcome::Changed
                    } else {
                        Outcome::Failed
                    }
                };
                self.settle(&mut state, &key, outcome);
            }
            Effect::Reply {
                session,
                text,
                name,
                chat,
            } => self.aside(chat, move |host| match host.reply(&session, &text) {
                None => messages::sent_to(&name),
                Some(why) => messages::reply_failed(why, &name),
            }),
            Effect::Stop {
                session,
                name,
                chat,
            } => self.aside(chat, move |host| match host.stop(&session) {
                None => messages::stopped(&name),
                Some(why) => messages::stop_refused(why, &name),
            }),
            Effect::Start {
                folder,
                agent,
                prompt,
                chat,
            } => self.aside(chat, move |host| {
                match host.start(&folder, agent, &prompt) {
                    None => messages::new_started(messages::agent_name(agent), &folder.name),
                    Some(problem) => messages::new_failed(&messages::start_problem(&problem)),
                }
            }),
            Effect::Folders { chat } => {
                let mut folders = self.host.recent_folders();
                folders.sort_by(|a, b| {
                    b.used
                        .unwrap_or(f64::NEG_INFINITY)
                        .total_cmp(&a.used.unwrap_or(f64::NEG_INFINITY))
                });
                folders.truncate(8);
                let mut state = self.state.lock().unwrap();
                state.starting = None;
                state.start_folders = folders;
                if state.start_folders.is_empty() {
                    self.say(chat, messages::NEW_NO_FOLDERS);
                    return;
                }
                let rows: Vec<Vec<Button>> = state
                    .start_folders
                    .iter()
                    .enumerate()
                    .map(|(index, folder)| {
                        vec![Button {
                            title: folder.name.clone(),
                            action: Action::NewIn(index),
                        }]
                    })
                    .collect();
                let (keyboard, _) = self.numbered(&mut state, &rows, "new");
                self.enqueue(Job::Call {
                    method: "sendMessage",
                    body: message_body(chat, messages::NEW_WHERE, json!(keyboard)),
                });
            }
            Effect::Agents { folder, chat } => {
                let Some(folder) = self
                    .state
                    .lock()
                    .unwrap()
                    .start_folders
                    .get(folder)
                    .cloned()
                else {
                    return;
                };
                let agents = self.host.startable();
                let mut state = self.state.lock().unwrap();
                if agents.is_empty() {
                    self.say(chat, messages::NEW_NO_AGENTS);
                    return;
                }
                let rows: Vec<Vec<Button>> = agents
                    .chunks(2)
                    .map(|pair| {
                        pair.iter()
                            .map(|agent| Button {
                                title: messages::agent_name(*agent).to_owned(),
                                action: Action::NewWith(*agent),
                            })
                            .collect()
                    })
                    .collect();
                let (keyboard, _) = self.numbered(&mut state, &rows, "new");
                let text = messages::new_which(&folder.name);
                state.starting = Some(Starting {
                    folder,
                    agent: None,
                    prompt: None,
                    since: self.host.now(),
                });
                self.enqueue(Job::Call {
                    method: "sendMessage",
                    body: message_body(chat, &text, json!(keyboard)),
                });
            }
        }
    }

    /// Runs what may take a while off the thread that reads updates, then
    /// says on the phone how it went.
    fn aside(&self, chat: i64, work: impl FnOnce(&dyn Host) -> String + Send + 'static) {
        let host = self.host.clone();
        let me = self.state.lock().unwrap().transport.clone();
        thread::spawn(move || {
            let words = work(host.as_ref());
            if let Some(transport) = me {
                let _ = transport.call(
                    "sendMessage",
                    &message_body(chat, &words, json!([])),
                    Duration::from_secs(20),
                );
            }
        });
    }

    // MARK: Sending

    fn look_loop(self: Arc<Self>) {
        loop {
            let wait = {
                let state = self.state.lock().unwrap();
                state
                    .resync_at
                    .map(|at| (at - self.host.now()).clamp(0.05, 15.0))
                    .unwrap_or(15.0)
            };
            {
                let pending = self.look.lock().unwrap();
                let (mut pending, _) = self
                    .look_wake
                    .wait_timeout_while(pending, Duration::from_secs_f64(wait), |p| !*p)
                    .unwrap();
                *pending = false;
            }
            self.sync();
        }
    }

    fn wake_look(&self) {
        *self.look.lock().unwrap() = true;
        self.look_wake.notify_all();
    }

    /// Looks at what waits and sends, updates or settles messages.
    pub fn sync(&self) {
        let focus = {
            let mut state = self.state.lock().unwrap();
            state.resync_at = None;
            if !state.running || !state.active() || !state.snapshot {
                return;
            }
            state.settings.hours.focus
        };
        // Read with no lock held: the system may take a while to say.
        let moment = messages::Moment {
            locked: self.host.locked(),
            idle: self.host.idle(),
            minute: self.host.minute(),
            weekday: self.host.weekday(),
            focus_on: if focus { self.host.focus_on() } else { None },
        };
        let mut state = self.state.lock().unwrap();
        if !state.running || !state.active() || !state.snapshot {
            return;
        }
        let sessions = state.sessions.clone();
        let mut live: HashMap<String, (&Session, &Permission)> = HashMap::new();
        for session in sessions
            .iter()
            .filter(|s| s.id != crate::sessions::sample::ID)
        {
            for ask in session.permission.iter().chain(&session.later_asks) {
                live.insert(key(&session.id, &ask.request_id), (session, ask));
            }
        }
        let keys: Vec<String> = state.sent.keys().cloned().collect();
        for k in keys {
            let entry = &state.sent[&k];
            if entry.answering {
                continue;
            }
            match live.get(&k) {
                Some((_, ask)) => {
                    if !entry.settled && revision(ask) != entry.revision {
                        // The same request now says something else: the old
                        // message stops, and a new one goes out below.
                        self.settle(&mut state, &k, Outcome::Changed);
                        state.sent.remove(&k);
                    }
                }
                None => {
                    if !entry.settled {
                        // The session's answers from the phone say whether it was one.
                        let outcome = Outcome::ended(
                            &entry.request,
                            sessions.iter().find(|s| s.id == entry.session),
                        );
                        self.settle(&mut state, &k, outcome);
                    }
                    state.sent.remove(&k);
                }
            }
        }
        let away = messages::sends(&state.settings, moment.locked, moment.idle);
        let now = self.host.now();
        if away {
            let mut fresh = false;
            let mut waiting: Vec<(&String, &(&Session, &Permission))> = live.iter().collect();
            waiting.sort_by(|a, b| a.1.1.since.total_cmp(&b.1.1.since));
            for (k, (session, ask)) in waiting {
                if state.sent.contains_key(k) {
                    continue;
                }
                let event = messages::Event::of_ask(ask);
                if !state.settings.events.contains(&event) {
                    continue;
                }
                let delivery = moment.delivery(session, event, &state.settings.hours);
                if delivery == messages::Delivery::Skip {
                    continue;
                }
                // A moment first, for what the island answers by itself.
                if now - ask.since < 1.5 {
                    fresh = true;
                    continue;
                }
                self.send_ask(
                    &mut state,
                    k,
                    session,
                    ask,
                    delivery == messages::Delivery::Silent,
                );
            }
            if fresh {
                state.resync_at = Some(now + 1.6);
            }
        }
        // Ends seen when the bridge starts, or while the person was here,
        // are never sent later.
        let mut current = HashSet::new();
        for session in sessions
            .iter()
            .filter(|s| s.id != crate::sessions::sample::ID)
        {
            let Some((end, at)) = messages::terminal(session) else {
                continue;
            };
            // One message a turn: its end can still move a moment.
            let turn = session.turn_started.unwrap_or(at);
            let id = format!("{}\u{1}{turn}", session.id);
            let event = messages::Event::of_end(end);
            if state.ends_ready
                && away
                && !state.ends.contains(&id)
                && state.settings.events.contains(&event)
            {
                let delivery = moment.delivery(session, event, &state.settings.hours);
                if delivery != messages::Delivery::Skip {
                    let message = messages::ended(
                        end,
                        session,
                        &display_name(session),
                        state.settings.hide_code,
                    );
                    // The turn's card gives way to the message about its end.
                    if state
                        .cards
                        .get(&session.id)
                        .is_some_and(|c| c.turn == turn_of(session))
                    {
                        self.retire(&mut state, &session.id);
                    }
                    self.post(
                        &state,
                        message,
                        &session.id,
                        delivery == messages::Delivery::Silent,
                    );
                }
            }
            current.insert(id);
        }
        state.ends.extend(current.iter().cloned());
        if state.ends.len() > 2048 {
            state.ends = current;
        }
        state.ends_ready = true;
        self.sync_cards(&mut state, &sessions, away, now);
    }

    // MARK: Cards

    /// Starts, edits, pauses and closes the sessions' cards.
    fn sync_cards(&self, state: &mut State, sessions: &[Session], away: bool, now: f64) {
        if !state.settings.feed {
            for card in state.cards.values_mut() {
                card.done = true;
            }
            return;
        }
        let mut here = HashSet::new();
        for session in sessions
            .iter()
            .filter(|s| s.id != crate::sessions::sample::ID)
        {
            here.insert(session.id.clone());
            let turn = turn_of(session);
            let in_turn = session.phase.is_active() || session.phase.is_waiting();
            if session.quiet.is_some() {
                // Muted or hidden: its card stays as it was.
                if let Some(card) = state.cards.get_mut(&session.id) {
                    card.done = true;
                }
                continue;
            }
            match state.cards.get(&session.id) {
                Some(card) if card.turn == turn => {
                    if card.done {
                        continue;
                    }
                    if !away {
                        if !card.paused {
                            self.update_card(state, session, Footer::Paused(now));
                        }
                    } else if in_turn {
                        self.update_card(state, session, Footer::Live(now));
                    } else {
                        let ended = session.turn_ended_at.unwrap_or(now);
                        self.update_card(state, session, Footer::Ended(ended));
                    }
                }
                _ if away && in_turn => self.start_card(state, session, turn, now),
                _ => {}
            }
        }
        let gone: Vec<String> = state
            .cards
            .keys()
            .filter(|id| !here.contains(*id))
            .cloned()
            .collect();
        for id in gone {
            if state.cards.get(&id).is_some_and(|c| !c.done && !c.retired) {
                self.close_card(state, &id, now);
            }
            state.cards.remove(&id);
        }
        let owing: Vec<String> = state
            .cards
            .iter()
            .filter(|(_, c)| c.owed.is_some())
            .map(|(id, _)| id.clone())
            .collect();
        for id in owing {
            self.flush_card(state, &id, now);
        }
    }

    fn card_message(&self, state: &State, session: &Session, shown: Footer) -> Message {
        messages::card(
            session,
            &display_name(session),
            state.settings.hide_code,
            shown,
            &|at| self.host.minute_at(at),
        )
    }

    /// The card's words without the time its footer gives, and its buttons.
    fn card_content(&self, state: &State, session: &Session, shown: Footer) -> String {
        let message = self.card_message(state, session, shown.at(0.0));
        let titles: Vec<&str> = message
            .buttons
            .iter()
            .flatten()
            .map(|b| b.title.as_str())
            .collect();
        format!("{}\u{1}{}", message.text, titles.join("\u{1}"))
    }

    fn start_card(&self, state: &mut State, session: &Session, turn: String, now: f64) {
        let Some(chat) = state.link.as_ref().map(|l| l.chat) else {
            return;
        };
        state.serial += 1;
        let serial = state.serial;
        let shown = Footer::Live(now);
        let message = self.card_message(state, session, shown);
        let content = self.card_content(state, session, shown);
        if let Some(old) = state.cards.remove(&session.id) {
            forget(state, old.numbers);
        }
        let (keyboard, numbers) = self.numbered(state, &message.buttons, &session_key(&session.id));
        state.cards.insert(
            session.id.clone(),
            Card {
                serial,
                turn,
                message: None,
                content,
                edited_at: now,
                owed: None,
                numbers,
                paused: false,
                done: false,
                retired: false,
            },
        );
        let mut body = message_body(chat, &message.text, json!(keyboard));
        body["disable_notification"] = json!(true);
        self.enqueue(Job::Card {
            body,
            session: session.id.clone(),
            serial,
        });
    }

    /// Owes the card an edit when what it says changed.
    fn update_card(&self, state: &mut State, session: &Session, shown: Footer) {
        let content = self.card_content(state, session, shown);
        if !state
            .cards
            .get(&session.id)
            .is_some_and(|c| !c.done && !c.retired && c.content != content)
        {
            return;
        }
        let message = self.card_message(state, session, shown);
        let card = state.cards.get_mut(&session.id).unwrap();
        card.content = content;
        match shown {
            Footer::Paused(_) => card.paused = true,
            Footer::Ended(_) | Footer::Closed(_) => card.done = true,
            Footer::Live(_) => card.paused = false,
        }
        card.owed = Some(message);
    }

    /// The session is gone: the card says so and stops.
    fn close_card(&self, state: &mut State, id: &str, now: f64) {
        let Some(chat) = state.link.as_ref().map(|l| l.chat) else {
            return;
        };
        let Some(card) = state.cards.get_mut(id) else {
            return;
        };
        let Some(message) = card.message else {
            return;
        };
        card.done = true;
        let numbers = std::mem::take(&mut card.numbers);
        let words = card.content.split('\u{1}').next().unwrap_or("");
        // The footer is the last part; the session's own lines stay.
        let mut parts: Vec<&str> = words.split("\n\n").collect();
        parts.pop();
        let closed = messages::footer(Footer::Closed(now), &|at| self.host.minute_at(at));
        let text = format!("{}\n\n<i>{closed}</i>", parts.join("\n\n"));
        forget(state, numbers);
        let mut body = message_body(chat, &text, json!([]));
        body["message_id"] = json!(message);
        self.enqueue(Job::Call {
            method: "editMessageText",
            body,
        });
    }

    /// Edits the card with what it owes, at most once every few seconds; a
    /// last edit (paused, ended) goes at once.
    fn flush_card(&self, state: &mut State, id: &str, now: f64) {
        let Some(chat) = state.link.as_ref().map(|l| l.chat) else {
            return;
        };
        let Some(card) = state.cards.get(id) else {
            return;
        };
        let (Some(owed), Some(message)) = (card.owed.clone(), card.message) else {
            return;
        };
        let due = card.edited_at + CARD_INTERVAL;
        if due > now && !card.done && !card.paused {
            resync_by(state, due);
            return;
        }
        let old = std::mem::take(&mut state.cards.get_mut(id).unwrap().numbers);
        forget(state, old);
        let (keyboard, numbers) = self.numbered(state, &owed.buttons, &session_key(id));
        let card = state.cards.get_mut(id).unwrap();
        card.numbers = numbers;
        card.owed = None;
        card.edited_at = now;
        let mut body = message_body(chat, &owed.text, json!(keyboard));
        body["message_id"] = json!(message);
        self.enqueue(Job::Call {
            method: "editMessageText",
            body,
        });
    }

    /// The turn's end has its own message, so the card goes.
    fn retire(&self, state: &mut State, id: &str) {
        let Some(chat) = state.link.as_ref().map(|l| l.chat) else {
            return;
        };
        let Some(card) = state.cards.get_mut(id).filter(|c| !c.retired) else {
            return;
        };
        card.retired = true;
        card.done = true;
        card.owed = None;
        let numbers = std::mem::take(&mut card.numbers);
        let message = card.message;
        forget(state, numbers);
        if let Some(message) = message {
            self.enqueue(Job::Call {
                method: "deleteMessage",
                body: json!({"chat_id": chat, "message_id": message}),
            });
        }
    }

    fn send_ask(
        &self,
        state: &mut State,
        k: &str,
        session: &Session,
        ask: &Permission,
        silent: bool,
    ) {
        let Some(link) = state.link.clone() else {
            return;
        };
        let message = messages::ask(
            ask,
            session,
            &display_name(session),
            state.settings.hide_code,
            &Picked::new(),
        );
        state.serial += 1;
        let serial = state.serial;
        state.sent.insert(
            k.to_owned(),
            Sent {
                serial,
                session: session.id.clone(),
                request: ask.request_id.clone(),
                revision: revision(ask),
                message: None,
                text: message.text.clone(),
                picked: Picked::new(),
                typed: BTreeMap::new(),
                numbers: Vec::new(),
                answering: false,
                settled: false,
            },
        );
        let keyboard = self.issue(state, &message.buttons, k);
        let mut body = message_body(link.chat, &message.text, keyboard);
        body["disable_notification"] = json!(silent);
        self.enqueue(Job::Send {
            body,
            serial: Some(serial),
            key: Some(k.to_owned()),
            session: Some(session.id.clone()),
        });
    }

    fn post(&self, state: &State, message: Message, session: &str, silent: bool) {
        let Some(link) = &state.link else { return };
        let mut body = message_body(link.chat, &message.text, json!([]));
        body["disable_notification"] = json!(silent);
        self.enqueue(Job::Send {
            body,
            serial: None,
            key: None,
            session: Some(session.to_owned()),
        });
    }

    /// Ends a request's message with how it went, and takes its buttons away.
    fn settle(&self, state: &mut State, k: &str, outcome: Outcome) {
        let minute = self.host.minute();
        let Some(chat) = state.link.as_ref().map(|l| l.chat) else {
            return;
        };
        let Some(entry) = state.sent.get_mut(k) else {
            return;
        };
        if entry.settled {
            return;
        }
        entry.settled = true;
        let numbers = std::mem::take(&mut entry.numbers);
        let text = format!("{}\n\n{}", entry.text, messages::outcome(&outcome, minute));
        let message = entry.message;
        let serial = entry.serial;
        for n in numbers {
            state.actions.remove(&n);
        }
        match message {
            Some(id) => {
                let mut body = message_body(chat, &text, json!([]));
                body["message_id"] = json!(id);
                self.enqueue(Job::Call {
                    method: "editMessageText",
                    body,
                });
            }
            None => {
                state.owed.insert(serial, text);
            }
        }
    }

    /// Numbers the buttons of a request's message for this run.
    fn issue(&self, state: &mut State, rows: &[Vec<Button>], k: &str) -> Value {
        let (keyboard, numbers) = self.numbered(state, rows, k);
        if let Some(entry) = state.sent.get_mut(k) {
            entry.numbers.extend(numbers);
        }
        json!(keyboard)
    }

    /// Numbers buttons for this run, each standing for its action on `k`:
    /// the keyboard's rows, and the numbers given.
    fn numbered(
        &self,
        state: &mut State,
        rows: &[Vec<Button>],
        k: &str,
    ) -> (Vec<Vec<Value>>, Vec<u64>) {
        // Old buttons of lists and New session are let go after a while.
        if state.actions.len() > 4000 {
            let live: HashSet<u64> = state
                .sent
                .values()
                .flat_map(|e| e.numbers.iter().copied())
                .chain(state.cards.values().flat_map(|c| c.numbers.iter().copied()))
                .collect();
            let recent = state.next.saturating_sub(400);
            state.actions.retain(|n, _| live.contains(n) || *n > recent);
        }
        let run = state.run.clone();
        let mut numbers = Vec::new();
        let keyboard = rows
            .iter()
            .map(|row| {
                row.iter()
                    .map(|button| {
                        state.next += 1;
                        let n = state.next;
                        state.actions.insert(n, (k.to_owned(), button.action.clone()));
                        numbers.push(n);
                        json!({"text": button.title, "callback_data": messages::callback_data(&run, n)})
                    })
                    .collect()
            })
            .collect();
        (keyboard, numbers)
    }

    fn say(&self, chat: i64, text: &str) {
        self.enqueue(Job::Call {
            method: "sendMessage",
            body: message_body(chat, text, json!([])),
        });
    }

    fn enqueue(&self, job: Job) {
        self.outbox.lock().unwrap().push_back(job);
        self.outbox_wake.notify_all();
    }

    /// One call at a time, a moment apart, as Telegram asks of bots.
    fn send_jobs(self: Arc<Self>) {
        loop {
            let job = {
                let mut outbox = self.outbox.lock().unwrap();
                while outbox.is_empty() {
                    outbox = self.outbox_wake.wait(outbox).unwrap();
                }
                outbox.pop_front().unwrap()
            };
            self.run_job(job);
            thread::sleep(Duration::from_millis(350));
        }
    }

    fn run_job(&self, job: Job) {
        let Some(transport) = self.state.lock().unwrap().transport.clone() else {
            return;
        };
        let call = |method: &str, body: &Value| match transport.call(
            method,
            body,
            Duration::from_secs(20),
        ) {
            Err(Failure::TooMany(wait)) => {
                thread::sleep(Duration::from_secs(wait));
                transport.call(method, body, Duration::from_secs(20))
            }
            other => other,
        };
        match job {
            Job::Call { method, body } => {
                if call(method, &body) == Err(Failure::Unauthorized) {
                    let mut state = self.state.lock().unwrap();
                    state.revoked = true;
                    state.problem = Some("revoked".into());
                    self.refresh(&mut state);
                }
            }
            Job::Send {
                body,
                serial,
                key,
                session,
            } => {
                let result = call("sendMessage", &body);
                let mut state = self.state.lock().unwrap();
                let sent = match result {
                    Ok(sent) => sent,
                    Err(failure) => {
                        // Refused for good (the bot blocked, say) stays sent, so it
                        // isn't sent again at every look; anything else is tried again.
                        let refused = matches!(failure, Failure::Refused(_));
                        if let (Some(serial), Some(k)) = (serial, key) {
                            state.owed.remove(&serial);
                            let open = state
                                .sent
                                .get(&k)
                                .is_some_and(|e| e.serial == serial && !e.settled);
                            if open
                                && refused
                                && let Some(entry) = state.sent.get_mut(&k)
                            {
                                entry.settled = true;
                            } else if open {
                                state.sent.remove(&k);
                            }
                        }
                        // Only while linked: an answer that comes after Unlink says nothing.
                        if let Failure::Refused(reason) = &failure
                            && blocked(reason)
                            && state.link.is_some()
                        {
                            state.problem = Some("blocked".into());
                            self.refresh(&mut state);
                        }
                        return;
                    }
                };
                if state.problem.as_deref() == Some("blocked") {
                    state.problem = None;
                    self.refresh(&mut state);
                }
                let Some(id) = int(&sent["message_id"]) else {
                    return;
                };
                if let Some(session) = session {
                    remember(&mut state, id, session);
                }
                let Some(serial) = serial else { return };
                if let Some(entry) = key
                    .and_then(|k| state.sent.get_mut(&k))
                    .filter(|e| e.serial == serial)
                {
                    entry.message = Some(id);
                }
                if let Some(text) = state.owed.remove(&serial)
                    && let Some(chat) = state.link.as_ref().map(|l| l.chat)
                {
                    let mut body = message_body(chat, &text, json!([]));
                    body["message_id"] = json!(id);
                    drop(state);
                    let _ = call("editMessageText", &body);
                }
            }
            Job::Card {
                body,
                session,
                serial,
            } => {
                let result = call("sendMessage", &body);
                let mut state = self.state.lock().unwrap();
                let sent = match result {
                    Ok(sent) => sent,
                    Err(failure) => {
                        let refused = matches!(failure, Failure::Refused(_));
                        let numbers = match state.cards.get_mut(&session) {
                            Some(card) if card.serial == serial && refused => {
                                // Refused for good (the bot blocked, say): no card this
                                // turn, rather than one started again at every look.
                                card.done = true;
                                card.owed = None;
                                std::mem::take(&mut card.numbers)
                            }
                            Some(card) if card.serial == serial => {
                                // Not sent: the next look starts it again.
                                let numbers = std::mem::take(&mut card.numbers);
                                state.cards.remove(&session);
                                numbers
                            }
                            _ => Vec::new(),
                        };
                        forget(&mut state, numbers);
                        // Only while linked: an answer that comes after Unlink says nothing.
                        if let Failure::Refused(reason) = &failure
                            && blocked(reason)
                            && state.link.is_some()
                        {
                            state.problem = Some("blocked".into());
                            self.refresh(&mut state);
                        }
                        return;
                    }
                };
                let Some(id) = int(&sent["message_id"]) else {
                    // No message to edit: the next look starts it again.
                    if state
                        .cards
                        .get(&session)
                        .is_some_and(|c| c.serial == serial)
                        && let Some(card) = state.cards.remove(&session)
                    {
                        forget(&mut state, card.numbers);
                    }
                    return;
                };
                if state.problem.as_deref() == Some("blocked") {
                    state.problem = None;
                    self.refresh(&mut state);
                }
                remember(&mut state, id, session.clone());
                let Some(card) = state.cards.get_mut(&session).filter(|c| c.serial == serial)
                else {
                    return;
                };
                card.message = Some(id);
                if card.retired {
                    let Some(chat) = state.link.as_ref().map(|l| l.chat) else {
                        return;
                    };
                    drop(state);
                    let _ = call("deleteMessage", &json!({"chat_id": chat, "message_id": id}));
                    return;
                }
                let now = self.host.now();
                self.flush_card(&mut state, &session, now);
                // An edit not due yet waits for the next look, which may be far off.
                if state.cards.get(&session).is_some_and(|c| c.owed.is_some()) {
                    drop(state);
                    self.wake_look();
                }
            }
            Job::Prompt { body, agent } => {
                let Some(id) = call("sendMessage", &body)
                    .ok()
                    .and_then(|sent| int(&sent["message_id"]))
                else {
                    return;
                };
                let mut state = self.state.lock().unwrap();
                if let Some(starting) = state.starting.as_mut().filter(|s| s.agent == Some(agent)) {
                    starting.prompt = Some(id);
                }
            }
        }
    }
}

fn revision_of(ask: &Permission) -> Option<String> {
    revision(ask)
}

/// A token as BotFather hands it out: the bot's number, a colon, a secret.
/// Telegram's word that the person stopped or blocked the bot.
fn blocked(reason: &str) -> bool {
    let reason = reason.to_ascii_lowercase();
    reason.contains("blocked")
        || reason.contains("deactivated")
        || reason.contains("chat not found")
}

pub fn valid_token(token: &str) -> bool {
    let Some((id, secret)) = token.split_once(':') else {
        return false;
    };
    (3..=20).contains(&id.len())
        && id.chars().all(|c| c.is_ascii_digit())
        && (30..=100).contains(&secret.len())
        && secret
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex as StdMutex;

    const TOKEN: &str = "123456789:AAtesttokentesttokentesttokentest00";

    #[derive(Default)]
    struct FakeTransport {
        calls: StdMutex<Vec<(String, Value)>>,
        /// Telegram's words when it won't take a message.
        refuse: StdMutex<Option<String>>,
    }

    impl Transport for FakeTransport {
        fn call(&self, method: &str, body: &Value, _: Duration) -> Result<Value, Failure> {
            self.calls
                .lock()
                .unwrap()
                .push((method.to_owned(), body.clone()));
            match method {
                "getMe" => Ok(json!({"username": "openbar_test_bot"})),
                "sendMessage" => match self.refuse.lock().unwrap().clone() {
                    Some(reason) => Err(Failure::Refused(reason)),
                    None => {
                        Ok(json!({"message_id": 100 + self.calls.lock().unwrap().len() as i64}))
                    }
                },
                _ => Ok(json!(true)),
            }
        }
    }

    struct FakeApi(Arc<FakeTransport>);
    impl Api for FakeApi {
        fn connect(&self, _: &str) -> Arc<dyn Transport> {
            self.0.clone()
        }
    }

    /// Session, request, decision and revision of an answer.
    type Decided = (String, String, Decision, Option<String>);

    /// A session started from the phone: its folder, agent and prompt.
    type Started = (String, Provider, String);

    #[derive(Default)]
    struct FakeHost {
        decided: StdMutex<Vec<Decided>>,
        auto: StdMutex<Vec<String>>,
        idle: StdMutex<f64>,
        enabled: StdMutex<Option<bool>>,
        /// Seconds since the test began.
        later: StdMutex<f64>,
        replied: StdMutex<Vec<(String, String)>>,
        stopped: StdMutex<Vec<String>>,
        started: StdMutex<Vec<Started>>,
        folders: StdMutex<Vec<RecentFolder>>,
        agents: StdMutex<Vec<Provider>>,
    }

    impl Host for FakeHost {
        fn decide(
            &self,
            session: &str,
            request: &str,
            decision: Decision,
            revision: Option<&str>,
        ) -> bool {
            self.decided.lock().unwrap().push((
                session.into(),
                request.into(),
                decision,
                revision.map(Into::into),
            ));
            true
        }
        fn reply(&self, session: &str, text: &str) -> Option<&'static str> {
            self.replied
                .lock()
                .unwrap()
                .push((session.into(), text.into()));
            None
        }
        fn auto_allow(&self, session: &str) {
            self.auto.lock().unwrap().push(session.into());
        }
        fn locked(&self) -> bool {
            false
        }
        fn idle(&self) -> f64 {
            *self.idle.lock().unwrap()
        }
        fn minute(&self) -> u32 {
            600
        }
        /// UTC, so the tests read the same anywhere.
        fn minute_at(&self, at: f64) -> u32 {
            (at.rem_euclid(86_400.0) / 60.0) as u32
        }
        fn weekday(&self) -> u32 {
            5
        }
        fn focus_on(&self) -> Option<bool> {
            None
        }
        fn now(&self) -> f64 {
            1000.0 + *self.later.lock().unwrap()
        }
        fn computer(&self) -> String {
            "PC".into()
        }
        fn changed(&self, _: &Status) {}
        fn save(&self, _: &Stored) {}
        fn save_token(&self, _: Option<&str>) -> bool {
            true
        }
        fn qr(&self, _: &str) -> Option<String> {
            None
        }
        fn set_enabled(&self, on: bool) {
            *self.enabled.lock().unwrap() = Some(on);
        }
        fn stop(&self, session: &str) -> Option<&'static str> {
            self.stopped.lock().unwrap().push(session.into());
            None
        }
        fn recent_folders(&self) -> Vec<RecentFolder> {
            self.folders.lock().unwrap().clone()
        }
        fn startable(&self) -> Vec<Provider> {
            self.agents.lock().unwrap().clone()
        }
        fn start(&self, folder: &RecentFolder, agent: Provider, prompt: &str) -> Option<String> {
            self.started
                .lock()
                .unwrap()
                .push((folder.path.clone(), agent, prompt.into()));
            None
        }
    }

    /// Requests alone; the cards' tests turn the cards on.
    fn bridge(idle: f64) -> (Arc<Bridge>, Arc<FakeTransport>, Arc<FakeHost>) {
        bridge_with(idle, false)
    }

    fn bridge_with(idle: f64, feed: bool) -> (Arc<Bridge>, Arc<FakeTransport>, Arc<FakeHost>) {
        let transport = Arc::new(FakeTransport::default());
        let host = Arc::new(FakeHost::default());
        *host.idle.lock().unwrap() = idle;
        let link = Link {
            chat: 555,
            user: 555,
            name: "@me".into(),
        };
        let settings = Settings {
            enabled: true,
            feed,
            ..Default::default()
        };
        let bridge = Bridge::new(
            host.clone(),
            Arc::new(FakeApi(transport.clone())),
            Stored {
                bot: Some("openbar_test_bot".into()),
                link: Some(link),
            },
            Some(TOKEN.into()),
            settings,
        );
        bridge.state.lock().unwrap().running = true;
        bridge.copies.store(true, Ordering::Relaxed);
        (bridge, transport, host)
    }

    fn waiting(codex: bool) -> Session {
        let mut s = crate::sessions::sample::waiting(1, "/w", 0.0);
        s.id = "s1".into();
        s.project = "web".into();
        s.name = "web".into();
        s.provider = if codex {
            crate::sessions::models::Provider::Codex
        } else {
            crate::sessions::models::Provider::Claude
        };
        s.via = None;
        let mut p = Permission::new("r1", "Bash", Some("ls"), true, 0.0);
        p.set_content("ls", true, Some(2));
        p.detail = "ls".into();
        s.permission = Some(p);
        s.later_asks = Vec::new();
        s
    }

    /// Runs what the sender thread would.
    fn flush(bridge: &Bridge) {
        loop {
            let job = bridge.outbox.lock().unwrap().pop_front();
            match job {
                Some(job) => bridge.run_job(job),
                None => break,
            }
        }
    }

    fn sent_messages(transport: &FakeTransport) -> Vec<Value> {
        transport
            .calls
            .lock()
            .unwrap()
            .iter()
            .filter(|(m, _)| m == "sendMessage")
            .map(|(_, b)| b.clone())
            .collect()
    }

    fn tap(bridge: &Bridge, from: i64, title: &str, transport: &FakeTransport) {
        let message = sent_messages(transport).last().cloned().unwrap();
        let data = message["reply_markup"]["inline_keyboard"]
            .as_array()
            .unwrap()
            .iter()
            .flat_map(|r| r.as_array().unwrap().clone())
            .find(|b| b["text"] == title)
            .unwrap()["callback_data"]
            .clone();
        bridge.handle(
            &json!({"update_id": 1, "callback_query": {"id": "q", "from": {"id": from},
            "message": {"message_id": 101, "chat": {"id": 555, "type": "private"}}, "data": data}}),
        );
    }

    #[test]
    fn a_message_telegram_refuses_is_not_sent_again_and_again() {
        let (bridge, transport, _) = bridge(400.0);
        *transport.refuse.lock().unwrap() = Some("Forbidden: bot was blocked by the user".into());
        for _ in 0..3 {
            bridge.publish(&[waiting(false)]);
            bridge.sync();
            flush(&bridge);
        }
        assert_eq!(sent_messages(&transport).len(), 1);
        assert_eq!(bridge.status().problem.as_deref(), Some("blocked"));
        // Unblocked: the next request goes out, and the problem clears.
        *transport.refuse.lock().unwrap() = None;
        let mut next = waiting(false);
        next.permission.as_mut().unwrap().request_id = "r2".into();
        bridge.publish(&[next]);
        bridge.sync();
        flush(&bridge);
        assert_eq!(sent_messages(&transport).len(), 2);
        assert_eq!(bridge.status().problem, None);
    }

    #[test]
    fn blocked_clears_once_the_linked_person_writes_again() {
        let (bridge, transport, _) = bridge(400.0);
        *transport.refuse.lock().unwrap() = Some("Forbidden: bot was blocked by the user".into());
        bridge.publish(&[waiting(false)]);
        bridge.sync();
        flush(&bridge);
        assert_eq!(bridge.status().problem.as_deref(), Some("blocked"));
        *transport.refuse.lock().unwrap() = None;
        let start = |from: i64| {
            json!({"update_id": 7, "message": {"message_id": 9, "date": 1_000_000_000,
            "chat": {"id": from, "type": "private"}, "from": {"id": from}, "text": "/start"}})
        };
        bridge.handle(&start(999));
        assert_eq!(
            bridge.status().problem.as_deref(),
            Some("blocked"),
            "not from a stranger"
        );
        bridge.handle(&start(555));
        assert_eq!(bridge.status().problem, None);
    }

    #[test]
    fn a_token_the_store_cant_give_back_says_so() {
        let fresh = |token: Option<String>| {
            let transport = Arc::new(FakeTransport::default());
            Bridge::new(
                Arc::new(FakeHost::default()),
                Arc::new(FakeApi(transport)),
                Stored {
                    bot: Some("openbar_test_bot".into()),
                    link: None,
                },
                token,
                Settings::default(),
            )
        };
        // Link a phone before the store answered: it links once the token comes.
        let bridge = fresh(None);
        bridge.start_linking();
        assert!(bridge.status().linking.is_none());
        bridge.token_loaded(Some(TOKEN.into()));
        assert!(bridge.status().linking.is_some());
        // The store answered without it: Settings says so, and Link a phone too.
        let bridge = fresh(None);
        bridge.token_loaded(None);
        assert_eq!(bridge.status().problem.as_deref(), Some("tokenUnreadable"));
        bridge.start_linking();
        assert!(bridge.status().linking.is_none());
        assert_eq!(bridge.status().problem.as_deref(), Some("tokenUnreadable"));
        // Nothing kept from before: nothing to say.
        let bridge = Bridge::new(
            Arc::new(FakeHost::default()),
            Arc::new(FakeApi(Arc::new(FakeTransport::default()))),
            Stored::default(),
            None,
            Settings::default(),
        );
        bridge.token_loaded(None);
        assert_eq!(bridge.status().problem, None);
    }

    #[test]
    fn nothing_goes_out_while_the_person_is_here() {
        let (bridge, transport, _) = bridge(10.0);
        bridge.publish(&[waiting(false)]);
        bridge.sync();
        flush(&bridge);
        assert!(sent_messages(&transport).is_empty());
    }

    #[test]
    fn a_request_goes_out_when_away_and_a_tap_answers_it() {
        let (bridge, transport, host) = bridge(400.0);
        bridge.publish(&[waiting(false)]);
        bridge.sync();
        flush(&bridge);
        let sent = sent_messages(&transport);
        assert_eq!(sent.len(), 1);
        assert!(sent[0]["text"].as_str().unwrap().contains("<pre>ls</pre>"));
        // A stranger's tap does nothing.
        tap(&bridge, 666, "Allow", &transport);
        assert!(host.decided.lock().unwrap().is_empty());
        tap(&bridge, 555, "Allow", &transport);
        let decided = host.decided.lock().unwrap().clone();
        assert_eq!(decided.len(), 1);
        assert_eq!(decided[0].2, Decision::Allow);
        assert!(decided[0].3.is_some(), "the message's revision goes along");
        flush(&bridge);
        let edits: Vec<Value> = transport
            .calls
            .lock()
            .unwrap()
            .iter()
            .filter(|(m, _)| m == "editMessageText")
            .map(|(_, b)| b.clone())
            .collect();
        assert!(
            edits.last().unwrap()["text"]
                .as_str()
                .unwrap()
                .ends_with("<b>Allowed from your phone</b> · 10:00")
        );
        // A second tap is too late.
        tap(&bridge, 555, "Deny", &transport);
        assert_eq!(host.decided.lock().unwrap().len(), 1);
    }

    #[test]
    fn codex_always_allows_the_turn() {
        let (bridge, transport, host) = bridge(400.0);
        bridge.publish(&[waiting(true)]);
        bridge.sync();
        flush(&bridge);
        tap(&bridge, 555, "Always", &transport);
        assert_eq!(host.auto.lock().unwrap().as_slice(), ["s1"]);
        assert_eq!(host.decided.lock().unwrap()[0].2, Decision::Allow);
    }

    #[test]
    fn an_answer_on_the_computer_updates_the_message() {
        let (bridge, transport, _) = bridge(400.0);
        bridge.publish(&[waiting(false)]);
        bridge.sync();
        flush(&bridge);
        let mut answered = waiting(false);
        answered.permission = None;
        bridge.publish(&[answered]);
        bridge.sync();
        flush(&bridge);
        let edits: Vec<Value> = transport
            .calls
            .lock()
            .unwrap()
            .iter()
            .filter(|(m, _)| m == "editMessageText")
            .map(|(_, b)| b.clone())
            .collect();
        assert!(
            edits[0]["text"]
                .as_str()
                .unwrap()
                .contains("Answered on the computer.")
        );
        assert_eq!(edits[0]["reply_markup"]["inline_keyboard"], json!([]));
    }

    #[test]
    fn an_answer_from_another_channel_reads_as_from_the_phone() {
        let (bridge, transport, _) = bridge(400.0);
        let asked = waiting(false);
        bridge.publish(std::slice::from_ref(&asked));
        bridge.sync();
        flush(&bridge);
        let mut answered = asked.clone();
        answered.permission = None;
        answered.phone_answers = vec![crate::phone::answers::PhoneAnswer::new(
            asked.permission.as_ref(),
            "r1",
            &Decision::Deny,
            1000.0,
        )];
        bridge.publish(&[answered]);
        bridge.sync();
        flush(&bridge);
        let edits = calls(&transport, "editMessageText");
        assert!(
            text(&edits[0]).contains("<b>Denied from your phone</b> · 10:00"),
            "{}",
            text(&edits[0])
        );
    }

    #[test]
    fn a_look_before_the_sessions_come_takes_nothing_for_news() {
        let (bridge, transport, _) = bridge(400.0);
        // Copying just began (the token was read late): no sessions yet.
        bridge.sync();
        let mut s = working("s1", "web");
        s.phase = crate::sessions::models::SessionPhase::Finished;
        s.turn_completed = true;
        s.turn_ended_at = Some(995.0);
        s.last_text = Some("Done long ago.".into());
        bridge.publish(&[s]);
        bridge.sync();
        flush(&bridge);
        assert!(
            sent_messages(&transport).is_empty(),
            "an end from before is not news"
        );
    }

    #[test]
    fn telegram_lists_the_commands_when_a_linked_phone_starts_again() {
        // The token comes with the bridge.
        let (bridge, transport, _) = bridge(10.0);
        bridge.begin();
        flush(&bridge);
        assert_eq!(calls(&transport, "setMyCommands").len(), 1);
        // The token comes later, read from the secret store.
        let transport = Arc::new(FakeTransport::default());
        let host = Arc::new(FakeHost::default());
        let bridge = Bridge::new(
            host,
            Arc::new(FakeApi(transport.clone())),
            Stored {
                bot: Some("openbar_test_bot".into()),
                link: Some(Link {
                    chat: 555,
                    user: 555,
                    name: "@me".into(),
                }),
            },
            None,
            Settings {
                enabled: true,
                ..Default::default()
            },
        );
        bridge.begin();
        flush(&bridge);
        assert!(
            calls(&transport, "setMyCommands").is_empty(),
            "no token yet"
        );
        bridge.token_loaded(Some(TOKEN.into()));
        bridge.token_loaded(Some("123:other".into()));
        flush(&bridge);
        assert_eq!(calls(&transport, "setMyCommands").len(), 1, "once a run");
        assert_eq!(
            bridge.state.lock().unwrap().token.as_deref(),
            Some(TOKEN),
            "the first token read stays"
        );
        // Unlinked before the store answered: the late read is ignored.
        let (bridge, _, _) = bridge_with(10.0, false);
        bridge.unlink();
        bridge.token_loaded(Some(TOKEN.into()));
        assert!(bridge.state.lock().unwrap().token.is_none());
    }

    #[test]
    fn a_tap_from_an_earlier_run_does_nothing() {
        let (bridge, _, host) = bridge(400.0);
        bridge.publish(&[waiting(false)]);
        bridge.sync();
        bridge.handle(
            &json!({"update_id": 1, "callback_query": {"id": "q", "from": {"id": 555},
            "message": {"message_id": 101, "chat": {"id": 555}}, "data": "zzzzzz:1"}}),
        );
        assert!(host.decided.lock().unwrap().is_empty());
    }

    #[test]
    fn linking_takes_only_the_right_code() {
        let transport = Arc::new(FakeTransport::default());
        let host = Arc::new(FakeHost::default());
        let bridge = Bridge::new(
            host.clone(),
            Arc::new(FakeApi(transport.clone())),
            Stored::default(),
            None,
            Settings::default(),
        );
        bridge.state.lock().unwrap().running = true;
        assert_eq!(
            bridge.use_token("nope").problem.as_deref(),
            Some("invalidToken")
        );
        let status = bridge.use_token(TOKEN);
        assert_eq!(status.bot.as_deref(), Some("openbar_test_bot"));
        let code = status.linking.unwrap().code;
        let message = |text: &str, chat_type: &str| {
            json!({"update_id": 2, "message": {"message_id": 1, "date": 1000,
            "chat": {"id": 777, "type": chat_type}, "from": {"id": 777, "username": "me"}, "text": text}})
        };
        bridge.handle(&message(&format!("/start {code}"), "group"));
        assert!(bridge.status().linked.is_none(), "never from a group");
        bridge.handle(&message("ABCDEFGH", "private"));
        assert!(bridge.status().linked.is_none());
        bridge.handle(&message(&format!("/start {code}"), "private"));
        assert_eq!(bridge.status().linked.as_deref(), Some("@me"));
        assert!(bridge.state.lock().unwrap().active());
        assert_eq!(
            *host.enabled.lock().unwrap(),
            Some(true),
            "Settings shows the switch on"
        );
        flush(&bridge);
        let commands = calls(&transport, "setMyCommands");
        assert_eq!(commands.len(), 1, "the commands are set once linked");
        assert_eq!(commands[0]["commands"], messages::commands());
        assert!(
            sent_messages(&transport)
                .iter()
                .any(|m| text(m).starts_with("<b>Connected to PC.</b>"))
        );
        bridge.unlink();
        assert_eq!(*host.enabled.lock().unwrap(), Some(false));
        assert!(bridge.status().linked.is_none() && bridge.status().bot.is_none());
    }

    fn calls(transport: &FakeTransport, method: &str) -> Vec<Value> {
        transport
            .calls
            .lock()
            .unwrap()
            .iter()
            .filter(|(m, _)| m == method)
            .map(|(_, b)| b.clone())
            .collect()
    }

    fn titles(message: &Value) -> Vec<Vec<String>> {
        message["reply_markup"]["inline_keyboard"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|row| {
                row.as_array()
                    .unwrap()
                    .iter()
                    .map(|b| b["text"].as_str().unwrap().to_owned())
                    .collect()
            })
            .collect()
    }

    fn text(message: &Value) -> &str {
        message["text"].as_str().unwrap_or("")
    }

    /// Time passes.
    fn later(host: &FakeHost, seconds: f64) {
        *host.later.lock().unwrap() += seconds;
    }

    /// Waits for what the bridge does on a thread of its own.
    fn eventually(what: &str, done: impl Fn() -> bool) {
        for _ in 0..300 {
            if done() {
                return;
            }
            thread::sleep(Duration::from_millis(10));
        }
        panic!("never happened: {what}");
    }

    /// The linked person types a message, maybe as a reply.
    fn type_text(bridge: &Bridge, text: &str, reply_to: Option<i64>) {
        let mut message = json!({"message_id": 9, "date": 1000,
            "chat": {"id": 555, "type": "private"}, "from": {"id": 555}, "text": text});
        if let Some(id) = reply_to {
            message["reply_to_message"] = json!({"message_id": id});
        }
        bridge.handle(&json!({"update_id": 3, "message": message}));
    }

    /// Taps a button of this message.
    fn press_on(bridge: &Bridge, message: &Value, title: &str) {
        let data = message["reply_markup"]["inline_keyboard"]
            .as_array()
            .into_iter()
            .flatten()
            .flat_map(|row| row.as_array().cloned().unwrap_or_default())
            .find(|b| b["text"] == title)
            .unwrap_or_else(|| panic!("no button {title} in {message}"))["callback_data"]
            .clone();
        bridge.handle(
            &json!({"update_id": 1, "callback_query": {"id": "q", "from": {"id": 555},
            "message": {"message_id": 101, "chat": {"id": 555, "type": "private"}}, "data": data}}),
        );
    }

    /// Taps the newest button with this title, on a message sent or edited.
    fn press(bridge: &Bridge, transport: &FakeTransport, title: &str) {
        let message = transport
            .calls
            .lock()
            .unwrap()
            .iter()
            .rev()
            .filter(|(m, _)| m == "sendMessage" || m == "editMessageText")
            .map(|(_, b)| b.clone())
            .find(|b| titles(b).iter().flatten().any(|t| t == title))
            .unwrap_or_else(|| panic!("no button {title}"));
        press_on(bridge, &message, title);
    }

    fn tap_answered(transport: &FakeTransport, words: &str) -> bool {
        calls(transport, "answerCallbackQuery")
            .iter()
            .any(|b| b["text"] == words)
    }

    /// A session at work that takes replies and can be stopped.
    fn working(id: &str, project: &str) -> Session {
        let mut s = crate::sessions::sample::waiting(1, "/w", 0.0);
        s.id = id.into();
        s.project = project.into();
        s.name = project.into();
        s.via = None;
        s.phase = crate::sessions::models::SessionPhase::Generating;
        s.phase_since = 990.0;
        s.turn_started = Some(990.0);
        s.permission = None;
        s.accepts_replies = true;
        s.can_stop = true;
        s
    }

    fn card_of(bridge: &Bridge, session: &str) -> i64 {
        bridge.state.lock().unwrap().cards[session].message.unwrap()
    }

    #[test]
    fn a_card_starts_silently_when_away_and_follows_the_session() {
        let (bridge, transport, host) = bridge_with(400.0, true);
        let mut s = working("s1", "web");
        bridge.publish(&[s.clone()]);
        bridge.sync();
        flush(&bridge);
        let sent = sent_messages(&transport);
        assert_eq!(sent.len(), 1);
        assert_eq!(sent[0]["disable_notification"], json!(true), "silent");
        assert_eq!(
            text(&sent[0]),
            "<b>Claude Code</b> · web\n\n<b>Working</b> · since 00:16\n\n<i>Live · updated 00:16</i>"
        );
        assert_eq!(titles(&sent[0]), [["Write to this session", "Stop"]]);
        let card = card_of(&bridge, "s1");
        // Nothing changed: nothing is edited.
        later(&host, 1.0);
        bridge.sync();
        flush(&bridge);
        assert!(calls(&transport, "editMessageText").is_empty());
        // A change within four seconds of the last edit waits for the look then.
        s.last_text = Some("Reading the tests".into());
        bridge.publish(&[s.clone()]);
        bridge.sync();
        flush(&bridge);
        assert!(calls(&transport, "editMessageText").is_empty());
        assert_eq!(bridge.state.lock().unwrap().resync_at, Some(1004.0));
        s.phase = crate::sessions::models::SessionPhase::RunningTool;
        s.current_tool = Some(crate::sessions::models::ToolUse::new(
            "t",
            "Bash",
            Some("bun test".into()),
            1001.0,
        ));
        bridge.publish(&[s.clone()]);
        later(&host, 1.0);
        bridge.sync();
        flush(&bridge);
        assert!(calls(&transport, "editMessageText").is_empty());
        later(&host, 3.0);
        bridge.sync();
        flush(&bridge);
        let edits = calls(&transport, "editMessageText");
        assert_eq!(edits.len(), 1, "both changes in one edit");
        assert_eq!(edits[0]["message_id"], json!(card));
        assert_eq!(
            text(&edits[0]),
            "<b>Claude Code</b> · web\n\n<b>Running</b> · since 00:16\nBash: bun test\n\n<blockquote>Reading the tests</blockquote>\n\n<i>Live · updated 00:16</i>"
        );
        assert_eq!(titles(&edits[0]), [["Write to this session", "Stop"]]);
        // Its Stop stops the session's turn.
        press(&bridge, &transport, "Stop");
        eventually("stopped", || {
            host.stopped.lock().unwrap().as_slice() == ["s1"]
                && sent_messages(&transport)
                    .iter()
                    .any(|m| text(m) == "Stopped web’s turn.")
        });
        // A session muted since keeps its card as it was.
        s.quiet = Some(crate::sessions::quiet::Quiet {
            mode: crate::sessions::quiet::Mode::Mute,
            by_folder: false,
        });
        s.last_text = Some("Muted now".into());
        bridge.publish(&[s.clone()]);
        later(&host, 10.0);
        bridge.sync();
        flush(&bridge);
        assert_eq!(calls(&transport, "editMessageText").len(), 1);
    }

    #[test]
    fn a_card_telegram_refuses_is_not_started_again_and_again() {
        let (bridge, transport, host) = bridge_with(400.0, true);
        *transport.refuse.lock().unwrap() = Some("Forbidden: bot was blocked by the user".into());
        let mut s = working("s1", "web");
        for step in 0..4 {
            s.last_text = Some(format!("Step {step}"));
            bridge.publish(&[s.clone()]);
            later(&host, 5.0);
            bridge.sync();
            flush(&bridge);
        }
        assert_eq!(sent_messages(&transport).len(), 1, "tried once this turn");
        assert!(calls(&transport, "editMessageText").is_empty());
        assert_eq!(bridge.status().problem.as_deref(), Some("blocked"));
        // Unblocked: the next turn has its card, and the problem clears.
        *transport.refuse.lock().unwrap() = None;
        s.turn_started = Some(1100.0);
        bridge.publish(&[s.clone()]);
        bridge.sync();
        flush(&bridge);
        assert_eq!(sent_messages(&transport).len(), 2);
        assert!(bridge.state.lock().unwrap().cards["s1"].message.is_some());
        assert_eq!(bridge.status().problem, None);
    }

    #[test]
    fn a_card_pauses_while_the_person_is_back() {
        let (bridge, transport, host) = bridge_with(400.0, true);
        let mut s = working("s1", "web");
        bridge.publish(&[s.clone()]);
        bridge.sync();
        flush(&bridge);
        // Back at the computer: the card says so at once, without Stop.
        *host.idle.lock().unwrap() = 10.0;
        later(&host, 1.0);
        bridge.sync();
        flush(&bridge);
        let edits = calls(&transport, "editMessageText");
        assert_eq!(edits.len(), 1);
        assert!(
            text(&edits[0]).ends_with("<i>Paused while you’re at the computer · 00:16</i>"),
            "{}",
            text(&edits[0])
        );
        assert_eq!(titles(&edits[0]), [["Write to this session"]]);
        // It stays as it was while the person is here.
        s.last_text = Some("More words".into());
        bridge.publish(&[s.clone()]);
        later(&host, 5.0);
        bridge.sync();
        flush(&bridge);
        assert_eq!(calls(&transport, "editMessageText").len(), 1);
        // Away again, it goes on.
        *host.idle.lock().unwrap() = 400.0;
        later(&host, 5.0);
        bridge.sync();
        flush(&bridge);
        let edits = calls(&transport, "editMessageText");
        assert_eq!(edits.len(), 2);
        assert!(text(&edits[1]).contains("<blockquote>More words</blockquote>"));
        assert!(text(&edits[1]).contains("<i>Live · updated"));
        assert_eq!(sent_messages(&transport).len(), 1, "the same card");
    }

    #[test]
    fn a_card_gives_way_to_the_message_about_its_turns_end() {
        let (bridge, transport, host) = bridge_with(400.0, true);
        let mut s = working("s1", "web");
        bridge.publish(&[s.clone()]);
        bridge.sync();
        flush(&bridge);
        let card = card_of(&bridge, "s1");
        later(&host, 2.0);
        s.phase = crate::sessions::models::SessionPhase::Finished;
        s.turn_completed = true;
        s.turn_ended_at = Some(1001.0);
        s.last_text = Some("All done.".into());
        bridge.publish(&[s.clone()]);
        bridge.sync();
        flush(&bridge);
        let deleted = calls(&transport, "deleteMessage");
        assert_eq!(deleted.len(), 1);
        assert_eq!(deleted[0]["message_id"], json!(card));
        let sent = sent_messages(&transport);
        assert_eq!(sent.len(), 2);
        assert!(text(&sent[1]).contains("Finished."));
        assert!(calls(&transport, "editMessageText").is_empty());
        let methods: Vec<String> = transport
            .calls
            .lock()
            .unwrap()
            .iter()
            .map(|(m, _)| m.clone())
            .collect();
        let gone = methods.iter().position(|m| m == "deleteMessage").unwrap();
        let end = methods.iter().rposition(|m| m == "sendMessage").unwrap();
        assert!(gone < end, "the card goes first: {methods:?}");
        // A next turn starts a new card.
        s.phase = crate::sessions::models::SessionPhase::Generating;
        s.turn_started = Some(1010.0);
        s.turn_completed = false;
        later(&host, 10.0);
        bridge.publish(&[s.clone()]);
        bridge.sync();
        flush(&bridge);
        assert_eq!(sent_messages(&transport).len(), 3);
        assert_ne!(card_of(&bridge, "s1"), card);
    }

    #[test]
    fn a_card_ends_with_its_turn_when_no_message_says_so() {
        let (bridge, transport, host) = bridge_with(400.0, true);
        bridge.state.lock().unwrap().settings.events = messages::Event::requests();
        let mut s = working("s1", "web");
        bridge.publish(&[s.clone()]);
        bridge.sync();
        flush(&bridge);
        later(&host, 1.0);
        s.phase = crate::sessions::models::SessionPhase::Finished;
        s.turn_completed = true;
        s.turn_ended_at = Some(1001.0);
        bridge.publish(&[s.clone()]);
        bridge.sync();
        flush(&bridge);
        let edits = calls(&transport, "editMessageText");
        assert_eq!(edits.len(), 1, "the last edit goes at once");
        assert!(text(&edits[0]).ends_with("<i>Turn ended · 00:16</i>"));
        assert_eq!(titles(&edits[0]), [["Write to this session"]]);
        // The session goes away: a card that ended stays as it was.
        bridge.publish(&[]);
        later(&host, 5.0);
        bridge.sync();
        flush(&bridge);
        assert_eq!(calls(&transport, "editMessageText").len(), 1);
        assert!(bridge.state.lock().unwrap().cards.is_empty());
    }

    #[test]
    fn a_card_says_when_its_session_is_gone() {
        let (bridge, transport, host) = bridge_with(400.0, true);
        bridge.publish(&[working("s1", "web")]);
        bridge.sync();
        flush(&bridge);
        bridge.publish(&[]);
        later(&host, 1.0);
        bridge.sync();
        flush(&bridge);
        let edits = calls(&transport, "editMessageText");
        assert_eq!(edits.len(), 1);
        assert_eq!(
            text(&edits[0]),
            "<b>Claude Code</b> · web\n\n<b>Working</b> · since 00:16\n\n<i>Session closed · 00:16</i>"
        );
        assert!(titles(&edits[0]).is_empty());
    }

    #[test]
    fn write_sends_the_next_messages_to_that_session() {
        let (bridge, transport, host) = bridge_with(400.0, true);
        bridge.publish(&[working("s1", "web"), working("s2", "api")]);
        bridge.sync();
        flush(&bridge);
        let api = sent_messages(&transport)
            .into_iter()
            .find(|m| text(m).contains("· api"))
            .unwrap();
        press_on(&bridge, &api, "Write to this session");
        flush(&bridge);
        let asked = sent_messages(&transport).last().cloned().unwrap();
        assert_eq!(
            text(&asked),
            "Writing to <b>api</b>. Send your message; the next ones go there too until you pick another session."
        );
        assert_eq!(asked["reply_markup"]["force_reply"], json!(true));
        type_text(&bridge, "run the tests", None);
        eventually("reaches api", || {
            host.replied.lock().unwrap().as_slice()
                == [("s2".to_owned(), "run the tests".to_owned())]
        });
        type_text(&bridge, "and lint", None);
        eventually("so does the next", || {
            host.replied.lock().unwrap().as_slice()
                == [
                    ("s2".to_owned(), "run the tests".to_owned()),
                    ("s2".to_owned(), "and lint".to_owned()),
                ]
        });
        eventually("told so", || {
            sent_messages(&transport)
                .iter()
                .filter(|m| text(m) == "Sent to api.")
                .count()
                == 2
        });
    }

    #[test]
    fn a_message_two_sessions_could_take_asks_which() {
        let (bridge, transport, host) = bridge(10.0);
        bridge.publish(&[working("s1", "web"), working("s2", "api")]);
        type_text(&bridge, "hello", None);
        flush(&bridge);
        let asked = sent_messages(&transport).last().cloned().unwrap();
        assert_eq!(text(&asked), "Which session is this for?");
        assert_eq!(
            titles(&asked),
            [["Claude Code · web"], ["Claude Code · api"]]
        );
        assert!(host.replied.lock().unwrap().is_empty(), "the text waits");
        press(&bridge, &transport, "Claude Code · api");
        eventually("delivered", || {
            host.replied.lock().unwrap().as_slice() == [("s2".to_owned(), "hello".to_owned())]
        });
        // The next message goes there too.
        type_text(&bridge, "more", None);
        eventually("followed", || host.replied.lock().unwrap().len() == 2);
        assert_eq!(host.replied.lock().unwrap()[1].0, "s2");
        // The text went once.
        press(&bridge, &transport, "Claude Code · web");
        eventually("settled", || tap_answered(&transport, messages::SETTLED));
        assert_eq!(host.replied.lock().unwrap().len(), 2);
        eventually("told so", || {
            sent_messages(&transport)
                .iter()
                .filter(|m| text(m) == "Sent to api.")
                .count()
                == 2
        });
        // With none to take it, it says so.
        bridge.publish(&[]);
        type_text(&bridge, "anyone?", None);
        flush(&bridge);
        assert_eq!(
            text(sent_messages(&transport).last().unwrap()),
            messages::NO_SESSION
        );
    }

    #[test]
    fn sessions_lists_what_runs() {
        let (bridge, transport, host) = bridge(10.0);
        let mut api = working("s2", "api");
        api.phase = crate::sessions::models::SessionPhase::Idle;
        api.can_stop = false;
        let mut hidden = working("s3", "secret");
        hidden.quiet = Some(crate::sessions::quiet::Quiet {
            mode: crate::sessions::quiet::Mode::Hide,
            by_folder: true,
        });
        bridge.publish(&[working("s1", "web"), api, hidden]);
        type_text(&bridge, "/sessions", None);
        flush(&bridge);
        let list = sent_messages(&transport).last().cloned().unwrap();
        assert_eq!(
            text(&list),
            "<b>Sessions on PC</b>\n1. <b>Claude Code</b> · web — Working\n2. <b>Claude Code</b> · api — Idle"
        );
        assert_eq!(
            titles(&list),
            [vec!["1. Write", "1. Stop"], vec!["2. Write"]]
        );
        press(&bridge, &transport, "1. Stop");
        eventually("stopped", || {
            host.stopped.lock().unwrap().as_slice() == ["s1"]
                && sent_messages(&transport)
                    .iter()
                    .any(|m| text(m) == "Stopped web’s turn.")
        });
        // /help, and anything it doesn't know, says what the bot does.
        type_text(&bridge, "/help", None);
        type_text(&bridge, "/what@openbar_test_bot", None);
        flush(&bridge);
        let sent = sent_messages(&transport);
        assert_eq!(text(&sent[sent.len() - 2]), messages::HELP);
        assert_eq!(text(&sent[sent.len() - 1]), messages::HELP);
    }

    #[test]
    fn new_starts_a_session_from_the_phone() {
        let (bridge, transport, host) = bridge(10.0);
        *host.folders.lock().unwrap() = vec![
            RecentFolder {
                path: "C:\\p\\web".into(),
                name: "web".into(),
                config_home: Some("C:\\h\\.claude".into()),
                used: Some(5.0),
            },
            RecentFolder {
                path: "C:\\p\\api".into(),
                name: "api".into(),
                config_home: None,
                used: Some(9.0),
            },
        ];
        *host.agents.lock().unwrap() = vec![Provider::Claude, Provider::Codex, Provider::Gemini];
        type_text(&bridge, "/new", None);
        flush(&bridge);
        let asked = sent_messages(&transport).last().cloned().unwrap();
        assert_eq!(text(&asked), messages::NEW_WHERE);
        assert_eq!(titles(&asked), [["api"], ["web"]], "the latest first");
        press(&bridge, &transport, "web");
        flush(&bridge);
        let asked = sent_messages(&transport).last().cloned().unwrap();
        assert_eq!(text(&asked), "Which agent, in <b>web</b>?");
        assert_eq!(
            titles(&asked),
            [vec!["Claude Code", "Codex"], vec!["Gemini CLI"]]
        );
        press(&bridge, &transport, "Codex");
        flush(&bridge);
        let asked = sent_messages(&transport).last().cloned().unwrap();
        assert_eq!(
            text(&asked),
            "Send the prompt for <b>Codex</b> in <b>web</b>."
        );
        assert_eq!(asked["reply_markup"]["force_reply"], json!(true));
        let prompt = bridge
            .state
            .lock()
            .unwrap()
            .starting
            .as_ref()
            .and_then(|s| s.prompt)
            .unwrap();
        type_text(&bridge, "add a readme", Some(prompt));
        eventually("started", || {
            host.started.lock().unwrap().as_slice()
                == [(
                    "C:\\p\\web".to_owned(),
                    Provider::Codex,
                    "add a readme".to_owned(),
                )]
        });
        eventually("told so", || {
            sent_messages(&transport).iter().any(|m| {
                text(m)
                    == "Started <b>Codex</b> in <b>web</b>. Its card shows up here once it’s running."
            })
        });
        assert!(bridge.state.lock().unwrap().starting.is_none());
        // With no folder to offer, it says so.
        host.folders.lock().unwrap().clear();
        type_text(&bridge, "/new", None);
        flush(&bridge);
        assert_eq!(
            text(sent_messages(&transport).last().unwrap()),
            messages::NEW_NO_FOLDERS
        );
    }

    #[test]
    fn the_test_messages_buttons_answer_nothing() {
        let (bridge, transport, host) = bridge(10.0);
        bridge.send_test();
        flush(&bridge);
        let test = sent_messages(&transport).last().cloned().unwrap();
        assert_eq!(text(&test), messages::TEST);
        assert_eq!(titles(&test), [["Deny", "Allow"]]);
        press(&bridge, &transport, "Allow");
        eventually("allow", || tap_answered(&transport, "Test: Allow works."));
        press(&bridge, &transport, "Deny");
        eventually("deny", || tap_answered(&transport, "Test: Deny works."));
        assert!(host.decided.lock().unwrap().is_empty());
    }

    #[test]
    fn tokens_look_like_botfathers() {
        assert!(valid_token(TOKEN));
        assert!(!valid_token("123:short"));
        assert!(!valid_token("abc:AAtesttokentesttokentesttokentest00"));
        assert!(!valid_token(
            "123456789:AAtest token with spaces and more text"
        ));
    }
}
