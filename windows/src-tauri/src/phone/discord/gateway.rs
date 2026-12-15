// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! Discord's Gateway (v10), one connection at a time (#497): HELLO, a
//! heartbeat with its jitter, IDENTIFY or RESUME, the dispatches handed on
//! as they come, and how the connection ended, so the caller knows whether
//! to resume, identify again, back off or stop. The socket is behind
//! `Socket`, so the steps are tested without the network.

use std::time::{Duration, Instant, SystemTime};

use serde_json::{Value, json};

/// GUILDS | GUILD_MESSAGES | DIRECT_MESSAGES | MESSAGE_CONTENT.
pub const INTENTS: u64 = 1 | (1 << 9) | (1 << 12) | (1 << 15);

/// The clock on the wall ran this much further than the one that stops
/// while the computer sleeps: it slept, and the connection is gone with it.
const SLEPT: Duration = Duration::from_secs(30);
/// How long Discord has to say HELLO.
const HELLO_WAIT: Duration = Duration::from_secs(20);
/// The longest a read waits, so the caller is asked often enough whether to go on.
const READ_STEP: Duration = Duration::from_secs(1);

/// What a read gave.
#[derive(Debug, PartialEq)]
pub enum Frame {
    Text(String),
    /// Nothing within the wait.
    Nothing,
    /// The connection closed, with Discord's code when it gave one.
    Closed(Option<u16>),
}

pub trait Socket: Send {
    /// Whether it went.
    fn send(&mut self, text: &str) -> bool;
    fn recv(&mut self, wait: Duration) -> Frame;
    fn close(&mut self, code: u16);
}

/// Opens a connection to the Gateway's address.
pub trait Dial: Send + Sync {
    fn dial(&self, url: &str) -> Option<Box<dyn Socket>>;
}

/// Why the bot can't connect at all.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Fatal {
    /// The token was revoked (4004).
    Unauthorized,
    /// The Message Content Intent is off in the Developer Portal (4014).
    IntentOff,
}

/// How a connection ended.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Ended {
    /// Gone, the session kept: connect again and resume it.
    Resume,
    /// The session is over: connect again and identify.
    Identify,
    /// Not connected at all (no HELLO): connect again after a wait.
    Dropped,
    Fatal(Fatal),
    /// The caller asked it to stop.
    Stopped,
}

/// What survives a connection, for a RESUME.
#[derive(Clone, Debug, Default)]
pub struct Session {
    pub token: String,
    pub session_id: Option<String>,
    pub seq: Option<u64>,
    pub resume_url: Option<String>,
    /// The bot's user and its application, from READY.
    pub user: Option<String>,
    pub application: Option<String>,
    /// How long an invalid session waits before connecting again, at least
    /// and at most (Discord asks for 1 to 5 seconds).
    pub invalid_wait: (Duration, Duration),
}

impl Session {
    pub fn new(token: &str) -> Session {
        let invalid_wait = if cfg!(test) {
            (Duration::ZERO, Duration::from_millis(20))
        } else {
            (Duration::from_secs(1), Duration::from_secs(5))
        };
        Session {
            token: token.to_owned(),
            invalid_wait,
            ..Default::default()
        }
    }

    pub fn resumable(&self) -> bool {
        self.session_id.is_some() && self.seq.is_some() && self.resume_url.is_some()
    }

    pub fn forget(&mut self) {
        self.session_id = None;
        self.seq = None;
        self.resume_url = None;
    }

    fn identify(&self) -> Value {
        json!({"op": 2, "d": {
            "token": self.token,
            "intents": INTENTS,
            "properties": {"os": std::env::consts::OS, "browser": "openbar", "device": "openbar"},
        }})
    }

    fn resume(&self) -> Value {
        json!({"op": 6, "d": {"token": self.token, "session_id": self.session_id, "seq": self.seq}})
    }

    fn heartbeat(&self) -> Value {
        json!({"op": 1, "d": self.seq})
    }
}

/// A random fraction of one, for the jitter Discord asks for.
pub fn jitter() -> f64 {
    let bytes = super::super::messages::random_bytes(4);
    f64::from(u32::from_le_bytes([bytes[0], bytes[1], bytes[2], bytes[3]])) / f64::from(u32::MAX)
}

fn between(low: Duration, high: Duration) -> Duration {
    low + (high.saturating_sub(low)).mul_f64(jitter())
}

