// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! Discord's REST API (v10) for the bot (#497): its token and its agent on
//! every call, its rate limits kept by route (a short wait waited out, a
//! long one handed back so the bridge tries again on its next round), its
//! errors as the bridge's failures, and a permission it lacks remembered a
//! while, so Openbar doesn't keep asking (Discord bans a computer that
//! makes too many refused calls). The network is behind `Net`.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use serde_json::Value;

use super::super::bridge::{Failure, Upload};
use super::dialect::{self, Scope};

/// Discord's own API, unless a development build points elsewhere.
pub const DEFAULT_API: &str = "https://discord.com/api/v10";
/// How long a call may take; one with files takes longer on a slow line.
pub const STEP: Duration = Duration::from_secs(20);
pub const FILE_TIME: Duration = Duration::from_secs(90);
/// The files people send are fetched up to this size.
pub const DOWNLOAD_LIMIT: usize = 20 * 1024 * 1024;
/// A permission the bot lacks isn't asked again for this long.
const DENIED_FOR: Duration = Duration::from_secs(60);
const JSON: &str = "application/json";

/// What came back.
pub struct Answer {
    pub status: u16,
    /// Names in lower case.
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl Answer {
    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers
            .iter()
            .find(|(n, _)| n.eq_ignore_ascii_case(name))
            .map(|(_, v)| v.as_str())
    }
}

pub trait Net: Send + Sync {
    /// Sends `body` as `kind` (none for a GET or a DELETE): what came back,
    /// or none when nothing did within `timeout`.
    fn send(
        &self,
        verb: &str,
        url: &str,
        headers: &[(&str, &str)],
        kind: Option<&str>,
        body: &[u8],
        timeout: Duration,
    ) -> Option<Answer>;
}

/// The network, through `http.rs`.
#[cfg(any(windows, target_os = "linux"))]
pub struct Live;

#[cfg(any(windows, target_os = "linux"))]
impl Net for Live {
    fn send(
        &self,
        verb: &str,
        url: &str,
        headers: &[(&str, &str)],
        kind: Option<&str>,
        body: &[u8],
        timeout: Duration,
    ) -> Option<Answer> {
        let reply = super::super::http::send_with(verb, url, headers, kind, body, timeout)?;
        Some(Answer {
            status: reply.status,
            headers: reply.headers,
            body: reply.body,
        })
    }
}

/// Discord's own: the bot's agent, as it asks bots to name themselves.
fn agent() -> String {
    format!(
        "DiscordBot (https://openbar.run, {})",
        env!("CARGO_PKG_VERSION")
    )
}

/// A route's rate-limit key: its verb and path with ids left out, but the
/// major one (a channel's, a guild's, a webhook's), which has limits of its own.
pub fn route(verb: &str, path: &str) -> String {
    let path = path.split('?').next().unwrap_or(path);
    let mut out = vec![verb.to_owned()];
    let segments: Vec<&str> = path.split('/').filter(|s| !s.is_empty()).collect();
    for (index, segment) in segments.iter().enumerate() {
        let previous = index.checked_sub(1).map(|i| segments[i]);
        // A webhook's token is part of its major id; an interaction's isn't.
        let major = matches!(previous, Some("channels" | "guilds" | "webhooks"));
        let id = segment.bytes().all(|b| b.is_ascii_digit());
        let interaction = index.checked_sub(2).map(|i| segments[i]) == Some("interactions");
        out.push(if previous == Some("reactions") {
            ":emoji".to_owned()
        } else if (id && !major) || interaction {
            ":id".to_owned()
        } else {
            (*segment).to_owned()
        });
    }
    out.join("/")
}

#[derive(Default)]
struct Limits {
    /// The bucket Discord named for each route.
    buckets: HashMap<String, String>,
    /// Each bucket's calls left and when it fills again.
    left: HashMap<String, (u64, Instant)>,
    /// No call at all until then.
    global: Option<Instant>,
    /// A route refused for a permission, and how, until when.
    denied: HashMap<String, (Instant, Failure)>,
    /// The token was refused: every call is.
    revoked: bool,
}

pub struct Rest {
    net: Arc<dyn Net>,
    base: String,
    token: String,
    limits: Mutex<Limits>,
}

