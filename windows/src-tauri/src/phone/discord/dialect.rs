// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! Telegram's Bot API in Discord's words (#497), with no network: what a
//! call of the bridge becomes (a verb, an address and a body), what
//! Discord's events become (the updates the bridge reads), its markdown,
//! its buttons and its errors. The bridge stays as it is for Telegram; this
//! is what it takes to speak to Discord. Checked against
//! `discord_cases.json`, as the Mac's `DiscordDialect.swift` is.
//!
//! Discord's ids (snowflakes) are strings in its JSON and numbers on the
//! Telegram side: they fit an i64 for a long while yet.

use std::sync::OnceLock;

use serde_json::{Value, json};

use super::super::bridge::{Failure, Upload};
use super::super::messages;

/// The longest message, in characters (counted as UTF-16, as Telegram's are).
pub const CONTENT_LIMIT: usize = 2000;
/// The longest embed description: a longer message goes there whole.
pub const EMBED_LIMIT: usize = 4096;
/// The longest thread name.
pub const NAME_LIMIT: usize = 100;
/// The longest button label, and a menu option's.
pub const LABEL_LIMIT: usize = 80;
pub const OPTION_LIMIT: usize = 100;
/// Message flags.
pub const SUPPRESS_EMBEDS: u64 = 4;
pub const EPHEMERAL: u64 = 64;
/// Discord's @silent: delivered without a push.
pub const SILENT: u64 = 4096;
pub const VOICE_MESSAGE: u64 = 8192;
/// A private thread, seen by its members only; a public one when that can't be made.
pub const PRIVATE_THREAD: u64 = 12;
pub const PUBLIC_THREAD: u64 = 11;
/// A week without messages before a thread is archived (it opens again with the next one).
pub const ARCHIVE_AFTER: u64 = 10080;
/// Discord's epoch, in milliseconds since 1970.
const EPOCH: i64 = 1_420_070_400_000;

// MARK: What the bridge is told when Discord refuses
//
// Fixed words the bridge already acts on, never Discord's own: `lost_thread`
// looks for "thread" or "topic", `blocked` for "blocked" or "chat not found".

pub const THREAD_GONE: &str = "Bad Request: message thread not found";
pub const CHAT_GONE: &str = "Bad Request: chat not found";
pub const BLOCKED: &str = "Forbidden: bot was blocked by the user";
pub const MESSAGE_GONE: &str = "Bad Request: message not found";
/// The thread was archived: opened again and the call tried once more.
pub const ARCHIVED: &str = "Bad Request: thread is archived";
pub const LOCKED: &str = "Bad Request: thread is locked";
pub const TOO_BIG: &str = "Bad Request: file is too big";
pub const EMPTY: &str = "Bad Request: message text is empty";
pub const NOT_FORUM: &str = "Bad Request: not a forum";
pub const QUERY_OLD: &str = "Bad Request: query is too old";
pub const INVALID: &str = "Bad Request: invalid form body";
pub const REFUSED: &str = "Bad Request: refused";
/// A token that isn't a bot's (a person's own account).
pub const NOT_BOT: &str = "Unauthorized: not a bot";

// Problems Settings shows (`Failure::Problem`).

/// The bot's Message Content Intent is off in the Developer Portal.
pub const INTENT_OFF: &str = "intentOff";
/// The bot lacks a permission in the linked channel.
pub const MISSING_ACCESS: &str = "missingAccess";
/// Another computer posts with the same bot in the linked channel.
pub const SHARED_CHANNEL: &str = "sharedChannel";

/// A Discord 429 with a longer wait than this isn't waited on: the bridge
/// tries again on its next round instead of holding up what it sends.
pub const LONGEST_WAIT: f64 = 5.0;

/// A snowflake, from Discord's string or the bridge's number.
pub fn snow(value: &Value) -> Option<i64> {
    match value {
        Value::String(text) => text.parse().ok(),
        other => other.as_i64(),
    }
    .filter(|n| *n > 0)
}

/// When a snowflake was made, in seconds since 1970.
pub fn made_at(id: i64) -> i64 {
    ((id >> 22) + EPOCH) / 1000
}

/// Whether the bridge's flag is set: a boolean in JSON, "true" in a form.
fn flag(value: &Value) -> bool {
    value.as_bool().unwrap_or(false) || value.as_str() == Some("true")
}

fn utf16_len(text: &str) -> usize {
    text.encode_utf16().count()
}

// MARK: Markdown

/// The bridge's own words that name Telegram, as Discord's.
fn reworded(html: &str) -> &str {
    if html == messages::NOT_PICTURE {
        "Only photos and voice notes reach a session from here. That file stayed in Discord."
    } else if html == messages::PICTURE_FAILED {
        "Couldn’t get that picture from Discord."
    } else {
        html
    }
}

/// A tag of Telegram's HTML, by what Discord makes of it.
#[derive(Clone, Copy, Debug, PartialEq)]
enum Tag {
    Bold,
    Italic,
    Under,
    Strike,
    Spoiler,
    Code,
    Pre,
    Quote,
    Link,
}

enum Piece {
    Text(String),
    Open(Tag, Option<String>),
    Close(Tag),
}

fn tag_of(name: &str) -> Option<Tag> {
    Some(match name {
        "b" | "strong" => Tag::Bold,
        "i" | "em" => Tag::Italic,
        "u" | "ins" => Tag::Under,
        "s" | "strike" | "del" => Tag::Strike,
        "tg-spoiler" => Tag::Spoiler,
        "code" => Tag::Code,
        "pre" => Tag::Pre,
        "blockquote" => Tag::Quote,
        "a" => Tag::Link,
        _ => return None,
    })
}

