// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

//! The island protocol for anything that isn't a built-in agent (#410,
//! docs/island-protocol.md): one JSON object in, one JSON object back, over
//! the hooks' own socket or pipe. This file reads and checks a request and
//! writes the answers; the Mac's IslandProtocol.swift does the same.

use serde_json::{Value, json};

pub const SENDER: &str = "external";
pub const VERSION: u64 = 1;
pub const SOURCE_LIMIT: usize = 40;
pub const TITLE_LIMIT: usize = 80;
pub const TEXT_LIMIT: usize = 1000;
pub const OPTION_LIMIT: usize = 40;
pub const MAX_OPTIONS: usize = 6;
pub const DEFAULT_TIMEOUT: u64 = 300;
pub const MAX_TIMEOUT: u64 = 86_400;
/// Requests one source may send in any `RATE_WINDOW` seconds.
pub const RATE_LIMIT: usize = 10;
pub const RATE_WINDOW: f64 = 60.0;
/// Requests from every source together in any minute.
pub const GLOBAL_RATE_LIMIT: usize = 30;
pub const MAX_QUESTIONS: usize = 8;
pub const MAX_NOTICES: usize = 20;
/// Seconds a notice stays before it clears itself.
pub const NOTICE_LIFETIME: f64 = 600.0;

/// The app's version as its releases name it: Linux has a numbering of its own.
pub fn app_version() -> String {
    #[cfg(target_os = "linux")]
    {
        let config: Option<Value> =
            serde_json::from_str(include_str!("../../tauri.linux.conf.json")).ok();
        if let Some(version) = config
            .as_ref()
            .and_then(|c| c.get("version"))
            .and_then(Value::as_str)
        {
            return version.to_owned();
        }
    }
    env!("CARGO_PKG_VERSION").to_owned()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Hook {
    Notify,
    Ask,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub enum Level {
    Info,
    Success,
    Error,
}

impl Level {
    pub fn parse(text: &str) -> Option<Level> {
        match text {
            "info" => Some(Level::Info),
            "success" => Some(Level::Success),
            "error" => Some(Level::Error),
            _ => None,
        }
    }
}

/// One checked request.
#[derive(Clone, Debug, PartialEq)]
pub struct Request {
    pub hook: Hook,
    pub pid: Option<u32>,
    pub source: String,
    pub title: Option<String>,
    pub text: String,
    /// An absolute folder; anything else is left out.
    pub project: Option<String>,
    pub level: Level,
    /// For `ask`: the choices, `["yes", "no"]` when none were given.
    pub options: Vec<String>,
    /// The question is yes or no: no choices were given, or exactly those.
    pub yes_no: bool,
    pub timeout: u64,
}

/// Why a request is turned away before anything shows.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Refusal {
    Unsupported(String),
    Invalid(String),
}

impl Refusal {
    pub fn reason(&self) -> &'static str {
        match self {
            Refusal::Unsupported(_) => "unsupported",
            Refusal::Invalid(_) => "invalid",
        }
    }
    pub fn detail(&self) -> &str {
        match self {
            Refusal::Unsupported(d) | Refusal::Invalid(d) => d,
        }
    }
}

/// Whether the payload is meant for this protocol, told cheaply first.
pub fn is_external(payload: &[u8]) -> bool {
    let has = |needle: &[u8]| payload.windows(needle.len()).any(|w| w == needle);
    if !has(b"\"openbar\"") || !has(b"external") {
        return false;
    }
    serde_json::from_slice::<Value>(payload)
        .ok()
        .and_then(|v| {
            v.get("openbar")
                .and_then(Value::as_str)
                .map(|s| s == SENDER)
        })
        .unwrap_or(false)
}

/// Bidi controls that could make a line read other than it is.
fn is_bidi(c: char) -> bool {
    matches!(c, '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}')
}

/// Text as the island shows it: plain, line breaks kept only where `lines`
/// (U+2028/2029 count as line breaks), tabs and lone carriage returns as
/// spaces, control and bidi characters dropped, trimmed, and cut to `limit`
/// characters with "…". The same as the Mac's IslandProtocol.clean.
pub fn clean(text: &str, limit: usize, lines: bool) -> String {
    let mut out = String::with_capacity(text.len().min(limit * 4));
    let normalized = text.replace("\r\n", "\n");
    for c in normalized.chars() {
        match c {
            '\n' | '\u{2028}' | '\u{2029}' => out.push(if lines { '\n' } else { ' ' }),
            '\t' | '\r' => out.push(' '),
            c if c.is_control() || is_bidi(c) => {}
            c => out.push(c),
        }
    }
    cut(out.trim(), limit)
}