/// A multipart/form-data body: `payload_json`, then the files.
fn multipart(boundary: &str, payload: &Value, files: &[Upload]) -> Vec<u8> {
    let plain = |text: &str| -> String {
        text.chars()
            .map(|c| {
                if matches!(c, '"' | '\\' | '\r' | '\n') {
                    '_'
                } else {
                    c
                }
            })
            .collect()
    };
    let mut body = format!(
        "--{boundary}\r\nContent-Disposition: form-data; name=\"payload_json\"\r\nContent-Type: application/json\r\n\r\n{payload}\r\n"
    )
    .into_bytes();
    for file in files {
        body.extend_from_slice(
            format!(
                "--{boundary}\r\nContent-Disposition: form-data; name=\"{}\"; filename=\"{}\"\r\nContent-Type: {}\r\n\r\n",
                plain(&file.field),
                plain(&file.name),
                plain(&file.mime)
            )
            .as_bytes(),
        );
        body.extend_from_slice(&file.data);
        body.extend_from_slice(b"\r\n");
    }
    body.extend_from_slice(format!("--{boundary}--\r\n").as_bytes());
    body
}

impl Rest {
    pub fn new(net: Arc<dyn Net>, base: &str, token: &str) -> Rest {
        Rest {
            net,
            base: base.trim_end_matches('/').to_owned(),
            token: token.to_owned(),
            limits: Mutex::new(Limits::default()),
        }
    }

    /// The key a refusal for a permission is kept by: the route and its
    /// channel, and what kind of thing it makes (a private thread may be
    /// refused where a public one isn't).
    fn denied_key(verb: &str, path: &str, json: Option<&Value>) -> String {
        match json.and_then(|j| j["type"].as_u64()) {
            Some(kind) => format!("{}#{kind}", route(verb, path)),
            None => route(verb, path),
        }
    }

    /// Waits for the route's bucket, a short wait at most: a longer one
    /// fails the call as the network would, for the bridge's next round.
    fn wait_turn(&self, key: &str, denied: &str) -> Result<(), Failure> {
        let wait = {
            let mut limits = self.limits.lock().unwrap();
            if limits.revoked {
                return Err(Failure::Unauthorized);
            }
            let now = Instant::now();
            if let Some((until, failure)) = limits.denied.get(denied) {
                if *until > now {
                    return Err(failure.clone());
                }
                limits.denied.remove(denied);
            }
            let global = limits.global.map(|g| g.saturating_duration_since(now));
            let bucket = limits
                .buckets
                .get(key)
                .and_then(|b| limits.left.get(&format!("{b}\u{1}{key}")))
                .filter(|(left, _)| *left == 0)
                .map(|(_, reset)| reset.saturating_duration_since(now));
            global.into_iter().chain(bucket).max().unwrap_or_default()
        };
        if wait.as_secs_f64() > dialect::LONGEST_WAIT {
            return Err(Failure::Network);
        }
        if !wait.is_zero() {
            std::thread::sleep(wait);
        }
        Ok(())
    }

    /// Keeps what Discord said of its limits.
    fn learn(&self, key: &str, answer: &Answer) {
        let mut limits = self.limits.lock().unwrap();
        let now = Instant::now();
        if let Some(bucket) = answer.header("x-ratelimit-bucket") {
            limits.buckets.insert(key.to_owned(), bucket.to_owned());
            let left = answer
                .header("x-ratelimit-remaining")
                .and_then(|v| v.trim().parse::<u64>().ok());
            let reset = answer
                .header("x-ratelimit-reset-after")
                .and_then(|v| v.trim().parse::<f64>().ok());
            if let (Some(left), Some(reset)) = (left, reset) {
                limits.left.insert(
                    format!("{bucket}\u{1}{key}"),
                    (
                        left,
                        now + Duration::from_secs_f64(reset.clamp(0.0, 3600.0)),
                    ),
                );
            }
        }
        if answer.status == 429 {
            let json: Value = serde_json::from_slice(&answer.body).unwrap_or(Value::Null);
            let wait = Duration::from_secs_f64(
                dialect::retry_after(&json, answer.header("retry-after")).clamp(0.0, 3600.0),
            );
            if json["global"].as_bool() == Some(true)
                || answer.header("x-ratelimit-global").is_some()
            {
                limits.global = Some(now + wait);
            } else {
                let bucket = limits
                    .buckets
                    .get(key)
                    .cloned()
                    .unwrap_or_else(|| key.to_owned());
                limits.buckets.insert(key.to_owned(), bucket.clone());
                limits
                    .left
                    .insert(format!("{bucket}\u{1}{key}"), (0, now + wait));
            }
        }
        // Old buckets go now and then (each interaction's token is a route).
        if limits.left.len() > 2000 {
            limits.left.retain(|_, (_, reset)| *reset > now);
        }
        if limits.buckets.len() > 2000 {
            limits.buckets.clear();
        }
    }