/// An attribute's value in a tag, its entities read.
fn attribute(attrs: &str, name: &str) -> Option<String> {
    let at = attrs.find(&format!("{name}="))?;
    let rest = &attrs[at + name.len() + 1..];
    let quote = rest.chars().next()?;
    let value = if quote == '"' || quote == '\'' {
        let end = rest[1..].find(quote)?;
        &rest[1..1 + end]
    } else {
        rest.split(char::is_whitespace).next()?
    };
    Some(unescape(value))
}

fn parse_tag(inner: &str) -> Option<Piece> {
    let inner = inner.trim();
    if let Some(name) = inner.strip_prefix('/') {
        return tag_of(&name.trim().to_ascii_lowercase()).map(Piece::Close);
    }
    let (name, attrs) = inner.split_once(char::is_whitespace).unwrap_or((inner, ""));
    let tag = tag_of(&name.to_ascii_lowercase())?;
    let value = match tag {
        Tag::Link => attribute(attrs, "href"),
        // A block's language, which only a diff keeps (#497).
        Tag::Code => attribute(attrs, "class"),
        _ => None,
    };
    Some(Piece::Open(tag, value))
}

/// Telegram's entities: &lt; &gt; &amp; &quot; and numbered ones.
pub fn unescape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(amp) = rest.find('&') {
        out.push_str(&rest[..amp]);
        let tail = &rest[amp..];
        let decoded = tail.find(';').filter(|end| *end <= 10).and_then(|end| {
            let name = &tail[1..end];
            let c = match name {
                "lt" => Some('<'),
                "gt" => Some('>'),
                "amp" => Some('&'),
                "quot" => Some('"'),
                "apos" => Some('\''),
                _ => name
                    .strip_prefix('#')
                    .and_then(|n| match n.strip_prefix(['x', 'X']) {
                        Some(hex) => u32::from_str_radix(hex, 16).ok(),
                        None => n.parse().ok(),
                    })
                    .and_then(char::from_u32),
            };
            c.map(|c| (c, end))
        });
        match decoded {
            Some((c, end)) => {
                out.push(c);
                rest = &tail[end + 1..];
            }
            None => {
                out.push('&');
                rest = &tail[1..];
            }
        }
    }
    out.push_str(rest);
    out
}

fn pieces(html: &str) -> Vec<Piece> {
    let mut out = Vec::new();
    let mut text = String::new();
    let mut rest = html;
    while let Some(lt) = rest.find('<') {
        text.push_str(&rest[..lt]);
        let tail = &rest[lt..];
        if let Some(gt) = tail.find('>')
            && let Some(piece) = parse_tag(&tail[1..gt])
        {
            if !text.is_empty() {
                out.push(Piece::Text(unescape(&std::mem::take(&mut text))));
            }
            out.push(piece);
            rest = &tail[gt + 1..];
            continue;
        }
        // Not a tag Openbar writes: as it reads.
        text.push('<');
        rest = &tail[1..];
    }
    text.push_str(rest);
    if !text.is_empty() {
        out.push(Piece::Text(unescape(&text)));
    }
    out
}

/// A line that is all inline code (outside a quote, or at its start or end).
fn code_line(line: &str) -> Option<(&str, &str, &str)> {
    let (before, rest) = match line.strip_prefix("<blockquote>") {
        Some(rest) => ("<blockquote>", rest),
        None => ("", line),
    };
    let (rest, after) = match rest.strip_suffix("</blockquote>") {
        Some(rest) => (rest, "</blockquote>"),
        None => (rest, ""),
    };
    let inner = rest.strip_prefix("<code>")?.strip_suffix("</code>")?;
    (!inner.contains('<')).then_some((before, inner, after))
}

/// The agent's fenced code reaches the bridge as one `<code>` line a line
/// (`messages::markdown`): two such lines or more in a row, blank lines
/// between them too, go back into one block.
fn fences(html: &str) -> String {
    let lines: Vec<&str> = html.split('\n').collect();
    let mut out: Vec<String> = Vec::new();
    let mut i = 0;
    while i < lines.len() {
        let Some((before, _, _)) = code_line(lines[i]) else {
            out.push(lines[i].to_owned());
            i += 1;
            continue;
        };
        // The run: code lines and blank lines, from a code line to the last
        // one; a line that opens a quote only starts it, one that closes it ends it.
        let mut end = i;
        let mut j = i;
        let mut after = "";
        while j < lines.len() {
            match code_line(lines[j]) {
                Some((b, _, a)) if j == i || b.is_empty() => {
                    end = j;
                    j += 1;
                    if !a.is_empty() {
                        after = a;
                        break;
                    }
                }
                None if lines[j].is_empty() => j += 1,
                _ => break,
            }
        }
        let codes = (i..=end).filter(|k| code_line(lines[*k]).is_some()).count();
        if codes < 2 {
            out.push(lines[i].to_owned());
            i += 1;
            continue;
        }
        let inner: Vec<&str> = (i..=end)
            .map(|k| code_line(lines[k]).map_or("", |(_, inner, _)| inner))
            .collect();
        out.push(format!("{before}<pre>{}</pre>{after}", inner.join("\n")));
        i = end + 1;
    }
    out.join("\n")
}

