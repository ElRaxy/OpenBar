// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! The bots the phone bridge speaks through (#214, #497): Telegram's and
//! Discord's, one bridge each. What differs between them lives here: where
//! each keeps its link and its token, its prefs, how its token looks and
//! how Settings links it. Telegram's stay as they were.

use base64::Engine;
use serde_json::{Value, json};

use super::messages::{Event, Settings};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Channel {
    Telegram,
    Discord,
}

/// What Discord's invite asks for in a server: View Channel, Send
/// Messages, Send Messages in Threads, Create Public and Private Threads,
/// Attach Files, Read Message History, Add Reactions and Embed Links.
pub const DISCORD_PERMISSIONS: u64 = (1 << 10)
    | (1 << 11)
    | (1 << 38)
    | (1 << 35)
    | (1 << 36)
    | (1 << 15)
    | (1 << 16)
    | (1 << 6)
    | (1 << 14);

impl Channel {
    pub const ALL: [Channel; 2] = [Channel::Telegram, Channel::Discord];

    /// The channel a command names; none (an older Settings) is Telegram.
    pub fn from_name(name: Option<&str>) -> Option<Channel> {
        match name.map(str::trim) {
            None | Some("") | Some("telegram") => Some(Channel::Telegram),
            Some("discord") => Some(Channel::Discord),
            Some(_) => None,
        }
    }