    /// What an answer means: its JSON, or the bridge's failure.
    fn read(
        &self,
        verb: &str,
        path: &str,
        denied: String,
        answer: Answer,
        scope: Scope,
    ) -> Result<Value, Failure> {
        let key = route(verb, path);
        self.learn(&key, &answer);
        if (200..300).contains(&answer.status) {
            return Ok(serde_json::from_slice(&answer.body).unwrap_or(Value::Null));
        }
        let json: Value = serde_json::from_slice(&answer.body).unwrap_or(Value::Null);
        let failure =
            match dialect::failure(answer.status, &json, scope, answer.header("retry-after")) {
                // An interaction's token is its own: a refused one says nothing
                // of the bot's (which would read as revoked).
                Failure::Unauthorized
                    if path.starts_with("/webhooks/") || path.starts_with("/interactions/") =>
                {
                    Failure::Refused(dialect::QUERY_OLD.into())
                }
                failure => failure,
            };
        let mut limits = self.limits.lock().unwrap();
        match &failure {
            Failure::Unauthorized => limits.revoked = true,
            Failure::Problem(_) => {
                limits.denied.insert(
                    denied.clone(),
                    (Instant::now() + DENIED_FOR, failure.clone()),
                );
            }
            Failure::Refused(words)
                if json["code"].as_u64() == Some(50001)
                    && (words == dialect::CHAT_GONE || words == dialect::THREAD_GONE) =>
            {
                limits.denied.insert(
                    denied.clone(),
                    (Instant::now() + DENIED_FOR, failure.clone()),
                );
            }
            _ => {}
        }
        Err(failure)
    }

    fn headers(&self) -> (String, String) {
        (format!("Bot {}", self.token), agent())
    }

    /// A call with a JSON body or none.
    pub fn call(
        &self,
        verb: &str,
        path: &str,
        json: Option<&Value>,
        scope: Scope,
    ) -> Result<Value, Failure> {
        let key = route(verb, path);
        let denied = Self::denied_key(verb, path, json);
        self.wait_turn(&key, &denied)?;
        let (authorization, agent) = self.headers();
        let headers = [
            ("Authorization", authorization.as_str()),
            ("User-Agent", agent.as_str()),
        ];
        let body = json.map(Value::to_string);
        let answer = self
            .net
            .send(
                verb,
                &format!("{}{path}", self.base),
                &headers,
                body.as_ref().map(|_| JSON),
                body.as_deref().unwrap_or("").as_bytes(),
                STEP,
            )
            .ok_or(Failure::Network)?;
        self.read(verb, path, denied, answer, scope)
    }

    /// A message with files, as multipart/form-data.
    pub fn upload(
        &self,
        path: &str,
        payload: &Value,
        files: &[Upload],
        scope: Scope,
    ) -> Result<Value, Failure> {
        let key = route("POST", path);
        // Files refused (Attach Files) say nothing of words in the same place.
        let denied = format!("{key}#files");
        self.wait_turn(&key, &denied)?;
        // Random, so no picture's bytes can end a part early.
        let boundary: String = super::super::messages::random_bytes(16)
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        let boundary = format!("openbar-{boundary}");
        let (authorization, agent) = self.headers();
        let headers = [
            ("Authorization", authorization.as_str()),
            ("User-Agent", agent.as_str()),
        ];
        let answer = self
            .net
            .send(
                "POST",
                &format!("{}{path}", self.base),
                &headers,
                Some(&format!("multipart/form-data; boundary={boundary}")),
                &multipart(&boundary, payload, files),
                FILE_TIME,
            )
            .ok_or(Failure::Network)?;
        self.read("POST", path, denied, answer, scope)
    }

