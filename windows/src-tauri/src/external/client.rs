// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

//! The asking side of the island protocol (#410): what `openbar notify`,
//! `openbar ask` and `openbar mcp` send, over the hooks' socket or pipe.

use std::io::{self, Read, Write};
use std::sync::mpsc;
use std::thread;
use std::time::Duration;

use interprocess::local_socket::{GenericFilePath, Stream, ToFsName, prelude::*};
use serde_json::{Value, json};

use super::protocol::{Hook, SENDER, VERSION};

/// What came back.
#[derive(Clone, Debug, PartialEq)]
pub enum Outcome {
    /// The island's answer.
    Reply(Value),
    /// Nothing listens, or it closed without a word: no island.
    NoIsland,
    /// The island said nothing in the time allowed.
    TimedOut,
}

/// Where this user's island listens: `OPENBAR_SOCKET` when set, else the
/// hooks' own socket or pipe.
pub fn endpoint() -> String {
    std::env::var("OPENBAR_SOCKET")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| crate::hooks::transport::endpoint(crate::hooks::APP_ID))
}

/// One request: the envelope around `event`.
pub fn message(hook: Hook, event: Value) -> Vec<u8> {
    let hook = match hook {
        Hook::Notify => "notify",
        Hook::Ask => "ask",
    };
    serde_json::to_vec(&json!({
        "openbar": SENDER,
        "v": VERSION,
        "hook": hook,
        "pid": std::process::id(),
        "event": event,
    }))
    .unwrap_or_default()
}

/// A busy pipe (all instances taken) is retried briefly; a missing one is not.
fn connect(endpoint: &str) -> Option<Stream> {
    let name = endpoint.to_fs_name::<GenericFilePath>().ok()?;
    for _ in 0..25 {
        match Stream::connect(name.borrow()) {
            Ok(stream) => return Some(stream),
            Err(e) if e.kind() == io::ErrorKind::WouldBlock || e.raw_os_error() == Some(231) => {
                thread::sleep(Duration::from_millis(20));
            }
            Err(_) => return None,
        }
    }
    None
}

/// Sends `request` and reads the answer, waiting at most `wait`.
pub fn exchange(endpoint: &str, request: &[u8], wait: Duration) -> Outcome {
    let Some(mut stream) = connect(endpoint) else {
        return Outcome::NoIsland;
    };
    if stream
        .write_all(request)
        .and_then(|_| stream.flush())
        .is_err()
    {
        return Outcome::NoIsland;
    }
    let (tx, rx) = mpsc::channel();
    thread::spawn(move || {
        let mut answer = Vec::new();
        let _ = stream.read_to_end(&mut answer);
        let _ = tx.send(answer);
    });
    match rx.recv_timeout(wait) {
        Ok(answer) => match serde_json::from_slice::<Value>(&answer) {
            Ok(value) if value.is_object() => Outcome::Reply(value),
            _ => Outcome::NoIsland,
        },
        Err(mpsc::RecvTimeoutError::Timeout) => Outcome::TimedOut,
        Err(mpsc::RecvTimeoutError::Disconnected) => Outcome::NoIsland,
    }
}

/// How long a notify may take: the island answers at once.
pub const NOTIFY_WAIT: Duration = Duration::from_secs(10);

/// How long an ask may take: its own time and a little more for the island to say so.
pub fn ask_wait(timeout: u64) -> Duration {
    Duration::from_secs(timeout + 5)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_round_trip_through_the_hooks_channel() {
        let app = format!("test-ext-{}", std::process::id());
        crate::hooks::transport::serve(&app, |c| {
            let request = super::super::protocol::decode(&c.payload).unwrap();
            let reply = match request.hook {
                Hook::Notify => super::super::protocol::notify_reply(None),
                Hook::Ask if request.text == "silent" => return,
                Hook::Ask => {
                    super::super::protocol::answer_reply(Some(&request.options[0]), None, None)
                }
            };
            let _ = c.reply(&reply);
        })
        .unwrap();
        let at = crate::hooks::transport::endpoint(&app);
        let notify = message(Hook::Notify, json!({"source": "t", "text": "hi"}));
        assert_eq!(
            exchange(&at, &notify, NOTIFY_WAIT),
            Outcome::Reply(json!({"ok": true}))
        );
        let ask = message(
            Hook::Ask,
            json!({"source": "t", "text": "go?", "options": ["now"]}),
        );
        assert_eq!(
            exchange(&at, &ask, NOTIFY_WAIT),
            Outcome::Reply(json!({"answer": "now"}))
        );
        let silent = message(Hook::Ask, json!({"source": "t", "text": "silent"}));
        assert_eq!(
            exchange(&at, &silent, NOTIFY_WAIT),
            Outcome::NoIsland,
            "closed with nothing"
        );
        let gone = crate::hooks::transport::endpoint("no-island-410");
        assert_eq!(exchange(&gone, &notify, NOTIFY_WAIT), Outcome::NoIsland);
        let parsed: Value = serde_json::from_slice(&notify).unwrap();
        assert_eq!(parsed["openbar"], "external");
        assert_eq!(parsed["v"], 1);
        assert_eq!(parsed["pid"], std::process::id());
    }
}
