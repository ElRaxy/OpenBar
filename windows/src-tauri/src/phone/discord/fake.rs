// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! A stand-in Discord for tests (#497): enough of its REST API and its
//! Gateway to run the bridge over the transport, and what it was asked.

use std::collections::{HashMap, HashSet, VecDeque};
use std::sync::atomic::{AtomicI64, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use serde_json::{Value, json};

use super::gateway::{Dial, Frame, Socket};
use super::rest::{Answer, Net};

pub const BOT: i64 = 1311111111111110999;
pub const APP: &str = "1311111111111110999";
pub const GUILD: i64 = 1311111111111111000;
/// A server's text channel, where the bot is linked.
pub const CHAT: i64 = 1311111111111111100;
pub const PERSON: i64 = 1311111111111111050;
pub const TOKEN: &str = "MTMxMTExMTExMTExMTExMDk5OQ.GaBcD.abcdefghijklmnopqrstuvwxyz0123456789AB";
pub const API: &str = "https://discord.test/api/v10";
pub const GATEWAY: &str = "wss://gateway.test";
pub const PICTURE: &[u8] = b"\xff\xd8\xff\xe0 picture";

/// A request Discord was sent: its JSON (a form's `payload_json`) and its files' names.
#[derive(Clone, Debug)]
pub struct Request {
    pub verb: String,
    pub path: String,
    pub json: Value,
    pub files: Vec<String>,
    /// What Discord answered.
    pub answer: Value,
}

impl Request {
    /// The id of the message (or thread) Discord made.
    pub fn made(&self) -> i64 {
        self.answer["id"]
            .as_str()
            .and_then(|id| id.parse().ok())
            .unwrap_or(0)
    }

    pub fn content(&self) -> &str {
        self.json["content"].as_str().unwrap_or("")
    }

    /// Its buttons' labels and data, row after row.
    pub fn buttons(&self) -> Vec<(String, String)> {
        self.json["components"]
            .as_array()
            .into_iter()
            .flatten()
            .flat_map(|row| row["components"].as_array().cloned().unwrap_or_default())
            .map(|b| {
                (
                    b["label"].as_str().unwrap_or("").to_owned(),
                    b["custom_id"].as_str().unwrap_or("").to_owned(),
                )
            })
            .collect()
    }
}

/// What passes between a test and the Gateway's connection.
#[derive(Default)]
struct Pipe {
    frames: Mutex<VecDeque<Frame>>,
    sent: Mutex<Vec<Value>>,
}

pub struct FakeDiscord {
    pub requests: Mutex<Vec<Request>>,
    next: AtomicI64,
    seq: AtomicU64,
    pub channels: Mutex<HashMap<i64, Value>>,
    /// Channels (threads) deleted.
    pub gone: Mutex<HashSet<i64>>,
    /// Threads archived: edits in them are refused until they open again.
    pub archived: Mutex<HashSet<i64>>,
    /// Private threads can't be made (no permission).
    pub no_private: Mutex<bool>,
    /// How long Discord takes to take a tap's or a command's answer.
    pub slow_callbacks: Mutex<Duration>,
    pub commands: Mutex<Value>,
    /// What a channel's history gives.
    pub history: Mutex<Vec<Value>>,
    /// The next connections close with this code once identified.
    pub refuse_identify: Mutex<Option<u16>>,
    pipe: Mutex<Option<Arc<Pipe>>>,
    pub dials: AtomicUsize,
    pub identifies: AtomicUsize,
    pub resumes: AtomicUsize,
    /// Connections Openbar closed.
    pub closed: AtomicUsize,
    /// What a file on the CDN holds, by its address; a picture otherwise.
    pub cdn: Mutex<HashMap<String, Vec<u8>>>,
}

impl Default for FakeDiscord {
    fn default() -> Self {
        let chat = json!({"id": CHAT.to_string(), "type": 0, "guild_id": GUILD.to_string(), "name": "openbar"});
        FakeDiscord {
            requests: Mutex::new(Vec::new()),
            next: AtomicI64::new(1_400_000_000_000_000_000),
            seq: AtomicU64::new(0),
            channels: Mutex::new(HashMap::from([(CHAT, chat)])),
            gone: Mutex::new(HashSet::new()),
            archived: Mutex::new(HashSet::new()),
            no_private: Mutex::new(false),
            slow_callbacks: Mutex::new(Duration::ZERO),
            commands: Mutex::new(json!([])),
            history: Mutex::new(Vec::new()),
            refuse_identify: Mutex::new(None),
            pipe: Mutex::new(None),
            dials: AtomicUsize::new(0),
            identifies: AtomicUsize::new(0),
            resumes: AtomicUsize::new(0),
            closed: AtomicUsize::new(0),
            cdn: Mutex::new(HashMap::new()),
        }
    }
}

fn answer(status: u16, body: Value) -> Option<Answer> {
    Some(Answer {
        status,
        headers: Vec::new(),
        body: if body.is_null() {
            Vec::new()
        } else {
            body.to_string().into_bytes()
        },
    })
}

/// A form's `payload_json` and its files' names.
fn parse_form(kind: &str, body: &[u8]) -> (Value, Vec<String>) {
    let Some(boundary) = kind.split("boundary=").nth(1) else {
        return (Value::Null, Vec::new());
    };
    let text = String::from_utf8_lossy(body);
    let mut payload = Value::Null;
    let mut files = Vec::new();
    for part in text.split(&format!("--{boundary}")) {
        let Some((head, content)) = part.split_once("\r\n\r\n") else {
            continue;
        };
        if head.contains("name=\"payload_json\"") {
            payload = serde_json::from_str(content.trim_end_matches("\r\n")).unwrap_or(Value::Null);
        } else if let Some(name) = head
            .split("filename=\"")
            .nth(1)
            .and_then(|rest| rest.split('"').next())
        {
            files.push(name.to_owned());
        }
    }
    (payload, files)
}

impl FakeDiscord {
    pub fn new() -> Arc<FakeDiscord> {
        Arc::new(FakeDiscord::default())
    }

    pub fn id(&self) -> i64 {
        self.next.fetch_add(1, Ordering::Relaxed)
    }

    /// A dispatch over the Gateway, as Discord sends it.
    pub fn dispatch(&self, name: &str, d: Value) {
        let seq = self.seq.fetch_add(1, Ordering::Relaxed) + 1;
        if let Some(pipe) = self.pipe.lock().unwrap().as_ref() {
            pipe.frames.lock().unwrap().push_back(Frame::Text(
                json!({"op": 0, "s": seq, "t": name, "d": d}).to_string(),
            ));
        }
    }

    /// The connection drops, as the network would.
    pub fn drop_connection(&self) {
        if let Some(pipe) = self.pipe.lock().unwrap().as_ref() {
            pipe.frames.lock().unwrap().push_back(Frame::Closed(None));
        }
    }

    /// The session is over (op 9, not resumable).
    pub fn invalidate_session(&self) {
        if let Some(pipe) = self.pipe.lock().unwrap().as_ref() {
            pipe.frames
                .lock()
                .unwrap()
                .push_back(Frame::Text(json!({"op": 9, "d": false}).to_string()));
        }
    }

    /// What the Gateway was sent on the current connection.
    pub fn gateway_sent(&self) -> Vec<Value> {
        self.pipe
            .lock()
            .unwrap()
            .as_ref()
            .map(|p| p.sent.lock().unwrap().clone())
            .unwrap_or_default()
    }

    /// The person writes in a channel (or a thread).
    pub fn message(&self, channel: i64, content: &str) -> Value {
        json!({"id": self.id().to_string(), "channel_id": channel.to_string(),
               "guild_id": GUILD.to_string(), "type": 0, "content": content,
               "author": {"id": PERSON.to_string(), "username": "dawid", "global_name": "Dawid"},
               "attachments": []})
    }

    /// Pictures from the person, as one message.
    pub fn pictures(&self, channel: i64, content: &str, count: usize) -> Value {
        let mut message = self.message(channel, content);
        message["attachments"] = Value::Array(
            (0..count)
                .map(|i| {
                    json!({"id": self.id().to_string(), "filename": format!("p{i}.png"),
                       "content_type": "image/png", "size": PICTURE.len(), "width": 10, "height": 10,
                       "url": format!("https://cdn.discordapp.com/attachments/{channel}/{i}/p{i}.png")})
                })
                .collect(),
        );
        message
    }

    /// A voice message from the person: no words, one Ogg file, its length
    /// and waveform, and the voice message flag (1 << 13).
    pub fn voice(&self, channel: i64, sound: &[u8], seconds: f64) -> Value {
        let mut message = self.message(channel, "");
        let id = self.id();
        let url =
            format!("https://cdn.discordapp.com/attachments/{channel}/{id}/voice-message.ogg");
        self.cdn.lock().unwrap().insert(url.clone(), sound.to_vec());
        message["flags"] = json!(8192);
        message["attachments"] = json!([{"id": id.to_string(), "filename": "voice-message.ogg",
            "content_type": "audio/ogg", "size": sound.len(), "url": url,
            "duration_secs": seconds, "waveform": "AAAA"}]);
        message
    }

    /// The person taps a button of a message.
    pub fn tap(&self, channel: i64, message: i64, data: &str) -> Value {
        json!({"id": self.id().to_string(), "application_id": APP, "type": 3,
               "token": format!("tap-{}", self.id()), "channel_id": channel.to_string(),
               "guild_id": GUILD.to_string(),
               "member": {"user": {"id": PERSON.to_string(), "username": "dawid"}},
               "message": {"id": message.to_string(), "channel_id": channel.to_string()},
               "data": {"custom_id": data, "component_type": 2}})
    }

    /// The person uses a slash command in a channel.
    pub fn command(&self, channel: i64, name: &str) -> Value {
        json!({"id": self.id().to_string(), "application_id": APP, "type": 2,
               "token": format!("command-{}", self.id()), "channel_id": channel.to_string(),
               "guild_id": GUILD.to_string(),
               "member": {"user": {"id": PERSON.to_string(), "username": "dawid"}},
               "data": {"name": name, "type": 1}})
    }

    pub fn requests(&self, verb: &str, path: &str) -> Vec<Request> {
        self.requests
            .lock()
            .unwrap()
            .iter()
            .filter(|r| r.verb == verb && r.path.starts_with(path))
            .cloned()
            .collect()
    }

    /// Messages posted in a channel, in order.
    pub fn posted(&self, channel: i64) -> Vec<Request> {
        self.requests("POST", &format!("/channels/{channel}/messages"))
    }

    /// The threads made, by id.
    pub fn threads(&self) -> Vec<i64> {
        let mut threads: Vec<i64> = self
            .channels
            .lock()
            .unwrap()
            .values()
            .filter(|c| c["parent_id"].as_str().and_then(|p| p.parse::<i64>().ok()) == Some(CHAT))
            .filter_map(|c| c["id"].as_str()?.parse().ok())
            .collect();
        threads.sort();
        threads
    }

    fn rest(&self, verb: &str, path: &str, json: &Value) -> Option<Answer> {
        let path = path.split('?').next().unwrap_or(path);
        let parts: Vec<&str> = path.split('/').filter(|s| !s.is_empty()).collect();
        let number = |text: &str| text.parse::<i64>().unwrap_or(0);
        let gone = |id: &str| self.gone.lock().unwrap().contains(&number(id));
        let unknown = || answer(404, json!({"code": 10003, "message": "Unknown Channel"}));
        match (verb, parts.as_slice()) {
            ("GET", ["users", "@me"]) => answer(
                200,
                json!({"id": BOT.to_string(), "username": "openbar", "global_name": "Openbar", "bot": true}),
            ),
            ("GET", ["oauth2", "applications", "@me"]) => answer(200, json!({"id": APP})),
            ("GET", ["gateway", "bot"]) => answer(
                200,
                json!({"url": GATEWAY, "session_start_limit": {"total": 1000, "remaining": 999, "reset_after": 0, "max_concurrency": 1}}),
            ),
            ("GET", ["guilds", _]) => answer(
                200,
                json!({"id": GUILD.to_string(), "approximate_member_count": 2}),
            ),
            ("GET", ["channels", id, "messages"]) => answer(
                200,
                Value::Array(
                    self.history
                        .lock()
                        .unwrap()
                        .iter()
                        .filter(|m| m["channel_id"] == *id)
                        .cloned()
                        .collect(),
                ),
            ),
            ("GET", ["channels", id]) if !gone(id) => {
                match self.channels.lock().unwrap().get(&number(id)) {
                    Some(channel) => answer(200, channel.clone()),
                    None => unknown(),
                }
            }
            ("POST", ["channels", id, "messages"]) if !gone(id) => {
                let message = json!({"id": self.id().to_string(), "channel_id": id,
                       "guild_id": GUILD.to_string(), "type": 0,
                       "author": {"id": BOT.to_string(), "username": "openbar", "bot": true},
                       "content": json["content"], "nonce": json["nonce"]});
                // Discord tells the Gateway of the bot's own message too.
                self.dispatch("MESSAGE_CREATE", message.clone());
                answer(200, message)
            }
            ("PATCH", ["channels", id, "messages", _])
                if self.archived.lock().unwrap().contains(&number(id)) =>
            {
                answer(400, json!({"code": 50083, "message": "Thread is archived"}))
            }
            ("PATCH", ["channels", id, "messages", message]) if !gone(id) => {
                answer(200, json!({"id": message, "channel_id": id}))
            }
            ("DELETE", ["channels", id, "messages", _]) if !gone(id) => answer(204, Value::Null),
            ("PUT", ["channels", id, "messages", _, "reactions", _, "@me"]) if !gone(id) => {
                answer(204, Value::Null)
            }
            ("POST", ["channels", id, "typing"]) if !gone(id) => answer(204, Value::Null),
            ("POST", ["channels", id, "threads"]) if !gone(id) => {
                if *self.no_private.lock().unwrap() && json["type"] == 12 {
                    return answer(
                        403,
                        json!({"code": 50013, "message": "Missing Permissions"}),
                    );
                }
                let thread = self.id();
                let made = json!({"id": thread.to_string(), "type": json["type"], "parent_id": id,
                                  "guild_id": GUILD.to_string(), "name": json["name"]});
                self.channels.lock().unwrap().insert(thread, made.clone());
                answer(201, made)
            }
            ("PATCH", ["channels", id]) if !gone(id) => {
                if json["archived"] == false {
                    self.archived.lock().unwrap().remove(&number(id));
                }
                answer(200, json!({"id": id, "name": json["name"]}))
            }
            ("PUT", ["channels", id, "thread-members", _]) if !gone(id) => answer(204, Value::Null),
            ("POST", ["interactions", _, _, "callback"]) => {
                std::thread::sleep(*self.slow_callbacks.lock().unwrap());
                answer(204, Value::Null)
            }
            ("POST", ["webhooks", _, _]) => answer(200, json!({"id": self.id().to_string()})),
            ("PATCH", ["webhooks", _, _, "messages", _]) => {
                answer(200, json!({"id": self.id().to_string()}))
            }
            ("DELETE", ["webhooks", ..]) => answer(204, Value::Null),
            ("GET", ["applications", _, "commands"]) => {
                answer(200, self.commands.lock().unwrap().clone())
            }
            ("PUT", ["applications", _, "commands"]) => {
                *self.commands.lock().unwrap() = json.clone();
                answer(200, json.clone())
            }
            (_, ["channels", ..]) => unknown(),
            _ => answer(404, json!({"code": 0, "message": "404: Not Found"})),
        }
    }
}

impl Net for FakeDiscord {
    fn send(
        &self,
        verb: &str,
        url: &str,
        _: &[(&str, &str)],
        kind: Option<&str>,
        body: &[u8],
        _: Duration,
    ) -> Option<Answer> {
        let Some(path) = url.strip_prefix(API) else {
            // A file from the CDN.
            self.requests.lock().unwrap().push(Request {
                verb: verb.into(),
                path: url.into(),
                json: Value::Null,
                files: Vec::new(),
                answer: Value::Null,
            });
            let body = self.cdn.lock().unwrap().get(url).cloned();
            return Some(Answer {
                status: 200,
                headers: Vec::new(),
                body: body.unwrap_or_else(|| PICTURE.to_vec()),
            });
        };
        let (json, files) = match kind {
            Some(kind) if kind.starts_with("multipart/") => parse_form(kind, body),
            Some(_) => (
                serde_json::from_slice(body).unwrap_or(Value::Null),
                Vec::new(),
            ),
            None => (Value::Null, Vec::new()),
        };
        let answer = self.rest(verb, path, &json);
        self.requests.lock().unwrap().push(Request {
            verb: verb.into(),
            path: path.into(),
            json,
            files,
            answer: answer
                .as_ref()
                .and_then(|a| serde_json::from_slice(&a.body).ok())
                .unwrap_or(Value::Null),
        });
        answer
    }
}

/// The Gateway's side of one connection.
struct FakeSocket {
    pipe: Arc<Pipe>,
    refuse: Option<u16>,
    discord: Arc<FakeDiscord>,
}

impl Socket for FakeSocket {
    fn send(&mut self, text: &str) -> bool {
        let payload: Value = serde_json::from_str(text).unwrap_or(Value::Null);
        self.pipe.sent.lock().unwrap().push(payload.clone());
        let reply = |frame: Value| {
            self.pipe
                .frames
                .lock()
                .unwrap()
                .push_back(Frame::Text(frame.to_string()))
        };
        match payload["op"].as_u64() {
            Some(1) => reply(json!({"op": 11})),
            Some(2) => {
                self.discord.identifies.fetch_add(1, Ordering::Relaxed);
                if let Some(code) = self.refuse {
                    self.pipe
                        .frames
                        .lock()
                        .unwrap()
                        .push_back(Frame::Closed(Some(code)));
                    return true;
                }
                let seq = self.discord.seq.fetch_add(1, Ordering::Relaxed) + 1;
                reply(json!({"op": 0, "s": seq, "t": "READY", "d": {
                    "session_id": "session", "resume_gateway_url": "wss://resume.test",
                    "user": {"id": BOT.to_string(), "username": "openbar", "bot": true},
                    "application": {"id": APP}, "guilds": [{"id": GUILD.to_string(), "unavailable": true}]}}));
                let channels: Vec<Value> = self
                    .discord
                    .channels
                    .lock()
                    .unwrap()
                    .values()
                    .cloned()
                    .collect();
                let seq = self.discord.seq.fetch_add(1, Ordering::Relaxed) + 1;
                reply(json!({"op": 0, "s": seq, "t": "GUILD_CREATE", "d": {
                    "id": GUILD.to_string(), "member_count": 2, "channels": channels, "threads": []}}));
            }
            Some(6) => {
                self.discord.resumes.fetch_add(1, Ordering::Relaxed);
                let seq = self.discord.seq.fetch_add(1, Ordering::Relaxed) + 1;
                reply(json!({"op": 0, "s": seq, "t": "RESUMED", "d": {}}));
            }
            _ => {}
        }
        true
    }

    fn recv(&mut self, wait: Duration) -> Frame {
        let deadline = std::time::Instant::now() + wait;
        loop {
            if let Some(frame) = self.pipe.frames.lock().unwrap().pop_front() {
                return frame;
            }
            if std::time::Instant::now() >= deadline {
                return Frame::Nothing;
            }
            std::thread::sleep(Duration::from_millis(5));
        }
    }

    fn close(&mut self, _: u16) {
        self.discord.closed.fetch_add(1, Ordering::Relaxed);
    }
}

/// Dials the stand-in Gateway: a new connection says HELLO.
pub struct FakeGateway(pub Arc<FakeDiscord>);

impl Dial for FakeGateway {
    fn dial(&self, _: &str) -> Option<Box<dyn Socket>> {
        let discord = self.0.clone();
        discord.dials.fetch_add(1, Ordering::Relaxed);
        let pipe = Arc::new(Pipe::default());
        pipe.frames.lock().unwrap().push_back(Frame::Text(
            json!({"op": 10, "d": {"heartbeat_interval": 45_000}}).to_string(),
        ));
        *discord.pipe.lock().unwrap() = Some(pipe.clone());
        let refuse = *discord.refuse_identify.lock().unwrap();
        Some(Box::new(FakeSocket {
            pipe,
            refuse,
            discord,
        }))
    }
}

/// The transport's way to this stand-in.
pub fn api(discord: &Arc<FakeDiscord>) -> super::Discord {
    super::Discord::with(
        discord.clone(),
        Arc::new(FakeGateway(discord.clone())),
        API,
        Some(GATEWAY),
    )
}