    /// A file someone sent, from Discord's CDN, without the bot's token.
    pub fn fetch(&self, url: &str) -> Result<Vec<u8>, Failure> {
        let agent = agent();
        let answer = self
            .net
            .send(
                "GET",
                url,
                &[("User-Agent", agent.as_str())],
                None,
                &[],
                FILE_TIME,
            )
            .ok_or(Failure::Network)?;
        match answer.status {
            200..=299 if answer.body.len() <= DOWNLOAD_LIMIT => Ok(answer.body),
            200..=299 => Err(Failure::Refused(dialect::TOO_BIG.into())),
            429 => Err(Failure::TooMany(5)),
            400..=499 => Err(Failure::Refused(dialect::MESSAGE_GONE.into())),
            _ => Err(Failure::Network),
        }
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;
    use serde_json::json;
    use std::collections::VecDeque;

    /// A request a fake network was sent.
    #[derive(Clone, Debug)]
    pub struct Sent {
        pub verb: String,
        pub url: String,
        pub headers: Vec<(String, String)>,
        pub kind: Option<String>,
        pub body: Vec<u8>,
    }

    /// Plays the answers it was given, in order, and keeps what it was sent.
    #[derive(Default)]
    pub struct Scripted {
        pub answers: Mutex<VecDeque<Option<Answer>>>,
        pub sent: Mutex<Vec<Sent>>,
    }

    pub fn answer(status: u16, headers: &[(&str, &str)], body: Value) -> Option<Answer> {
        Some(Answer {
            status,
            headers: headers
                .iter()
                .map(|(n, v)| (n.to_ascii_lowercase(), (*v).to_owned()))
                .collect(),
            body: if body.is_null() {
                Vec::new()
            } else {
                body.to_string().into_bytes()
            },
        })
    }

    impl Net for Scripted {
        fn send(
            &self,
            verb: &str,
            url: &str,
            headers: &[(&str, &str)],
            kind: Option<&str>,
            body: &[u8],
            _: Duration,
        ) -> Option<Answer> {
            self.sent.lock().unwrap().push(Sent {
                verb: verb.into(),
                url: url.into(),
                headers: headers
                    .iter()
                    .map(|(n, v)| ((*n).to_owned(), (*v).to_owned()))
                    .collect(),
                kind: kind.map(str::to_owned),
                body: body.to_vec(),
            });
            self.answers
                .lock()
                .unwrap()
                .pop_front()
                .unwrap_or_else(|| answer(200, &[], json!({})))
        }
    }

    fn client(answers: Vec<Option<Answer>>) -> (Rest, Arc<Scripted>) {
        let net = Arc::new(Scripted {
            answers: Mutex::new(answers.into()),
            ..Default::default()
        });
        (
            Rest::new(net.clone(), "https://discord.test/api/v10", "secret"),
            net,
        )
    }

    #[test]
    fn routes_keep_their_major_id_only() {
        assert_eq!(
            route("POST", "/channels/123/messages"),
            "POST/channels/123/messages"
        );
        assert_eq!(
            route("PATCH", "/channels/123/messages/456"),
            "PATCH/channels/123/messages/:id"
        );
        assert_eq!(
            route("PUT", "/channels/1/messages/2/reactions/%F0%9F%91%8D/@me"),
            "PUT/channels/1/messages/:id/reactions/:emoji/@me"
        );
        assert_eq!(
            route("POST", "/interactions/77/tok-en/callback"),
            "POST/interactions/:id/:id/callback"
        );
        assert_eq!(
            route("PATCH", "/webhooks/9/tok/messages/@original"),
            "PATCH/webhooks/9/tok/messages/@original"
        );
        assert_eq!(
            route("GET", "/channels/5/messages?after=1&limit=50"),
            "GET/channels/5/messages"
        );
    }

    #[test]
    fn every_call_carries_the_bots_token_and_agent() {
        let (rest, net) = client(vec![answer(200, &[], json!({"id": "1"}))]);
        let got = rest.call(
            "POST",
            "/channels/5/messages",
            Some(&json!({"content": "hi"})),
            Scope::Chat,
        );
        assert_eq!(got, Ok(json!({"id": "1"})));
        let sent = net.sent.lock().unwrap()[0].clone();
        assert_eq!(sent.verb, "POST");
        assert_eq!(sent.url, "https://discord.test/api/v10/channels/5/messages");
        assert!(
            sent.headers
                .contains(&("Authorization".into(), "Bot secret".into()))
        );
        assert!(
            sent.headers
                .iter()
                .any(|(n, v)| n == "User-Agent"
                    && v.starts_with("DiscordBot (https://openbar.run, "))
        );
        assert_eq!(sent.kind.as_deref(), Some("application/json"));
        assert_eq!(sent.body, br#"{"content":"hi"}"#);
        // A GET goes without a body or its type; an empty answer reads as null.
        let (rest, net) = client(vec![answer(204, &[], Value::Null)]);
        assert_eq!(
            rest.call("DELETE", "/channels/5/messages/6", None, Scope::Message),
            Ok(Value::Null)
        );
        assert_eq!(net.sent.lock().unwrap()[0].kind, None);
    }

    #[test]
    fn an_empty_bucket_waits_a_little_and_hands_back_a_long_wait() {
        let empty = |reset: &str| {
            answer(
                200,
                &[
                    ("X-RateLimit-Bucket", "b1"),
                    ("X-RateLimit-Remaining", "0"),
                    ("X-RateLimit-Reset-After", reset),
                ],
                json!({}),
            )
        };
        let (rest, net) = client(vec![empty("0.3"), answer(200, &[], json!({}))]);
        rest.call("POST", "/channels/5/messages", None, Scope::Chat)
            .unwrap();
        let started = Instant::now();
        rest.call("POST", "/channels/5/messages", None, Scope::Chat)
            .unwrap();
        assert!(started.elapsed() >= Duration::from_millis(250));
        // Another channel has its own bucket.
        let started = Instant::now();
        rest.call("POST", "/channels/6/messages", None, Scope::Chat)
            .unwrap();
        assert!(started.elapsed() < Duration::from_millis(200));
        assert_eq!(net.sent.lock().unwrap().len(), 3);
        // A long wait isn't waited: the call fails as offline, unsent.
        let (rest, net) = client(vec![empty("30")]);
        rest.call("POST", "/channels/5/messages", None, Scope::Chat)
            .unwrap();
        let started = Instant::now();
        assert_eq!(
            rest.call("POST", "/channels/5/messages", None, Scope::Chat),
            Err(Failure::Network)
        );
        assert!(started.elapsed() < Duration::from_millis(200));
        assert_eq!(net.sent.lock().unwrap().len(), 1);
    }

    #[test]
    fn too_many_calls_say_how_long_and_hold_the_route() {
        let (rest, net) = client(vec![
            answer(
                429,
                &[("Retry-After", "1")],
                json!({"retry_after": 0.4, "global": false}),
            ),
            answer(200, &[], json!({})),
        ]);
        assert_eq!(
            rest.call("POST", "/channels/5/typing", None, Scope::Thread),
            Err(Failure::TooMany(1))
        );
        let started = Instant::now();
        rest.call("POST", "/channels/5/typing", None, Scope::Thread)
            .unwrap();
        assert!(started.elapsed() >= Duration::from_millis(300), "waited");
        assert_eq!(net.sent.lock().unwrap().len(), 2);
        // A long one isn't waited on; nor is the global limit.
        let (rest, _) = client(vec![answer(
            429,
            &[],
            json!({"retry_after": 20.0, "global": true}),
        )]);
        assert_eq!(
            rest.call("POST", "/channels/5/typing", None, Scope::Thread),
            Err(Failure::Network)
        );
        assert_eq!(
            rest.call("GET", "/users/@me", None, Scope::Other),
            Err(Failure::Network),
            "global: every route waits"
        );
    }

    #[test]
    fn a_missing_permission_isnt_asked_again_and_a_revoked_token_stops_everything() {
        let (rest, net) = client(vec![answer(
            403,
            &[],
            json!({"code": 50013, "message": "Missing Permissions"}),
        )]);
        let problem = Err(Failure::Problem(dialect::MISSING_ACCESS.into()));
        assert_eq!(
            rest.call("POST", "/channels/5/messages", None, Scope::Chat),
            problem
        );
        assert_eq!(
            rest.call("POST", "/channels/5/messages", None, Scope::Chat),
            problem
        );
        assert_eq!(net.sent.lock().unwrap().len(), 1, "remembered, not asked");
        // Another route still goes.
        rest.call("POST", "/channels/5/typing", None, Scope::Chat)
            .unwrap();
        assert_eq!(net.sent.lock().unwrap().len(), 2);
        // Files refused (Attach Files) leave words in the same place be.
        let (rest, net) = client(vec![answer(
            403,
            &[],
            json!({"code": 50013, "message": "Missing Permissions"}),
        )]);
        let file = Upload {
            field: "files[0]".into(),
            name: "a.png".into(),
            mime: "image/png".into(),
            data: vec![1],
        };
        assert_eq!(
            rest.upload("/channels/5/messages", &json!({}), &[file], Scope::Chat),
            problem
        );
        rest.call(
            "POST",
            "/channels/5/messages",
            Some(&json!({"content": "hi"})),
            Scope::Chat,
        )
        .unwrap();
        assert_eq!(net.sent.lock().unwrap().len(), 2);
        // A message gone is no revoked token.
        let (rest, _) = client(vec![answer(404, &[], json!({"code": 10008}))]);
        assert_eq!(
            rest.call("DELETE", "/channels/5/messages/6", None, Scope::Message),
            Err(Failure::Refused(dialect::MESSAGE_GONE.into()))
        );
        let (rest, net) = client(vec![answer(401, &[], json!({"code": 0}))]);
        assert_eq!(
            rest.call("GET", "/users/@me", None, Scope::Other),
            Err(Failure::Unauthorized)
        );
        assert_eq!(
            rest.call("POST", "/channels/5/messages", None, Scope::Chat),
            Err(Failure::Unauthorized)
        );
        assert_eq!(net.sent.lock().unwrap().len(), 1);
        // An interaction's token refused is no revoked token.
        let (rest, net) = client(vec![
            answer(
                401,
                &[],
                json!({"code": 50027, "message": "Invalid Webhook Token"}),
            ),
            answer(200, &[], json!({})),
        ]);
        assert_eq!(
            rest.call(
                "PATCH",
                "/webhooks/1/tok/messages/@original",
                None,
                Scope::Other
            ),
            Err(Failure::Refused(dialect::QUERY_OLD.into()))
        );
        rest.call("GET", "/users/@me", None, Scope::Other).unwrap();
        assert_eq!(net.sent.lock().unwrap().len(), 2);
        // Nothing came back: the network.
        let (rest, _) = client(vec![None]);
        assert_eq!(
            rest.call("GET", "/users/@me", None, Scope::Other),
            Err(Failure::Network)
        );
    }

    #[test]
    fn files_go_as_one_form_and_come_from_the_cdn_without_the_token() {
        let (rest, net) = client(vec![
            answer(200, &[], json!({"id": "9"})),
            answer(200, &[], Value::Null),
        ]);
        let file = Upload {
            field: "files[0]".into(),
            name: "a\"b.png".into(),
            mime: "image/png".into(),
            data: vec![0, 1, 2],
        };
        let got = rest.upload(
            "/channels/5/messages",
            &json!({"attachments": [{"id": 0, "filename": "a\"b.png"}]}),
            &[file],
            Scope::Thread,
        );
        assert_eq!(got, Ok(json!({"id": "9"})));
        let sent = net.sent.lock().unwrap()[0].clone();
        let kind = sent.kind.unwrap();
        let boundary = kind.strip_prefix("multipart/form-data; boundary=").unwrap();
        let body = String::from_utf8_lossy(&sent.body).into_owned();
        assert!(body.starts_with(&format!(
            "--{boundary}\r\nContent-Disposition: form-data; name=\"payload_json\"\r\nContent-Type: application/json\r\n\r\n{{\"attachments\""
        )));
        assert!(body.contains(
            "Content-Disposition: form-data; name=\"files[0]\"; filename=\"a_b.png\"\r\nContent-Type: image/png\r\n\r\n"
        ));
        assert!(body.ends_with(&format!("\r\n--{boundary}--\r\n")));
        rest.fetch("https://cdn.discordapp.com/attachments/1/2/a.png")
            .unwrap();
        let sent = net.sent.lock().unwrap()[1].clone();
        assert_eq!(sent.url, "https://cdn.discordapp.com/attachments/1/2/a.png");
        assert!(!sent.headers.iter().any(|(n, _)| n == "Authorization"));
    }
}
