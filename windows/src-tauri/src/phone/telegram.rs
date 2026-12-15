// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! The few calls of Telegram's Bot API that phone approvals make (#214),
//! through `http.rs`: the system's own TLS, without cookies or redirects.
//! The bot's token is part of every address, so neither the address nor
//! the token is logged.

use std::sync::Arc;
use std::time::Duration;

use serde_json::Value;

use super::bridge::{Api, Failure, Transport, Upload};
use super::http::{self, Reply};

const DEFAULT_BASE: &str = "https://api.telegram.org";
/// A photo or a file can take a while on a slow line.
const FILE_TIME: Duration = Duration::from_secs(90);
/// Telegram hands bots files up to this size.
const DOWNLOAD_LIMIT: usize = 20 * 1024 * 1024;

/// A stand-in Bot API for tests, or Telegram's own.
fn base() -> String {
    let base = std::env::var("OPENBAR_TELEGRAM_API").unwrap_or_default();
    let base = base.trim().trim_end_matches('/');
    if base.is_empty() {
        DEFAULT_BASE.to_owned()
    } else {
        base.to_owned()
    }
}

pub struct Telegram;

impl Api for Telegram {
    fn connect(&self, token: &str) -> Arc<dyn Transport> {
        Arc::new(Client {
            token: token.to_owned(),
        })
    }
}

struct Client {
    token: String,
}

impl Client {
    fn url(&self, method: &str) -> String {
        format!("{}/bot{}/{method}", base(), self.token)
    }
}

/// What a Bot API call's answer means.
fn answer(reply: &Reply) -> Result<Value, Failure> {
    let json: Value = serde_json::from_slice(&reply.body).unwrap_or(Value::Null);
    if json["ok"].as_bool() == Some(true) {
        return Ok(json["result"].clone());
    }
    let code = json["error_code"]
        .as_u64()
        .map_or(reply.status, |c| c as u16);
    Err(match code {
        // A malformed token answers Not Found.
        401 | 404 => Failure::Unauthorized,
        409 => Failure::Conflict,
        429 => Failure::TooMany(
            json["parameters"]["retry_after"]
                .as_u64()
                .unwrap_or(5)
                .clamp(1, 600),
        ),
        400..=499 => Failure::Refused(json["description"].as_str().unwrap_or("").to_owned()),
        _ => Failure::Network,
    })
}

/// A part's name or a file's, kept from closing its quotes or its line.
fn plain(text: &str) -> String {
    text.chars()
        .map(|c| {
            if matches!(c, '"' | '\\' | '\r' | '\n') {
                '_'
            } else {
                c
            }
        })
        .collect()
}

/// A multipart/form-data body: the fields, then the files.
pub(super) fn form(boundary: &str, fields: &[(String, String)], files: &[Upload]) -> Vec<u8> {
    let mut body = Vec::new();
    for (name, value) in fields {
        body.extend_from_slice(
            format!(
                "--{boundary}\r\nContent-Disposition: form-data; name=\"{}\"\r\n\r\n",
                plain(name)
            )
            .as_bytes(),
        );
        body.extend_from_slice(value.as_bytes());
        body.extend_from_slice(b"\r\n");
    }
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

impl Transport for Client {
    fn call(&self, method: &str, body: &Value, timeout: Duration) -> Result<Value, Failure> {
        let reply = http::send(
            "POST",
            &self.url(method),
            Some(http::JSON),
            body.to_string().as_bytes(),
            timeout,
        )
        .ok_or(Failure::Network)?;
        answer(&reply)
    }

    fn upload(
        &self,
        method: &str,
        fields: &[(String, String)],
        files: &[Upload],
    ) -> Result<Value, Failure> {
        // Random, so no picture's bytes can end a part early.
        let boundary: String = super::messages::random_bytes(16)
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        let boundary = format!("openbar-{boundary}");
        let reply = http::send(
            "POST",
            &self.url(method),
            Some(&format!("multipart/form-data; boundary={boundary}")),
            &form(&boundary, fields, files),
            FILE_TIME,
        )
        .ok_or(Failure::Network)?;
        answer(&reply)
    }

    fn download(&self, file_path: &str) -> Result<Vec<u8>, Failure> {
        // The path comes from getFile; it never leaves the bot's own files.
        if file_path.is_empty()
            || file_path.starts_with('/')
            || file_path.contains("..")
            || file_path.contains(['%', '\\', '?', '#'])
        {
            return Err(Failure::Refused("bad file path".into()));
        }
        let url = format!("{}/file/bot{}/{file_path}", base(), self.token);
        let reply = http::send("GET", &url, None, &[], FILE_TIME).ok_or(Failure::Network)?;
        match reply.status {
            200..=299 if reply.body.len() <= DOWNLOAD_LIMIT => Ok(reply.body),
            200..=299 => Err(Failure::Refused("file is too big".into())),
            429 => Err(Failure::TooMany(5)),
            400..=499 => Err(Failure::Refused(format!(
                "file not found ({})",
                reply.status
            ))),
            _ => Err(Failure::Network),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_form_has_its_fields_then_its_files() {
        let body = form(
            "b0",
            &[
                ("chat_id".into(), "5".into()),
                ("caption".into(), "a\nb".into()),
            ],
            &[Upload {
                field: "photo".into(),
                name: "fig\"ure.png".into(),
                mime: "image/png".into(),
                data: vec![0, 1, 2],
            }],
        );
        let mut expected = b"--b0\r\nContent-Disposition: form-data; name=\"chat_id\"\r\n\r\n5\r\n--b0\r\nContent-Disposition: form-data; name=\"caption\"\r\n\r\na\nb\r\n--b0\r\nContent-Disposition: form-data; name=\"photo\"; filename=\"fig_ure.png\"\r\nContent-Type: image/png\r\n\r\n".to_vec();
        expected.extend_from_slice(&[0, 1, 2]);
        expected.extend_from_slice(b"\r\n--b0--\r\n");
        assert_eq!(body, expected);
    }

    #[test]
    fn answers_read_as_failures() {
        let reply = |status: u16, body: &str| Reply {
            status,
            body: body.as_bytes().to_vec(),
            headers: Vec::new(),
        };
        assert_eq!(
            answer(&reply(200, r#"{"ok":true,"result":{"message_id":3}}"#)),
            Ok(serde_json::json!({"message_id": 3}))
        );
        assert_eq!(
            answer(&reply(
                400,
                r#"{"ok":false,"error_code":400,"description":"Bad Request: message thread not found"}"#
            )),
            Err(Failure::Refused(
                "Bad Request: message thread not found".into()
            ))
        );
        assert_eq!(
            answer(&reply(
                429,
                r#"{"ok":false,"error_code":429,"parameters":{"retry_after":7}}"#
            )),
            Err(Failure::TooMany(7))
        );
        assert_eq!(answer(&reply(502, "")), Err(Failure::Network));
    }
}