fn urls() -> &'static regex::Regex {
    static URLS: OnceLock<regex::Regex> = OnceLock::new();
    URLS.get_or_init(|| regex::Regex::new(r#"https?://[^\s<>]*[^\s<>.,:;"')\]]"#).unwrap())
}

/// Plain text as Discord shows it: its marks escaped, a heading's `#` at a
/// line's start too. An address stays as it is, so it still opens.
pub fn escape(text: &str, line_start: bool) -> String {
    let mut out = String::with_capacity(text.len() + 8);
    let mut last = 0;
    for found in urls().find_iter(text) {
        escape_plain(
            &text[last..found.start()],
            line_start && last == 0,
            &mut out,
        );
        out.push_str(found.as_str());
        last = found.end();
    }
    escape_plain(&text[last..], line_start && last == 0, &mut out);
    out
}

fn escape_plain(text: &str, at_start: bool, out: &mut String) {
    let mut chars = text.chars().peekable();
    let mut first = at_start;
    while let Some(c) = chars.next() {
        let heading = first && (c == '#' || (c == '-' && chars.peek() == Some(&'#')));
        if heading || "\\*_~`|>[]<".contains(c) {
            out.push('\\');
        }
        out.push(c);
        first = false;
    }
}

/// Writes Discord's markdown a piece at a time, quoting the lines of a quote.
struct Writer {
    out: String,
    quote: bool,
    line_start: bool,
    /// A block ended: what follows starts on a line of its own.
    pending_break: bool,
}

impl Writer {
    /// Readies what is written next: whether it starts a line.
    fn begin_line(&mut self) -> bool {
        if self.pending_break && !self.line_start {
            self.newline();
        }
        self.pending_break = false;
        if self.line_start && self.quote {
            self.out.push_str("> ");
        }
        self.line_start
    }

    fn newline(&mut self) {
        self.out.push('\n');
        self.line_start = true;
    }

    /// Something that isn't text (a mark, a link's brackets).
    fn raw(&mut self, text: &str) {
        if text.is_empty() {
            return;
        }
        self.begin_line();
        self.out.push_str(text);
        self.line_start = false;
    }

    fn text(&mut self, text: &str) {
        for (index, line) in text.split('\n').enumerate() {
            if index > 0 {
                self.pending_break = false;
                self.newline();
            }
            if line.is_empty() {
                continue;
            }
            let at_start = self.begin_line();
            self.out.push_str(&escape(line, at_start));
            self.line_start = false;
        }
    }

    fn inline_code(&mut self, code: &str) {
        if code.is_empty() {
            return;
        }
        if code.contains('`') {
            self.raw(&format!("`` {code} ``"));
        } else {
            self.raw(&format!("`{code}`"));
        }
    }

    /// `language`: what Discord colors the block as ("diff" only).
    fn block(&mut self, code: &str, language: Option<&str>) {
        if !self.line_start {
            self.newline();
        }
        self.pending_break = false;
        let code = code.trim_matches('\n').replace("```", "`\u{200B}``");
        let fence = format!("```{}", language.unwrap_or(""));
        let lines: Vec<&str> = std::iter::once(fence.as_str())
            .chain(code.split('\n'))
            .chain(std::iter::once("```"))
            .collect();
        for (index, line) in lines.iter().enumerate() {
            if index > 0 {
                self.newline();
            }
            if self.quote {
                self.out.push_str("> ");
            }
            self.out.push_str(line);
            self.line_start = false;
        }
        self.pending_break = true;
    }
}

fn mark(tag: Tag) -> &'static str {
    match tag {
        Tag::Bold => "**",
        Tag::Italic => "*",
        Tag::Under => "__",
        Tag::Strike => "~~",
        Tag::Spoiler => "||",
        _ => "",
    }
}

fn web(href: &str) -> bool {
    (href.starts_with("https://") || href.starts_with("http://"))
        && !href.chars().any(|c| c.is_whitespace() || c == '>')
}

/// Telegram's HTML as Discord's markdown: <b> <i> <u> <s> <code> <pre>
/// <blockquote> and <a href>, its entities read and the rest escaped. Links
/// go in angle brackets, so Discord shows no preview of them.
pub fn markdown(html: &str) -> String {
    let html = fences(reworded(html));
    let mut writer = Writer {
        out: String::new(),
        quote: false,
        line_start: true,
        pending_break: false,
    };
    let mut code: Option<String> = None;
    let mut pre: Option<String> = None;
    let mut language: Option<&str> = None;
    let mut links: Vec<Option<String>> = Vec::new();
    for piece in pieces(&html) {
        match piece {
            Piece::Text(text) => match (&mut pre, &mut code) {
                (Some(block), _) => block.push_str(&text),
                (None, Some(inline)) => inline.push_str(&text),
                (None, None) => writer.text(&text),
            },
            // In a block, `<code>` is only its language: a diff's stays, for its colors.
            Piece::Open(Tag::Code, kind) if pre.is_some() => {
                if kind.is_some_and(|k| k.split_whitespace().any(|c| c == "language-diff")) {
                    language = Some("diff");
                }
            }
            Piece::Close(Tag::Code) if pre.is_some() => {}
            Piece::Open(Tag::Pre, _) => {
                pre = Some(String::new());
                language = None;
            }
            Piece::Close(Tag::Pre) => {
                if let Some(block) = pre.take() {
                    writer.block(&block, language.take());
                }
            }
            Piece::Open(Tag::Code, _) => code = Some(String::new()),
            Piece::Close(Tag::Code) => {
                if let Some(inline) = code.take() {
                    writer.inline_code(&inline);
                }
            }
            Piece::Open(Tag::Quote, _) => {
                if !writer.line_start {
                    writer.newline();
                }
                writer.pending_break = false;
                writer.quote = true;
            }
            Piece::Close(Tag::Quote) => {
                writer.quote = false;
                writer.pending_break = true;
            }
            Piece::Open(Tag::Link, href) => {
                let href = href.filter(|h| web(h));
                if href.is_some() {
                    writer.raw("[");
                }
                links.push(href);
            }
            Piece::Close(Tag::Link) => {
                if let Some(Some(href)) = links.pop() {
                    writer.raw(&format!("](<{href}>)"));
                }
            }
            Piece::Open(tag, _) | Piece::Close(tag) => writer.raw(mark(tag)),
        }
    }
    // A tag left open still shows what it held.
    if let Some(block) = pre {
        writer.block(&block, language);
    }
    if let Some(inline) = code {
        writer.inline_code(&inline);
    }
    writer.out
}

