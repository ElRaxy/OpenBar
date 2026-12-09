// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! The few calls of Telegram's Bot API that phone approvals make (#214),
//! through `http.rs`: the system's own TLS, without cookies or redirects.
//! The bot's token is part of every address, so neither the address nor
//! the token is logged.

use std::sync::Arc;
use std::time::Duration;

use serde_json::Value;

use super::bridge::{Api, Failure, Transport};

const DEFAULT_BASE: &str = "https://api.telegram.org";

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

impl Transport for Client {
    fn call(&self, method: &str, body: &Value, timeout: Duration) -> Result<Value, Failure> {
        let reply = super::http::send(
            "POST",
            &format!("{}/bot{}/{method}", base(), self.token),
            body.to_string().as_bytes(),
            timeout,
        )
        .ok_or(Failure::Network)?;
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
}