/// At most `limit` characters, the last one "…" when anything was cut.
pub fn cut(text: &str, limit: usize) -> String {
    if text.chars().count() <= limit {
        return text.to_owned();
    }
    let mut kept: String = text.chars().take(limit.saturating_sub(1)).collect();
    kept = kept.trim_end().to_owned();
    kept.push('…');
    kept
}

/// An absolute folder on this computer: `/…`, `C:\…`, `C:/…` or `\\server\…`.
pub fn is_absolute(path: &str) -> bool {
    let bytes = path.as_bytes();
    path.starts_with('/')
        || path.starts_with("\\\\")
        || (bytes.len() >= 3
            && bytes[0].is_ascii_alphabetic()
            && bytes[1] == b':'
            && (bytes[2] == b'\\' || bytes[2] == b'/'))
}

fn optional_text(
    event: &Value,
    key: &str,
    limit: usize,
    lines: bool,
) -> Result<Option<String>, Refusal> {
    match event.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) => Ok(Some(clean(s, limit, lines)).filter(|s| !s.is_empty())),
        Some(_) => Err(Refusal::Invalid(format!("{key} must be text"))),
    }
}

/// Reads and checks one request.
pub fn decode(payload: &[u8]) -> Result<Request, Refusal> {
    let value: Value = serde_json::from_slice(payload)
        .map_err(|_| Refusal::Invalid("not one JSON object".into()))?;
    let object = value
        .as_object()
        .ok_or_else(|| Refusal::Invalid("not one JSON object".into()))?;
    if object.get("openbar").and_then(Value::as_str) != Some(SENDER) {
        return Err(Refusal::Invalid("openbar must be \"external\"".into()));
    }
    // 1, or 1.0 as some JSON writers put it, the same as the Mac reads it.
    match object.get("v").and_then(|v| {
        v.as_u64()
            .or_else(|| v.as_f64().filter(|f| *f == 1.0).map(|_| 1))
    }) {
        Some(VERSION) => {}
        _ => return Err(Refusal::Unsupported("v must be 1".into())),
    }
    let hook = match object.get("hook").and_then(Value::as_str) {
        Some("notify") => Hook::Notify,
        Some("ask") => Hook::Ask,
        _ => {
            return Err(Refusal::Unsupported(
                "hook must be \"notify\" or \"ask\"".into(),
            ));
        }
    };
    let pid = object
        .get("pid")
        .and_then(Value::as_u64)
        .and_then(|p| u32::try_from(p).ok())
        .filter(|p| *p > 0);
    let event = object
        .get("event")
        .filter(|e| e.is_object())
        .ok_or_else(|| Refusal::Invalid("event must be an object".into()))?;
    let source = optional_text(event, "source", SOURCE_LIMIT, false)?
        .ok_or_else(|| Refusal::Invalid("source is required".into()))?;
    let text = optional_text(event, "text", TEXT_LIMIT, true)?
        .ok_or_else(|| Refusal::Invalid("text is required".into()))?;
    let title = optional_text(event, "title", TITLE_LIMIT, false)?;
    let project = match event.get("project") {
        None | Some(Value::Null) => None,
        Some(Value::String(s)) => {
            let path = s.trim();
            (is_absolute(path) && !path.chars().any(char::is_control)).then(|| path.to_owned())
        }
        Some(_) => return Err(Refusal::Invalid("project must be text".into())),
    };
    let level = match event.get("level") {
        None | Some(Value::Null) => Level::Info,
        Some(Value::String(s)) => Level::parse(s)
            .ok_or_else(|| Refusal::Invalid("level must be info, success or error".into()))?,
        Some(_) => {
            return Err(Refusal::Invalid(
                "level must be info, success or error".into(),
            ));
        }
    };
    let mut options = Vec::new();
    let mut given = false;
    if hook == Hook::Ask {
        match event.get("options") {
            None | Some(Value::Null) => {}
            Some(Value::Array(list)) => {
                given = true;
                if list.is_empty() || list.len() > MAX_OPTIONS {
                    return Err(Refusal::Invalid(format!(
                        "options must hold 1 to {MAX_OPTIONS} choices"
                    )));
                }
                for item in list {
                    let Some(text) = item.as_str() else {
                        return Err(Refusal::Invalid("each option must be text".into()));
                    };
                    let option = clean(text, OPTION_LIMIT, false);
                    if option.is_empty() {
                        return Err(Refusal::Invalid("an option is empty".into()));
                    }
                    if options
                        .iter()
                        .any(|o: &String| o.to_lowercase() == option.to_lowercase())
                    {
                        return Err(Refusal::Invalid("options must differ".into()));
                    }
                    options.push(option);
                }
            }
            Some(_) => return Err(Refusal::Invalid("options must be a list".into())),
        }
        if !given {
            options = vec!["yes".into(), "no".into()];
        }
    }
    let yes_no = hook == Hook::Ask
        && options.len() == 2
        && options[0].eq_ignore_ascii_case("yes")
        && options[1].eq_ignore_ascii_case("no");
    let timeout = match event.get("timeout") {
        None | Some(Value::Null) => DEFAULT_TIMEOUT,
        Some(v) => match v.as_u64().or_else(|| {
            v.as_f64()
                .filter(|f| f.fract() == 0.0 && *f >= 0.0)
                .map(|f| f as u64)
        }) {
            Some(t) if (1..=MAX_TIMEOUT).contains(&t) => t,
            _ if hook == Hook::Notify => DEFAULT_TIMEOUT,
            _ => {
                return Err(Refusal::Invalid(format!(
                    "timeout must be 1 to {MAX_TIMEOUT} seconds"
                )));
            }
        },
    };
    Ok(Request {
        hook,
        pid,
        source,
        title,
        text,
        project,
        level,
        options,
        yes_no,
        timeout,
    })
}