/// Where text goes: in the message itself while it fits, else whole in an
/// embed's description, so a message is never split.
pub fn fit(text: &str) -> (Option<String>, Option<String>) {
    if utf16_len(text) <= CONTENT_LIMIT {
        return (Some(text.to_owned()), None);
    }
    let (shown, left) = messages::clip(text, EMBED_LIMIT - 1);
    (None, Some(if left > 0 { shown + "…" } else { shown }))
}

// MARK: Buttons

fn clipped(text: &str, limit: usize) -> String {
    let text = text.trim();
    if text.is_empty() {
        return "·".into();
    }
    let (shown, left) = messages::clip(text, limit - 1);
    if left > 0 {
        shown + "…"
    } else {
        text.to_owned()
    }
}

/// Telegram's inline keyboard as Discord's components: its rows while they
/// fit (5 rows of 5 buttons at most), else the buttons 5 to a row, and past
/// 25 a menu (or a few) to pick from. A button's data is its `custom_id`.
pub fn components(keyboard: &Value) -> Value {
    let rows: Vec<Vec<(String, String)>> = keyboard
        .as_array()
        .into_iter()
        .flatten()
        .map(|row| {
            row.as_array()
                .into_iter()
                .flatten()
                .filter_map(|button| {
                    Some((
                        button["text"].as_str().unwrap_or("").to_owned(),
                        button["callback_data"].as_str()?.to_owned(),
                    ))
                })
                .collect::<Vec<_>>()
        })
        .filter(|row| !row.is_empty())
        .collect();
    let button = |(label, data): &(String, String)| json!({"type": 2, "style": 2, "label": clipped(label, LABEL_LIMIT), "custom_id": data});
    let row_of = |buttons: Vec<Value>| json!({"type": 1, "components": buttons});
    if rows.len() <= 5 && rows.iter().all(|r| r.len() <= 5) {
        return Value::Array(
            rows.iter()
                .map(|r| row_of(r.iter().map(button).collect()))
                .collect(),
        );
    }
    let all: Vec<(String, String)> = rows.into_iter().flatten().collect();
    if all.len() <= 25 {
        return Value::Array(
            all.chunks(5)
                .map(|r| row_of(r.iter().map(button).collect()))
                .collect(),
        );
    }
    Value::Array(
        all.chunks(25)
            .take(5)
            .enumerate()
            .map(|(index, options)| {
                row_of(vec![json!({
                    "type": 3,
                    "custom_id": format!("menu:{index}"),
                    "placeholder": "Choose…",
                    "options": options
                        .iter()
                        .map(|(label, data)| json!({"label": clipped(label, OPTION_LIMIT), "value": data}))
                        .collect::<Vec<_>>(),
                })])
            })
            .collect(),
    )
}

// MARK: Calls

/// What a call becomes on Discord's REST API.
#[derive(Clone, Debug, PartialEq)]
pub struct Request {
    pub verb: &'static str,
    pub path: String,
    pub json: Option<Value>,
}

/// What the transport knows that the call itself doesn't say.
#[derive(Clone, Debug, Default)]
pub struct Target {
    /// The channel a message is in, when its id is known (edits, deletes, reactions).
    pub channel: Option<i64>,
    /// Marks a message as this computer's, to tell another one's apart.
    pub nonce: Option<String>,
    /// The bot's application, for its commands and its interactions.
    pub app: Option<String>,
    /// The interaction a tap came with, for an answer only its person sees.
    pub token: Option<String>,
}

/// Where a message goes: its thread, else the chat.
pub fn channel_of(body: &Value) -> Option<i64> {
    snow(&body["message_thread_id"]).or_else(|| snow(&body["chat_id"]))
}

/// Discord draws a code block with room above it but none below, so buttons
/// under one would touch it. An empty line (a zero-width space, which Discord
/// doesn't trim) keeps them a line away, as the question is above the code.
fn spaced(content: String, has_buttons: bool) -> String {
    if has_buttons && content.ends_with("```") && utf16_len(&content) + 2 <= CONTENT_LIMIT {
        content + "\n\u{200B}"
    } else {
        content
    }
}

/// A sendMessage's or an edit's body as Discord's message. Never pings
/// anyone; a silent one doesn't push. An edit always says its components
/// (Discord keeps old buttons otherwise) and its embeds.
pub fn message(body: &Value, nonce: Option<&str>, edit: bool) -> Value {
    let text = body["text"].as_str().unwrap_or("");
    let words = if body["parse_mode"].as_str() == Some("HTML") {
        markdown(text)
    } else {
        escape(text, true)
    };
    let previews_off = flag(&body["link_preview_options"]["is_disabled"])
        || flag(&body["disable_web_page_preview"]);
    let mut json = json!({"allowed_mentions": {"parse": []}});
    let mut flags = 0;
    let components = components(&body["reply_markup"]["inline_keyboard"]);
    let has_buttons = components.as_array().is_some_and(|c| !c.is_empty());
    match fit(&words) {
        (Some(content), _) => {
            json["content"] = json!(spaced(content, has_buttons));
            if edit {
                json["embeds"] = json!([]);
            }
            if previews_off {
                flags |= SUPPRESS_EMBEDS;
            }
        }
        (None, Some(description)) => {
            if edit {
                json["content"] = json!("");
            }
            json["embeds"] = json!([{"description": description}]);
        }
        (None, None) => {}
    }
    if !edit && flag(&body["disable_notification"]) {
        flags |= SILENT;
    }
    if edit || flags != 0 {
        json["flags"] = json!(flags);
    }
    if edit || has_buttons {
        json["components"] = components;
    }
    if let Some(nonce) = nonce {
        json["nonce"] = json!(nonce);
    }
    json
}