/// How a close code ends the connection.
fn closed(code: Option<u16>, session: &mut Session) -> Ended {
    match code {
        Some(4004) => Ended::Fatal(Fatal::Unauthorized),
        Some(4013 | 4014) => Ended::Fatal(Fatal::IntentOff),
        // Invalid sequence, session timed out: the session is gone.
        Some(4007 | 4009) => {
            session.forget();
            Ended::Identify
        }
        // A version or sharding Openbar doesn't use: never comes back by itself.
        Some(4010..=4012) => {
            session.forget();
            Ended::Dropped
        }
        _ if session.resumable() => Ended::Resume,
        _ => Ended::Identify,
    }
}

/// Runs one connection until it ends. `events` gets each dispatch (its name
/// and data), `keep` is asked between reads whether to go on, `tick` runs
/// about once a second for the caller's chores.
pub fn run(
    socket: &mut dyn Socket,
    session: &mut Session,
    events: &mut dyn FnMut(&str, &Value),
    keep: &dyn Fn() -> bool,
    tick: &mut dyn FnMut(),
) -> Ended {
    // HELLO first, with how often to beat.
    let started = Instant::now();
    let interval = loop {
        if !keep() {
            socket.close(1000);
            return Ended::Stopped;
        }
        if started.elapsed() > HELLO_WAIT {
            socket.close(4000);
            return Ended::Dropped;
        }
        match socket.recv(READ_STEP) {
            Frame::Text(text) => {
                let Ok(payload) = serde_json::from_str::<Value>(&text) else {
                    continue;
                };
                if payload["op"].as_u64() == Some(10) {
                    let ms = payload["d"]["heartbeat_interval"]
                        .as_u64()
                        .unwrap_or(41_250);
                    break Duration::from_millis(ms.max(1));
                }
            }
            Frame::Nothing => {}
            Frame::Closed(None) => return Ended::Dropped,
            Frame::Closed(code) => return closed(code, session),
        }
    };
    let hello = if session.resumable() {
        session.resume()
    } else {
        session.identify()
    };
    if !socket.send(&hello.to_string()) {
        return closed(None, session);
    }
    // The first beat at a random point of the first interval.
    let mut next_beat = Instant::now() + interval.mul_f64(jitter());
    let mut acked = true;
    let mono = Instant::now();
    let wall = SystemTime::now();
    loop {
        if !keep() {
            // 1000 ends the session; nothing is to be resumed.
            socket.close(1000);
            return Ended::Stopped;
        }
        tick();
        let slept = SystemTime::now()
            .duration_since(wall)
            .unwrap_or_default()
            .saturating_sub(mono.elapsed());
        if slept > SLEPT {
            socket.close(4000);
            return closed(None, session);
        }
        let now = Instant::now();
        if now >= next_beat {
            // The last beat never got its ACK: a zombie connection.
            if !acked {
                socket.close(4000);
                return closed(None, session);
            }
            if !socket.send(&session.heartbeat().to_string()) {
                return closed(None, session);
            }
            acked = false;
            next_beat = now + interval;
        }
        let wait = next_beat
            .saturating_duration_since(Instant::now())
            .min(READ_STEP);
        match socket.recv(wait) {
            Frame::Nothing => {}
            Frame::Closed(code) => return closed(code, session),
            Frame::Text(text) => {
                let Ok(payload) = serde_json::from_str::<Value>(&text) else {
                    continue;
                };
                match payload["op"].as_u64() {
                    Some(0) => {
                        if let Some(seq) = payload["s"].as_u64() {
                            session.seq = Some(seq);
                        }
                        let name = payload["t"].as_str().unwrap_or("");
                        let d = &payload["d"];
                        if name == "READY" {
                            session.session_id = d["session_id"].as_str().map(str::to_owned);
                            session.resume_url =
                                d["resume_gateway_url"].as_str().map(str::to_owned);
                            session.user = d["user"]["id"].as_str().map(str::to_owned);
                            session.application =
                                d["application"]["id"].as_str().map(str::to_owned);
                        }
                        events(name, d);
                    }
                    // Discord asks for a beat now.
                    Some(1) => {
                        if !socket.send(&session.heartbeat().to_string()) {
                            return closed(None, session);
                        }
                    }
                    // Asked to connect again: the session is kept.
                    Some(7) => {
                        socket.close(4000);
                        return closed(None, session);
                    }
                    Some(9) => {
                        let resumable = payload["d"].as_bool().unwrap_or(false);
                        if !resumable {
                            session.forget();
                        }
                        let (low, high) = session.invalid_wait;
                        std::thread::sleep(between(low, high));
                        socket.close(if resumable { 4000 } else { 1000 });
                        return if resumable && session.resumable() {
                            Ended::Resume
                        } else {
                            Ended::Identify
                        };
                    }
                    Some(11) => acked = true,
                    _ => {}
                }
            }
        }
    }
}