/// The reply to a notify.
pub fn notify_reply(refused: Option<&str>) -> Vec<u8> {
    let value = match refused {
        None => json!({ "ok": true }),
        Some(reason) => json!({ "ok": false, "reason": reason }),
    };
    serde_json::to_vec(&value).unwrap_or_default()
}

/// The reply to an ask: the choice, or none and why.
pub fn answer_reply(answer: Option<&str>, reason: Option<&str>, detail: Option<&str>) -> Vec<u8> {
    let mut value = json!({ "answer": answer });
    if answer.is_none() {
        value["reason"] = json!(reason.unwrap_or("dismissed"));
    }
    if let Some(detail) = detail {
        value["detail"] = json!(detail);
    }
    serde_json::to_vec(&value).unwrap_or_default()
}

/// The reply to a request turned away before it showed.
pub fn refusal_reply(hook: Option<Hook>, reason: &str, detail: Option<&str>) -> Vec<u8> {
    match hook {
        Some(Hook::Notify) => {
            let mut value = json!({ "ok": false, "reason": reason });
            if let Some(detail) = detail {
                value["detail"] = json!(detail);
            }
            serde_json::to_vec(&value).unwrap_or_default()
        }
        _ => answer_reply(None, Some(reason), detail),
    }
}

/// The hook a payload names, for answering a request that failed its checks.
pub fn hook_of(payload: &[u8]) -> Option<Hook> {
    let value: Value = serde_json::from_slice(payload).ok()?;
    match value.get("hook")?.as_str()? {
        "notify" => Some(Hook::Notify),
        "ask" => Some(Hook::Ask),
        _ => None,
    }
}

/// How many requests each source sent lately (`RATE_LIMIT` per `RATE_WINDOW`).
#[derive(Default)]
pub struct RateLimit {
    sent: std::collections::HashMap<String, std::collections::VecDeque<f64>>,
}