/// An emoji in a reaction's address.
fn emoji_path(emoji: &str) -> String {
    emoji
        .bytes()
        .map(|b| {
            if b.is_ascii_alphanumeric() {
                (b as char).to_string()
            } else {
                format!("%{b:02X}")
            }
        })
        .collect()
}

/// A thread's name as Discord takes it.
pub fn thread_name(name: &str) -> String {
    let name = name.trim();
    let name = if name.is_empty() { "Session" } else { name };
    messages::clip(name, NAME_LIMIT).0
}

/// A public thread, made where a private one can't be.
pub fn public_thread(chat: i64, name: &str) -> Request {
    Request {
        verb: "POST",
        path: format!("/channels/{chat}/threads"),
        json: Some(json!({"name": thread_name(name), "type": PUBLIC_THREAD,
                          "auto_archive_duration": ARCHIVE_AFTER})),
    }
}

/// The commands as Discord's slash commands, in servers and in the bot's DMs.
pub fn commands(list: &Value) -> Value {
    Value::Array(
        list.as_array()
            .into_iter()
            .flatten()
            .filter_map(|c| {
                Some(json!({
                    "name": c["command"].as_str()?.to_lowercase(),
                    "description": clipped(c["description"].as_str().unwrap_or(""), 100),
                    "type": 1,
                    "contexts": [0, 1],
                    "integration_types": [0],
                }))
            })
            .collect(),
    )
}

/// What a Bot API call becomes; none for a call that needs no request
/// (getUpdates, getFile, an answer to a tap with no words).
pub fn request(method: &str, body: &Value, target: &Target) -> Option<Request> {
    let message_channel = || target.channel.or_else(|| snow(&body["chat_id"]));
    let message_id = || snow(&body["message_id"]);
    let nonce = target.nonce.as_deref();
    let (verb, path, json) = match method {
        "getMe" => ("GET", "/users/@me".to_owned(), None),
        "sendMessage" => (
            "POST",
            format!("/channels/{}/messages", channel_of(body)?),
            Some(message(body, nonce, false)),
        ),
        "editMessageText" => (
            "PATCH",
            format!(
                "/channels/{}/messages/{}",
                message_channel()?,
                message_id()?
            ),
            Some(message(body, None, true)),
        ),
        "editMessageReplyMarkup" => (
            "PATCH",
            format!(
                "/channels/{}/messages/{}",
                message_channel()?,
                message_id()?
            ),
            Some(json!({"components": components(&body["reply_markup"]["inline_keyboard"])})),
        ),
        "deleteMessage" => (
            "DELETE",
            format!(
                "/channels/{}/messages/{}",
                message_channel()?,
                message_id()?
            ),
            None,
        ),
        "sendChatAction" => (
            "POST",
            format!("/channels/{}/typing", channel_of(body)?),
            None,
        ),
        "setMessageReaction" => {
            let emoji = body["reaction"][0]["emoji"].as_str()?;
            (
                "PUT",
                format!(
                    "/channels/{}/messages/{}/reactions/{}/@me",
                    message_channel()?,
                    message_id()?,
                    emoji_path(emoji)
                ),
                None,
            )
        }
        "createForumTopic" => (
            "POST",
            format!("/channels/{}/threads", snow(&body["chat_id"])?),
            Some(
                json!({"name": thread_name(body["name"].as_str().unwrap_or("")),
                        "type": PRIVATE_THREAD, "auto_archive_duration": ARCHIVE_AFTER,
                        "invitable": true}),
            ),
        ),
        "editForumTopic" => (
            "PATCH",
            format!("/channels/{}", snow(&body["message_thread_id"])?),
            Some(json!({"name": thread_name(body["name"].as_str().unwrap_or(""))})),
        ),
        "answerCallbackQuery" => {
            let text = body["text"]
                .as_str()
                .map(str::trim)
                .filter(|t| !t.is_empty())?;
            (
                "POST",
                format!(
                    "/webhooks/{}/{}",
                    target.app.as_deref()?,
                    target.token.as_deref()?
                ),
                Some(json!({"content": escape(text, true), "flags": EPHEMERAL,
                            "allowed_mentions": {"parse": []}})),
            )
        }
        "setMyCommands" => (
            "PUT",
            format!("/applications/{}/commands", target.app.as_deref()?),
            Some(commands(&body["commands"])),
        ),
        _ => return None,
    };
    Some(Request { verb, path, json })
}

/// A call with files (sendPhoto, sendDocument, sendMediaGroup) as one
/// Discord message: where it goes, its `payload_json`, and its files.
#[derive(Clone, Debug, PartialEq)]
pub struct Form {
    pub channel: i64,
    pub payload: Value,
    pub files: Vec<Upload>,
}

pub fn form(fields: &[(String, String)], files: &[Upload], nonce: Option<&str>) -> Option<Form> {
    let field = |name: &str| {
        fields
            .iter()
            .find(|(k, _)| k == name)
            .map(|(_, v)| v.as_str())
    };
    let channel = field("message_thread_id")
        .or(field("chat_id"))
        .and_then(|v| v.parse::<i64>().ok())
        .filter(|n| *n > 0)?;
    let files: Vec<Upload> = files
        .iter()
        .take(10)
        .enumerate()
        .map(|(index, file)| Upload {
            field: format!("files[{index}]"),
            ..file.clone()
        })
        .collect();
    let attachments: Vec<Value> = files
        .iter()
        .enumerate()
        .map(|(index, file)| json!({"id": index, "filename": file.name}))
        .collect();
    let mut payload = json!({"attachments": attachments, "allowed_mentions": {"parse": []}});
    if let Some(caption) = field("caption").filter(|c| !c.trim().is_empty()) {
        let words = if field("parse_mode") == Some("HTML") {
            markdown(caption)
        } else {
            escape(caption, true)
        };
        payload["content"] = json!(messages::clip(&words, CONTENT_LIMIT).0);
    }
    if field("disable_notification") == Some("true") {
        payload["flags"] = json!(SILENT);
    }
    if let Some(nonce) = nonce {
        payload["nonce"] = json!(nonce);
    }
    Some(Form {
        channel,
        payload,
        files,
    })
}