    /// The file its link and threads are kept in, in the app's data folder.
    pub fn store(self) -> &'static str {
        match self {
            Channel::Telegram => "phone.json",
            Channel::Discord => "discord.json",
        }
    }

    /// Its token's item in the secret store, as the Mac's keychain names it.
    pub fn secret_name(self) -> &'static str {
        match self {
            Channel::Telegram => "telegram-bot",
            Channel::Discord => "discord-bot",
        }
    }

    pub fn secret_label(self) -> &'static str {
        match self {
            Channel::Telegram => "Openbar Telegram bot",
            Channel::Discord => "Openbar Discord bot",
        }
    }

    /// What Settings listens to for its status.
    pub fn status_event(self) -> &'static str {
        match self {
            Channel::Telegram => "phone://status",
            Channel::Discord => "discord://status",
        }
    }

    /// Its prefs under `/sessions`: Telegram's `phone*`, Discord's `discord*`.
    pub fn prefix(self) -> &'static str {
        match self {
            Channel::Telegram => "phone",
            Channel::Discord => "discord",
        }
    }

    /// What its switch writes to the prefs.
    pub fn enabled_patch(self, on: bool) -> Value {
        json!({"sessions": {format!("{}Enabled", self.prefix()): on}})
    }

    /// Its choices: its own switch, events, feed, screenshots and Don't send
    /// code; when anything goes out at all (away minutes, always, quiet
    /// hours) is Telegram's, shared by every channel.
    pub fn settings(self, value: &Value) -> Settings {
        let shared = Settings::from_prefs(value);
        let Channel::Discord = self else {
            return shared;
        };
        let d = Settings::default();
        let flag = |name: &str, default: bool| {
            value
                .pointer(&format!("/sessions/discord{name}"))
                .and_then(Value::as_bool)
                .unwrap_or(default)
        };
        Settings {
            enabled: flag("Enabled", d.enabled),
            hide_code: flag("HideCode", d.hide_code),
            events: Event::from_list(value.pointer("/sessions/discordEvents")).unwrap_or(d.events),
            feed: flag("Feed", d.feed),
            screenshots: flag("Screenshots", d.screenshots),
            ..shared
        }
    }

    /// A token as pasted: around spaces, and without the `Bot ` a Discord
    /// header would carry. Kept in step with PhoneChannel.cleanToken.
    pub fn clean_token(self, raw: &str) -> String {
        let token = raw.trim();
        match self {
            Channel::Discord
                if token
                    .get(..4)
                    .is_some_and(|start| start.eq_ignore_ascii_case("bot ")) =>
            {
                token[4..].trim().to_owned()
            }
            _ => token.to_owned(),
        }
    }

    /// A token as the bot's maker hands it out. Telegram: the bot's number, a
    /// colon, a secret. Discord: three parts with dots between them, the
    /// first the bot's number in base64; that it is a bot's (not a person's
    /// own account) is asked of Discord.
    pub fn valid_token(self, token: &str) -> bool {
        match self {
            Channel::Telegram => super::bridge::valid_token(token),
            Channel::Discord => {
                let parts: Vec<&str> = token.split('.').collect();
                let [id, stamp, secret] = parts.as_slice() else {
                    return false;
                };
                let plain = |part: &str| {
                    part.chars()
                        .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
                };
                let number = base64::engine::general_purpose::STANDARD_NO_PAD
                    .decode(id.trim_end_matches('='))
                    .or_else(|_| {
                        base64::engine::general_purpose::URL_SAFE_NO_PAD
                            .decode(id.trim_end_matches('='))
                    })
                    .ok()
                    .and_then(|bytes| String::from_utf8(bytes).ok())
                    .is_some_and(|n| {
                        (15..=21).contains(&n.len()) && n.bytes().all(|b| b.is_ascii_digit())
                    });
                number
                    && (4..=12).contains(&stamp.len())
                    && (20..=120).contains(&secret.len())
                    && plain(stamp)
                    && plain(secret)
            }
        }
    }

    /// Whether the bot answers threads by the chat it is linked to (a
    /// Discord server's channel has them, a DM doesn't): asked again once
    /// linked, with the chat.
    pub fn threads_by_chat(self) -> bool {
        self == Channel::Discord
    }

    /// Discord's link that adds the bot to a server, with what it needs there.
    pub fn invite(self, app: Option<&str>) -> Option<String> {
        let app = app.filter(|a| !a.is_empty() && a.bytes().all(|b| b.is_ascii_digit()))?;
        (self == Channel::Discord).then(|| {
            format!(
                "https://discord.com/oauth2/authorize?client_id={app}&scope=bot%20applications.commands&permissions={DISCORD_PERMISSIONS}"
            )
        })
    }

    /// What Settings offers while the code waits: Telegram's link that opens
    /// the bot with the code filled in, Discord's invite (the code is
    /// written in the channel by hand).
    pub fn link(self, bot: &str, app: Option<&str>, code: &str) -> Option<String> {
        match self {
            Channel::Telegram => Some(super::messages::link(bot, code)),
            Channel::Discord => self.invite(app),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const DISCORD_TOKEN: &str =
        "MTMxMTExMTExMTExMTExMDk5OQ.GaBcD.abcdefghijklmnopqrstuvwxyz0123456789AB";

    #[test]
    fn each_channel_keeps_its_own_things() {
        assert_eq!(Channel::from_name(None), Some(Channel::Telegram));
        assert_eq!(Channel::from_name(Some("discord")), Some(Channel::Discord));
        assert_eq!(Channel::from_name(Some("slack")), None);
        assert_eq!(Channel::Telegram.store(), "phone.json");
        assert_eq!(Channel::Discord.store(), "discord.json");
        assert_eq!(Channel::Telegram.secret_name(), "telegram-bot");
        assert_eq!(Channel::Discord.secret_name(), "discord-bot");
        assert_eq!(
            Channel::Discord.enabled_patch(true),
            json!({"sessions": {"discordEnabled": true}})
        );
        assert_eq!(
            Channel::Telegram.enabled_patch(false),
            json!({"sessions": {"phoneEnabled": false}})
        );
    }

    #[test]
    fn discords_choices_are_its_own_but_when_is_shared() {
        let prefs = json!({"sessions": {
            "phoneEnabled": true, "phoneHideCode": true, "phoneAwayMinutes": 12,
            "phoneSendAlways": true, "phoneEvents": ["permission"], "phoneFeed": false,
            "discordEvents": ["finished"], "discordScreenshots": false,
        }});
        let telegram = Channel::Telegram.settings(&prefs);
        assert!(telegram.enabled && telegram.hide_code && !telegram.feed);
        let discord = Channel::Discord.settings(&prefs);
        assert!(!discord.enabled, "its own switch, off until linked");
        assert!(!discord.hide_code);
        assert!(discord.feed);
        assert!(!discord.screenshots);
        assert_eq!(discord.events, [Event::Finished].into());
        assert_eq!(discord.away_minutes, 12, "shared");
        assert!(discord.send_always, "shared");
    }

    #[test]
    fn a_discord_token_is_a_bots_three_parts() {
        assert!(Channel::Discord.valid_token(DISCORD_TOKEN));
        // A Telegram token, a person's numbers, the client secret.
        assert!(!Channel::Discord.valid_token("123456789:AAtesttokentesttokentesttokentest00"));
        assert!(!Channel::Discord.valid_token("1311111111111110999"));
        assert!(!Channel::Discord.valid_token("abcdefghijklmnopqrstuvwxyz012345"));
        assert!(
            !Channel::Discord
                .valid_token("bm90IGEgbnVtYmVy.GaBcDe.abcdefghijklmnopqrstuvwxyz0123456789AB")
        );
        assert!(!Channel::Discord.valid_token(&format!("{DISCORD_TOKEN}.x")));
        assert!(!Channel::Discord.valid_token(
            "MTMxMTExMTExMTExMTExMDk5OQ.GaB cDe.abcdefghijklmnopqrstuvwxyz0123456789AB"
        ));
        assert!(Channel::Telegram.valid_token("123456789:AAtesttokentesttokentesttokentest00"));
        assert!(!Channel::Telegram.valid_token(DISCORD_TOKEN));
        // Pasted with the `Bot ` of Discord's header, as the Mac takes it.
        assert_eq!(
            Channel::Discord.clean_token(&format!("  Bot {DISCORD_TOKEN}\n")),
            DISCORD_TOKEN
        );
        assert_eq!(
            Channel::Discord.clean_token(&format!("bot  {DISCORD_TOKEN}")),
            DISCORD_TOKEN
        );
        assert_eq!(Channel::Discord.clean_token(" Bo"), "Bo");
        assert_eq!(Channel::Discord.clean_token("Bötx"), "Bötx");
        assert_eq!(Channel::Telegram.clean_token(" Bot x "), "Bot x");
    }

    #[test]
    fn discords_invite_asks_for_what_the_bot_needs() {
        assert_eq!(DISCORD_PERMISSIONS, 377957239872);
        assert_eq!(
            Channel::Discord.link("openbar", Some("1311111111111110999"), "ABCD2345"),
            Some("https://discord.com/oauth2/authorize?client_id=1311111111111110999&scope=bot%20applications.commands&permissions=377957239872".into())
        );
        assert_eq!(Channel::Discord.invite(None), None);
        assert_eq!(Channel::Discord.invite(Some("x&y")), None);
        assert_eq!(Channel::Telegram.invite(Some("1")), None);
        assert_eq!(
            Channel::Telegram.link("openbar_bot", None, "ABCD2345"),
            Some("https://t.me/openbar_bot?start=ABCD2345".into())
        );
    }
}