impl RateLimit {
    /// Counts one request from `source` at `now`, or says no when it is one
    /// too many for the source, or for every source together (a loop that
    /// names each notice differently). A clock set back forgets what now
    /// lies ahead of it.
    pub fn admit(&mut self, source: &str, now: f64) -> bool {
        for times in self.sent.values_mut() {
            times.retain(|t| now - t < RATE_WINDOW && *t <= now);
        }
        // Sources that went quiet are forgotten.
        self.sent.retain(|_, times| !times.is_empty());
        let total: usize = self.sent.values().map(|t| t.len()).sum();
        let times = self.sent.entry(source.to_lowercase()).or_default();
        if times.len() >= RATE_LIMIT || total >= GLOBAL_RATE_LIMIT {
            return false;
        }
        times.push_back(now);
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn request(hook: &str, event: Value) -> Vec<u8> {
        serde_json::to_vec(
            &json!({"openbar": "external", "v": 1, "hook": hook, "pid": 42, "event": event}),
        )
        .unwrap()
    }

    #[test]
    fn the_rate_holds_across_sources_and_clock_changes() {
        let mut limit = RateLimit::default();
        for n in 0..10 {
            assert!(limit.admit("CI", 1000.0 + n as f64));
        }
        assert!(!limit.admit("ci", 1010.0), "an eleventh from one source");
        // A clock set back an hour: what lies ahead is forgotten.
        assert!(limit.admit("CI", 1000.0 - 3600.0));
        let mut many = RateLimit::default();
        let admitted = (0..40)
            .filter(|n| many.admit(&format!("file-{n}"), 5000.0))
            .count();
        assert_eq!(
            admitted, GLOBAL_RATE_LIMIT,
            "a loop naming each notice differently"
        );
        assert!(
            many.admit("late", 5061.0),
            "a minute later there is room again"
        );
    }

    #[test]
    fn a_notify_and_an_ask_decode_with_their_defaults() {
        let notice = decode(&request(
            "notify",
            json!({"source": "CI", "text": "Deploy done"}),
        ))
        .unwrap();
        assert_eq!(notice.hook, Hook::Notify);
        assert_eq!(notice.level, Level::Info);
        assert_eq!(notice.pid, Some(42));
        assert!(notice.options.is_empty() && !notice.yes_no);
        let ask = decode(&request(
            "ask",
            json!({"source": "s", "text": "Ship it?", "project": "/w/shop"}),
        ))
        .unwrap();
        assert_eq!(ask.options, vec!["yes", "no"]);
        assert!(ask.yes_no);
        assert_eq!(ask.timeout, DEFAULT_TIMEOUT);
        assert_eq!(ask.project.as_deref(), Some("/w/shop"));
        let chosen = decode(&request(
            "ask",
            json!({"source": "s", "text": "Where?", "options": ["staging", "production"], "timeout": 5}),
        ))
        .unwrap();
        assert_eq!(chosen.options, vec!["staging", "production"]);
        assert!(!chosen.yes_no);
        assert_eq!(chosen.timeout, 5);
        assert!(
            decode(&request(
                "ask",
                json!({"source": "s", "text": "t", "options": ["Yes", "No"]})
            ))
            .unwrap()
            .yes_no
        );
    }

    #[test]
    fn what_the_island_refuses() {
        let unsupported = |p: Vec<u8>| matches!(decode(&p), Err(Refusal::Unsupported(_)));
        let invalid = |p: Vec<u8>| matches!(decode(&p), Err(Refusal::Invalid(_)));
        assert!(unsupported(
            br#"{"openbar":"external","v":2,"hook":"notify","event":{"source":"s","text":"t"}}"#
                .to_vec()
        ));
        assert!(unsupported(
            br#"{"openbar":"external","hook":"notify","event":{"source":"s","text":"t"}}"#.to_vec()
        ));
        assert!(unsupported(request(
            "shout",
            json!({"source": "s", "text": "t"})
        )));
        assert!(invalid(request("notify", json!({"text": "t"}))));
        assert!(invalid(request(
            "notify",
            json!({"source": "  ", "text": "t"})
        )));
        assert!(invalid(request("notify", json!({"source": "s"}))));
        assert!(invalid(request(
            "notify",
            json!({"source": "s", "text": 5})
        )));
        assert!(invalid(request(
            "notify",
            json!({"source": "s", "text": "t", "level": "loud"})
        )));
        assert!(invalid(request(
            "ask",
            json!({"source": "s", "text": "t", "options": []})
        )));
        assert!(invalid(request(
            "ask",
            json!({"source": "s", "text": "t", "options": ["a","b","c","d","e","f","g"]})
        )));
        assert!(invalid(request(
            "ask",
            json!({"source": "s", "text": "t", "options": ["a", "A"]})
        )));
        assert!(invalid(request(
            "ask",
            json!({"source": "s", "text": "t", "options": ["a", " "]})
        )));
        assert!(invalid(request(
            "ask",
            json!({"source": "s", "text": "t", "options": ["a", 1]})
        )));
        assert!(invalid(request(
            "ask",
            json!({"source": "s", "text": "t", "timeout": 0})
        )));
        assert!(invalid(request(
            "ask",
            json!({"source": "s", "text": "t", "timeout": 86_401})
        )));
        assert!(invalid(request(
            "ask",
            json!({"source": "s", "text": "t", "timeout": "5"})
        )));
        assert!(invalid(b"[1]".to_vec()));
        assert!(invalid(
            br#"{"openbar":"external","v":1,"hook":"ask","event":"x"}"#.to_vec()
        ));
        // Six choices and a day are the most.
        assert!(decode(&request("ask", json!({"source": "s", "text": "t", "options": ["a","b","c","d","e","f"], "timeout": 86_400}))).is_ok());
    }

    #[test]
    fn text_shows_plain_and_cut_to_its_limits() {
        let r = decode(&request(
            "ask",
            json!({
                "source": "a\nb\u{202E}c\u{0007}\u{0085}",
                "title": "x".repeat(200),
                "text": format!("line\r\none\t\u{2066}two\n\n\n\nend{}", "y".repeat(2000)),
                "options": ["go\nnow"],
                "project": "relative/path",
            }),
        ))
        .unwrap();
        assert_eq!(r.source, "a bc");
        assert_eq!(
            r.title.as_deref().map(|t| t.chars().count()),
            Some(TITLE_LIMIT)
        );
        assert!(r.title.unwrap().ends_with('…'));
        assert!(r.text.starts_with("line\none two\n\n\n\nend"));
        assert_eq!(r.text.chars().count(), TEXT_LIMIT);
        assert_eq!(r.options, vec!["go now"]);
        assert_eq!(r.project, None, "a relative project is left out");
        assert_eq!(
            clean(&"s".repeat(41), SOURCE_LIMIT, false).chars().count(),
            SOURCE_LIMIT
        );
        assert_eq!(clean(&"s".repeat(40), SOURCE_LIMIT, false), "s".repeat(40));
        assert!(
            is_absolute("C:\\work")
                && is_absolute("c:/work")
                && is_absolute("\\\\srv\\share")
                && is_absolute("/home")
        );
        assert!(
            !is_absolute("work")
                && !is_absolute("~/work")
                && !is_absolute("C:work")
                && !is_absolute("")
        );
    }

    #[test]
    fn only_external_payloads_are_taken() {
        assert!(is_external(&request(
            "notify",
            json!({"source": "s", "text": "t"})
        )));
        assert!(is_external(br#"{ "openbar" : "external" }"#));
        assert!(!is_external(
            br#"{"openbar":"gemini","event":{"text":"external"}}"#
        ));
        assert!(!is_external(
            br#"{"session_id":"external","hook_event_name":"Stop"}"#
        ));
        assert!(!is_external(b"{\"openbar\":\"external\""));
    }

    #[test]
    fn replies_are_one_json_object() {
        assert_eq!(notify_reply(None), br#"{"ok":true}"#);
        assert_eq!(
            notify_reply(Some("rate-limited")),
            br#"{"ok":false,"reason":"rate-limited"}"#
        );
        assert_eq!(
            answer_reply(Some("yes"), None, None),
            br#"{"answer":"yes"}"#
        );
        let none: Value =
            serde_json::from_slice(&answer_reply(None, Some("timeout"), None)).unwrap();
        assert_eq!(none, json!({"answer": null, "reason": "timeout"}));
        let refused: Value = serde_json::from_slice(&refusal_reply(
            Some(Hook::Ask),
            "invalid",
            Some("text is required"),
        ))
        .unwrap();
        assert_eq!(
            refused,
            json!({"answer": null, "reason": "invalid", "detail": "text is required"})
        );
        let refused: Value =
            serde_json::from_slice(&refusal_reply(Some(Hook::Notify), "busy", None)).unwrap();
        assert_eq!(refused, json!({"ok": false, "reason": "busy"}));
        assert_eq!(hook_of(br#"{"hook":"ask"}"#), Some(Hook::Ask));
        assert_eq!(hook_of(b"{}"), None);
    }

    #[test]
    fn ten_requests_a_minute_per_source() {
        let mut limit = RateLimit::default();
        for i in 0..RATE_LIMIT {
            assert!(limit.admit("CI", i as f64), "{i}");
        }
        assert!(
            !limit.admit("ci", 10.0),
            "the source is compared without case"
        );
        assert!(limit.admit("other", 10.0));
        assert!(!limit.admit("CI", 59.9));
        assert!(limit.admit("CI", 60.0), "the first one left the window");
        assert!(!limit.admit("CI", 60.5));
    }
}