// MARK: Errors

/// What a failed call was about, so its error means the right thing.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Scope {
    /// The linked channel (or DM) itself.
    Chat,
    /// A session's thread.
    Thread,
    /// A message: an edit, a delete, a reaction.
    Message,
    Other,
}

impl Scope {
    #[cfg(test)]
    pub fn from_name(name: &str) -> Scope {
        match name {
            "chat" => Scope::Chat,
            "thread" => Scope::Thread,
            "message" => Scope::Message,
            _ => Scope::Other,
        }
    }
}

/// How long Discord asks to wait, in seconds: its body's, else its header's.
pub fn retry_after(body: &Value, header: Option<&str>) -> f64 {
    body["retry_after"]
        .as_f64()
        .or_else(|| header.and_then(|h| h.trim().parse().ok()))
        .unwrap_or(5.0)
        .max(0.0)
}

/// What a Discord error means for the bridge: one of the fixed words it
/// acts on, never Discord's own (the bridge reads "thread" and "chat not
/// found" in them).
pub fn failure(status: u16, body: &Value, scope: Scope, retry_header: Option<&str>) -> Failure {
    let code = body["code"].as_u64().unwrap_or(0);
    let refused = |words: &str| Failure::Refused(words.to_owned());
    match (status, code) {
        (401, _) => Failure::Unauthorized,
        (429, _) | (_, 20028) => {
            let wait = retry_after(body, retry_header);
            if wait > LONGEST_WAIT {
                Failure::Network
            } else {
                Failure::TooMany((wait.ceil() as u64).max(1))
            }
        }
        (500..=599, _) | (0..=399, _) => Failure::Network,
        (_, 50013) => Failure::Problem(MISSING_ACCESS.into()),
        (_, 50007) => refused(BLOCKED),
        (_, 10003 | 50001) => match scope {
            Scope::Thread => refused(THREAD_GONE),
            Scope::Chat => refused(CHAT_GONE),
            Scope::Message => refused(MESSAGE_GONE),
            Scope::Other if code == 50001 => Failure::Problem(MISSING_ACCESS.into()),
            Scope::Other => refused(REFUSED),
        },
        (_, 10008) => refused(MESSAGE_GONE),
        (_, 50083) => refused(ARCHIVED),
        (_, 160005) => refused(LOCKED),
        (413, _) | (_, 40005) => refused(TOO_BIG),
        (_, 50006) => refused(EMPTY),
        (_, 50024) => refused(NOT_FORUM),
        (_, 10062) => refused(QUERY_OLD),
        (_, 50035) => refused(INVALID),
        _ => refused(REFUSED),
    }
}

// MARK: Events

/// What the transport knows when an event comes, that the event doesn't say.
#[derive(Clone, Debug, Default)]
pub struct Seen {
    /// The bot's own user, whose mention is taken out of what is written.
    pub bot: Option<i64>,
    /// The parent channel, when the event came from a thread of a text
    /// channel: the thread is then a thread of the chat.
    pub parent: Option<i64>,
    /// A message the person's next one answers (a prompt that asked for it),
    /// when it says no other.
    pub sticky: Option<i64>,
}

/// The pictures a session can take, as the bridge's photos.
const PHOTO_TYPES: [&str; 5] = [
    "image/png",
    "image/jpeg",
    "image/gif",
    "image/webp",
    "image/bmp",
];

/// The person as Telegram names them: `username` for Settings, the name
/// they show as for the rest.
fn person(user: &Value) -> Value {
    let username = user["username"].as_str().unwrap_or("");
    let shown = user["global_name"]
        .as_str()
        .filter(|n| !n.trim().is_empty())
        .unwrap_or(username);
    json!({
        "id": snow(&user["id"]),
        "is_bot": user["bot"].as_bool().unwrap_or(false),
        "username": username,
        "first_name": shown,
    })
}

/// Where an event happened, as Telegram puts it: the chat, and the thread in it.
fn place(channel: i64, seen: &Seen, into: &mut Value) {
    match seen.parent {
        Some(parent) => {
            into["chat"] = json!({"id": parent, "type": "private"});
            into["message_thread_id"] = json!(channel);
            into["is_topic_message"] = json!(true);
        }
        None => into["chat"] = json!({"id": channel, "type": "private"}),
    }
}

/// What is written, the bot's mention left out (linking writes `@bot CODE`).
fn without_mention(content: &str, bot: Option<i64>) -> String {
    let Some(bot) = bot else {
        return content.trim().to_owned();
    };
    content
        .replace(&format!("<@{bot}>"), "")
        .replace(&format!("<@!{bot}>"), "")
        .trim()
        .to_owned()
}

/// One attachment as Telegram's: a photo of a kind a session can take, a
/// voice message, or a file.
fn attachment(file: &Value, voice: bool) -> (&'static str, Value) {
    let url = file["url"].as_str().unwrap_or("");
    let kind = file["content_type"]
        .as_str()
        .unwrap_or("")
        .split(';')
        .next()
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    let size = file["size"].as_u64();
    if voice {
        return (
            "voice",
            json!({"file_id": url, "duration": file["duration_secs"].as_f64().unwrap_or(0.0).round() as u64,
                   "mime_type": kind, "file_size": size}),
        );
    }
    if PHOTO_TYPES.contains(&kind.as_str()) {
        return (
            "photo",
            json!([{"file_id": url, "file_unique_id": file["id"], "width": file["width"].as_u64().unwrap_or(0),
                    "height": file["height"].as_u64().unwrap_or(0), "file_size": size}]),
        );
    }
    (
        "document",
        json!({"file_id": url, "file_name": file["filename"], "mime_type": kind, "file_size": size}),
    )
}