/// The Gateway's address with the version and encoding Openbar speaks.
pub fn address(base: &str) -> String {
    let base = base.split('?').next().unwrap_or(base).trim_end_matches('/');
    format!("{base}/?v=10&encoding=json")
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::VecDeque;
    use std::sync::{Arc, Mutex};

    /// A socket that plays what Discord would say, and keeps what it was sent.
    #[derive(Clone, Default)]
    struct Script {
        frames: Arc<Mutex<VecDeque<Frame>>>,
        sent: Arc<Mutex<Vec<Value>>>,
        closed: Arc<Mutex<Option<u16>>>,
        /// Answer each heartbeat with an ACK.
        acks: bool,
    }

    impl Script {
        fn new(frames: Vec<Frame>, acks: bool) -> Script {
            Script {
                frames: Arc::new(Mutex::new(frames.into())),
                acks,
                ..Default::default()
            }
        }

        fn sent_ops(&self) -> Vec<u64> {
            self.sent
                .lock()
                .unwrap()
                .iter()
                .map(|v| v["op"].as_u64().unwrap())
                .collect()
        }
    }

    impl Socket for Script {
        fn send(&mut self, text: &str) -> bool {
            let payload: Value = serde_json::from_str(text).unwrap();
            if self.acks && payload["op"] == 1 {
                self.frames
                    .lock()
                    .unwrap()
                    .push_front(Frame::Text(json!({"op": 11}).to_string()));
            }
            self.sent.lock().unwrap().push(payload);
            true
        }
        fn recv(&mut self, wait: Duration) -> Frame {
            match self.frames.lock().unwrap().pop_front() {
                Some(frame) => frame,
                None => {
                    std::thread::sleep(wait.min(Duration::from_millis(5)));
                    Frame::Nothing
                }
            }
        }
        fn close(&mut self, code: u16) {
            *self.closed.lock().unwrap() = Some(code);
        }
    }

    fn text(value: Value) -> Frame {
        Frame::Text(value.to_string())
    }

    fn hello(ms: u64) -> Frame {
        text(json!({"op": 10, "d": {"heartbeat_interval": ms}}))
    }

    fn ready(seq: u64) -> Frame {
        text(json!({"op": 0, "s": seq, "t": "READY", "d": {
            "session_id": "abc", "resume_gateway_url": "wss://resume.example",
            "user": {"id": "42", "bot": true}, "application": {"id": "42"}}}))
    }

    fn fresh() -> Session {
        let mut session = Session::new("token");
        session.invalid_wait = (Duration::ZERO, Duration::ZERO);
        session
    }

    /// Runs a connection until it ends, or for `limit` at most.
    fn play(script: &Script, session: &mut Session, limit: Duration) -> (Ended, Vec<String>) {
        let mut socket = script.clone();
        let mut names = Vec::new();
        let started = Instant::now();
        let ended = run(
            &mut socket,
            session,
            &mut |name, _| names.push(name.to_owned()),
            &|| started.elapsed() < limit,
            &mut || {},
        );
        (ended, names)
    }

    #[test]
    fn hello_then_identify_then_events_with_their_sequence() {
        let script = Script::new(
            vec![
                hello(60_000),
                ready(1),
                text(json!({"op": 0, "s": 2, "t": "MESSAGE_CREATE", "d": {"id": "1"}})),
            ],
            true,
        );
        let mut session = fresh();
        let (ended, names) = play(&script, &mut session, Duration::from_millis(200));
        assert_eq!(ended, Ended::Stopped);
        assert_eq!(names, ["READY", "MESSAGE_CREATE"]);
        let sent = script.sent.lock().unwrap().clone();
        assert_eq!(sent[0]["op"], 2, "IDENTIFY first");
        assert_eq!(sent[0]["d"]["intents"], 37377);
        assert_eq!(sent[0]["d"]["token"], "token");
        assert_eq!(session.seq, Some(2));
        assert_eq!(session.session_id.as_deref(), Some("abc"));
        assert_eq!(session.resume_url.as_deref(), Some("wss://resume.example"));
        assert_eq!(session.user.as_deref(), Some("42"));
        assert!(session.resumable());
        // Stopped by the caller: closed with 1000, nothing to resume.
        assert_eq!(*script.closed.lock().unwrap(), Some(1000));
    }

    #[test]
    fn a_kept_session_resumes_with_its_sequence() {
        let script = Script::new(vec![hello(60_000)], true);
        let mut session = fresh();
        session.session_id = Some("abc".into());
        session.seq = Some(9);
        session.resume_url = Some("wss://resume.example".into());
        play(&script, &mut session, Duration::from_millis(50));
        let sent = script.sent.lock().unwrap().clone();
        assert_eq!(
            sent[0],
            json!({"op": 6, "d": {"token": "token", "session_id": "abc", "seq": 9}})
        );
    }

    #[test]
    fn it_beats_and_a_beat_without_its_ack_is_a_zombie() {
        // Acked beats go on.
        let script = Script::new(vec![hello(20)], true);
        let mut session = fresh();
        let (ended, _) = play(&script, &mut session, Duration::from_millis(150));
        assert_eq!(ended, Ended::Stopped);
        let beats = script.sent_ops().iter().filter(|op| **op == 1).count();
        assert!(beats >= 3, "beats: {beats}");
        // No ACK: closed (not with 1000, so the session can resume) and resumed.
        let script = Script::new(vec![hello(20), ready(1)], false);
        let mut session = fresh();
        let (ended, _) = play(&script, &mut session, Duration::from_secs(5));
        assert_eq!(ended, Ended::Resume);
        assert_eq!(*script.closed.lock().unwrap(), Some(4000));
        assert_eq!(
            script.sent_ops().iter().filter(|op| **op == 1).count(),
            1,
            "one beat, then the zombie is let go"
        );
    }

    #[test]
    fn discord_asking_for_a_beat_gets_one_at_once() {
        let script = Script::new(vec![hello(60_000), text(json!({"op": 1}))], true);
        let mut session = fresh();
        session.seq = Some(4);
        play(&script, &mut session, Duration::from_millis(50));
        let sent = script.sent.lock().unwrap().clone();
        assert!(sent.contains(&json!({"op": 1, "d": 4})), "{sent:?}");
    }

    #[test]
    fn reconnect_and_invalid_session_say_how_to_come_back() {
        // op 7: connect again, resume.
        let script = Script::new(vec![hello(60_000), ready(1), text(json!({"op": 7}))], true);
        let mut session = fresh();
        let (ended, _) = play(&script, &mut session, Duration::from_secs(5));
        assert_eq!(ended, Ended::Resume);
        assert_eq!(*script.closed.lock().unwrap(), Some(4000));
        // op 9, resumable.
        let script = Script::new(
            vec![hello(60_000), ready(1), text(json!({"op": 9, "d": true}))],
            true,
        );
        let mut session = fresh();
        assert_eq!(
            play(&script, &mut session, Duration::from_secs(5)).0,
            Ended::Resume
        );
        // op 9, not: the session is forgotten.
        let script = Script::new(
            vec![hello(60_000), ready(1), text(json!({"op": 9, "d": false}))],
            true,
        );
        let mut session = fresh();
        assert_eq!(
            play(&script, &mut session, Duration::from_secs(5)).0,
            Ended::Identify
        );
        assert!(!session.resumable());
    }

    #[test]
    fn close_codes_tell_what_to_do() {
        let ending = |code: Option<u16>, resumable: bool| {
            let script = Script::new(vec![hello(60_000), Frame::Closed(code)], true);
            let mut session = fresh();
            if resumable {
                session.session_id = Some("abc".into());
                session.seq = Some(3);
                session.resume_url = Some("wss://r".into());
            }
            play(&script, &mut session, Duration::from_secs(5)).0
        };
        assert_eq!(ending(Some(4004), true), Ended::Fatal(Fatal::Unauthorized));
        assert_eq!(ending(Some(4014), false), Ended::Fatal(Fatal::IntentOff));
        assert_eq!(ending(Some(4009), true), Ended::Identify);
        assert_eq!(ending(Some(4000), true), Ended::Resume);
        assert_eq!(ending(None, true), Ended::Resume);
        assert_eq!(ending(None, false), Ended::Identify);
        // Before HELLO, a dropped connection is waited on.
        let script = Script::new(vec![Frame::Closed(None)], true);
        let mut session = fresh();
        assert_eq!(
            play(&script, &mut session, Duration::from_secs(5)).0,
            Ended::Dropped
        );
        // And 4004 before HELLO still says the token is gone.
        let script = Script::new(vec![Frame::Closed(Some(4004))], true);
        assert_eq!(
            play(&script, &mut session, Duration::from_secs(5)).0,
            Ended::Fatal(Fatal::Unauthorized)
        );
    }

    #[test]
    fn the_address_says_the_version() {
        assert_eq!(
            address("wss://gateway.discord.gg"),
            "wss://gateway.discord.gg/?v=10&encoding=json"
        );
        assert_eq!(
            address("wss://gateway-us-east1-b.discord.gg/"),
            "wss://gateway-us-east1-b.discord.gg/?v=10&encoding=json"
        );
        assert_eq!(
            address("ws://127.0.0.1:9/?v=9"),
            "ws://127.0.0.1:9/?v=10&encoding=json"
        );
    }
}