/// A MESSAGE_CREATE as the Telegram messages it reads as: one, or one per
/// file sharing a `media_group_id` (an album, its words with the first and
/// only the first carrying the message's id, so a 👍 goes once). Only
/// what people write counts (types 0 and 19); a bot's or a webhook's
/// message says it is a bot's.
pub fn messages_of(d: &Value, seen: &Seen) -> Vec<Value> {
    let kind = d["type"].as_u64().unwrap_or(0);
    let (Some(id), Some(channel)) = (snow(&d["id"]), snow(&d["channel_id"])) else {
        return Vec::new();
    };
    if kind != 0 && kind != 19 {
        return Vec::new();
    }
    let mut from = person(&d["author"]);
    if !d["webhook_id"].is_null() {
        from["is_bot"] = json!(true);
    }
    let mut base = json!({"message_id": id, "date": made_at(id), "from": from});
    place(channel, seen, &mut base);
    let reference = &d["message_reference"];
    let reply = snow(&reference["message_id"])
        .filter(|_| reference["type"].as_u64().unwrap_or(0) == 0)
        .or(seen.sticky);
    if let Some(reply) = reply {
        base["reply_to_message"] = json!({"message_id": reply});
    }
    let text = without_mention(d["content"].as_str().unwrap_or(""), seen.bot);
    let voice = d["flags"].as_u64().unwrap_or(0) & VOICE_MESSAGE != 0;
    let files: Vec<(&str, Value)> = d["attachments"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|f| f["url"].as_str().is_some_and(|u| !u.is_empty()))
        .map(|f| attachment(f, voice))
        .collect();
    if files.is_empty() {
        base["text"] = json!(text);
        return vec![base];
    }
    let group = (files.len() > 1).then(|| id.to_string());
    files
        .into_iter()
        .enumerate()
        .map(|(index, (kind, file))| {
            let mut message = base.clone();
            message[kind] = file;
            if let Some(group) = &group {
                message["media_group_id"] = json!(group);
            }
            if index == 0 {
                if !text.is_empty() {
                    message["caption"] = json!(text);
                }
            } else if let Some(fields) = message.as_object_mut() {
                fields.remove("message_id");
                fields.remove("reply_to_message");
            }
            message
        })
        .collect()
}

/// An INTERACTION_CREATE as an update: a tap on a button (or a pick in a
/// menu) as a `callback_query`, a slash command as the message `/name`.
/// The transport answers Discord itself, at once.
pub fn interaction_of(d: &Value, seen: &Seen) -> Option<Value> {
    let user = if d["member"]["user"].is_object() {
        &d["member"]["user"]
    } else {
        &d["user"]
    };
    let channel = snow(&d["channel_id"]).or_else(|| snow(&d["channel"]["id"]))?;
    let id = snow(&d["id"])?;
    match d["type"].as_u64()? {
        // A button, or a menu.
        3 => {
            let data = &d["data"];
            let picked = if data["component_type"].as_u64() == Some(3) {
                data["values"][0].as_str()
            } else {
                data["custom_id"].as_str()
            }?;
            let mut message = json!({"message_id": snow(&d["message"]["id"])?});
            place(channel, seen, &mut message);
            Some(
                json!({"callback_query": {"id": id.to_string(), "from": person(user),
                        "message": message, "data": picked, "chat_instance": ""}}),
            )
        }
        // A slash command.
        2 => {
            let name = d["data"]["name"].as_str()?;
            let mut message = json!({"message_id": id, "date": made_at(id),
                                     "from": person(user), "text": format!("/{name}")});
            place(channel, seen, &mut message);
            Some(json!({"message": message}))
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cases() -> Value {
        serde_json::from_str(include_str!("../discord_cases.json")).unwrap()
    }

    fn section(name: &str) -> Vec<Value> {
        let cases = cases();
        assert!(
            cases[name]["about"].as_str().is_some_and(|a| !a.is_empty()),
            "section {name} says what it is"
        );
        cases[name]["cases"].as_array().unwrap().clone()
    }

    fn name(case: &Value) -> &str {
        case["name"].as_str().unwrap_or("?")
    }

    #[test]
    fn telegrams_html_reads_as_discords_markdown() {
        let cases = section("html");
        for case in &cases {
            assert_eq!(
                markdown(case["html"].as_str().unwrap()),
                case["expect"].as_str().unwrap(),
                "html {}",
                name(case)
            );
        }
        assert!(cases.len() >= 12, "{}", cases.len());
    }

    #[test]
    fn keyboards_become_components() {
        let cases = section("keyboards");
        for case in &cases {
            assert_eq!(
                components(&case["keyboard"]),
                case["expect"],
                "keyboard {}",
                name(case)
            );
        }
        assert!(cases.len() >= 4, "{}", cases.len());
    }

    fn target(context: &Value) -> Target {
        Target {
            channel: snow(&context["channel"]),
            nonce: context["nonce"].as_str().map(str::to_owned),
            app: context["app"].as_str().map(str::to_owned),
            token: context["token"].as_str().map(str::to_owned),
        }
    }

    #[test]
    fn calls_become_requests() {
        let cases = section("requests");
        for case in &cases {
            let got = request(
                case["method"].as_str().unwrap(),
                &case["body"],
                &target(&case["context"]),
            );
            let expect = &case["expect"];
            match got {
                None => assert!(expect.is_null(), "request {} made nothing", name(case)),
                Some(got) => {
                    assert_eq!(got.verb, expect["verb"], "verb of {}", name(case));
                    assert_eq!(got.path, expect["path"], "path of {}", name(case));
                    assert_eq!(
                        got.json.unwrap_or(Value::Null),
                        expect["json"],
                        "json of {}",
                        name(case)
                    );
                }
            }
        }
        assert!(cases.len() >= 15, "{}", cases.len());
    }

    #[test]
    fn calls_with_files_become_one_message() {
        let cases = section("uploads");
        for case in &cases {
            let fields: Vec<(String, String)> = case["fields"]
                .as_array()
                .unwrap()
                .iter()
                .map(|p| {
                    (
                        p[0].as_str().unwrap().to_owned(),
                        p[1].as_str().unwrap().to_owned(),
                    )
                })
                .collect();
            let files: Vec<Upload> = case["files"]
                .as_array()
                .unwrap()
                .iter()
                .map(|f| Upload {
                    field: f["field"].as_str().unwrap().into(),
                    name: f["name"].as_str().unwrap().into(),
                    mime: f["mime"].as_str().unwrap().into(),
                    data: vec![1, 2, 3],
                })
                .collect();
            let made = form(&fields, &files, case["context"]["nonce"].as_str()).unwrap();
            let expect = &case["expect"];
            assert_eq!(
                made.channel,
                expect["channel"].as_i64().unwrap(),
                "{}",
                name(case)
            );
            assert_eq!(made.payload, expect["payload"], "payload of {}", name(case));
            let parts: Vec<&str> = made.files.iter().map(|f| f.field.as_str()).collect();
            assert_eq!(json!(parts), expect["parts"], "parts of {}", name(case));
        }
        assert!(cases.len() >= 3, "{}", cases.len());
    }

    fn seen(context: &Value) -> Seen {
        Seen {
            bot: snow(&context["bot"]),
            parent: snow(&context["parent"]),
            sticky: snow(&context["sticky"]),
        }
    }

    #[test]
    fn events_become_updates() {
        let cases = section("events");
        for case in &cases {
            let d = &case["d"];
            let got = match case["type"].as_str().unwrap() {
                "MESSAGE_CREATE" => messages_of(d, &seen(&case["context"]))
                    .into_iter()
                    .map(|m| json!({"message": m}))
                    .collect::<Vec<_>>(),
                "INTERACTION_CREATE" => interaction_of(d, &seen(&case["context"]))
                    .into_iter()
                    .collect(),
                other => panic!("unknown event {other}"),
            };
            assert_eq!(json!(got), case["expect"], "event {}", name(case));
        }
        assert!(cases.len() >= 10, "{}", cases.len());
    }

    #[test]
    fn discords_errors_read_as_the_bridges_failures() {
        use super::super::super::bridge::{blocked, lost_thread};
        let cases = section("errors");
        for case in &cases {
            let got = failure(
                case["status"].as_u64().unwrap() as u16,
                &case["body"],
                Scope::from_name(case["scope"].as_str().unwrap_or("other")),
                case["retryAfterHeader"].as_str(),
            );
            let expect = &case["expect"];
            let (kind, words, wait) = match &got {
                Failure::Unauthorized => ("unauthorized", None, None),
                Failure::Conflict => ("conflict", None, None),
                Failure::TooMany(wait) => ("tooMany", None, Some(*wait)),
                Failure::Refused(words) => ("refused", Some(words.clone()), None),
                Failure::Problem(code) => ("problem", Some(code.clone()), None),
                Failure::Network => ("network", None, None),
            };
            assert_eq!(kind, expect["failure"], "failure of {}", name(case));
            if let Some(expected) = expect["words"].as_str() {
                assert_eq!(words.as_deref(), Some(expected), "words of {}", name(case));
            }
            if let Some(expected) = expect["wait"].as_u64() {
                assert_eq!(wait, Some(expected), "wait of {}", name(case));
            }
            let refused = words.filter(|_| kind == "refused").unwrap_or_default();
            assert_eq!(
                kind == "refused" && lost_thread(&refused),
                expect["lostThread"].as_bool().unwrap(),
                "lost_thread of {}",
                name(case)
            );
            assert_eq!(
                kind == "refused" && blocked(&refused),
                expect["blocked"].as_bool().unwrap(),
                "blocked of {}",
                name(case)
            );
        }
        assert!(cases.len() >= 14, "{}", cases.len());
    }

    #[test]
    fn a_long_message_goes_whole_in_an_embed() {
        let cases = section("long");
        for case in &cases {
            let text = case["repeat"]
                .as_str()
                .unwrap()
                .repeat(case["times"].as_u64().unwrap() as usize);
            let body = json!({"chat_id": 5, "text": text, "parse_mode": "HTML",
                              "link_preview_options": {"is_disabled": true}});
            let made = message(&body, None, case["edit"].as_bool().unwrap_or(false));
            let expect = &case["expect"];
            assert_eq!(
                made["content"].as_str().map(utf16_len),
                expect["contentLength"].as_u64().map(|n| n as usize),
                "content of {}",
                name(case)
            );
            assert_eq!(
                made["embeds"][0]["description"].as_str().map(utf16_len),
                expect["embedLength"].as_u64().map(|n| n as usize),
                "embed of {}",
                name(case)
            );
            assert_eq!(made["flags"], expect["flags"], "flags of {}", name(case));
        }
        assert!(cases.len() >= 3, "{}", cases.len());
    }

    #[test]
    fn snowflakes_say_when_they_were_made() {
        // Discord's own example.
        assert_eq!(made_at(175928847299117063), 1_462_015_105);
        assert_eq!(snow(&json!("175928847299117063")), Some(175928847299117063));
        assert_eq!(snow(&json!(42)), Some(42));
        assert_eq!(snow(&json!("x")), None);
        assert_eq!(snow(&json!(0)), None);
    }
}
