// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

//! The RSS section's feeds, posts and what reading them means
//! (NotchRSSSupport.swift): RSS 2.0, RSS 1.0, Atom and JSON Feed through
//! feed-rs, a site's page leading to its feeds, OPML both ways, and what is
//! kept between checks. Pure, so the tests need no network.

use std::collections::{BTreeSet, HashMap, HashSet};
use std::sync::LazyLock;

use regex::Regex;
use serde::{Deserialize, Serialize};
use url::Url;

/// Posts kept per feed, newest first.
pub const ITEMS_PER_FEED: usize = 50;
/// A feed or page larger than this is not read.
pub const MAXIMUM_SIZE: usize = 5 << 20;

/// Why a feed's last check failed; the page picks the words.
#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", tag = "kind")]
pub enum Problem {
    Unreachable,
    Status { code: u16 },
    NotFeed,
}

#[derive(Clone, Debug, Default, Deserialize, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Feed {
    pub id: String,
    /// The feed itself, after a site's address led to it.
    pub url: String,
    /// The person's own name for it; empty keeps the feed's.
    #[serde(default)]
    pub name: String,
    /// What the feed calls itself.
    #[serde(default)]
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub site: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub icon: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub etag: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub last_modified: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub problem: Option<Problem>,
    /// Milliseconds since 1970, the last check.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub checked: Option<f64>,
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Item {
    /// The feed's id and the post's own key, so two feeds never share one.
    pub id: String,
    pub feed: String,
    pub title: String,
    pub link: String,
    /// Milliseconds since 1970: published, or first seen for a post that does not say.
    pub date: f64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub image: Option<String>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct ParsedItem {
    pub key: String,
    pub title: String,
    pub link: String,
    pub date: Option<f64>,
    pub image: Option<String>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct ParsedFeed {
    pub title: String,
    pub site: Option<String>,
    pub icon: Option<String>,
    pub items: Vec<ParsedItem>,
}

/// What an address answered with: a feed, or a page that may name some.
#[derive(Clone, Debug, PartialEq)]
pub enum Document {
    Feed(ParsedFeed),
    Page(Vec<String>),
    Junk,
}

// MARK: Addresses

/// What the person typed, as a web address: a bare host gets https, and
/// feed: and feed:// become https too. None for anything else.
pub fn address(typed: &str) -> Option<Url> {
    let mut text = typed.trim().to_string();
    if text.is_empty() || text.contains(char::is_whitespace) {
        return None;
    }
    let lower = text.to_ascii_lowercase();
    if lower.starts_with("feed://") {
        text = format!("https://{}", &text[7..]);
    } else if lower.starts_with("feed:") {
        text = text[5..].to_string();
    }
    let lower = text.to_ascii_lowercase();
    if !lower.starts_with("http://") && !lower.starts_with("https://") {
        if text.contains("://") {
            return None;
        }
        text = format!("https://{text}");
    }
    let url = Url::parse(&text).ok()?;
    if !matches!(url.scheme(), "http" | "https") || url.host_str().is_none_or(str::is_empty) {
        return None;
    }
    Some(url)
}

/// Two addresses for the same feed: the host's case, a trailing slash and http/https aside.
pub fn same_feed(a: &str, b: &str) -> bool {
    fn key(s: &str) -> String {
        match Url::parse(s) {
            Ok(url) => format!(
                "{}{}{}",
                url.host_str().unwrap_or_default().to_ascii_lowercase(),
                url.path().trim_end_matches('/'),
                url.query().map(|q| format!("?{q}")).unwrap_or_default()
            ),
            Err(_) => s.to_ascii_lowercase(),
        }
    }
    key(a) == key(b)
}

/// `link` read against `base`, kept only when it is a web address.
pub fn resolve(link: Option<&str>, base: Option<&Url>) -> Option<String> {
    let text = link?.trim();
    if text.is_empty() {
        return None;
    }
    let url = match base {
        Some(base) => base.join(text).ok()?,
        None => Url::parse(text).ok()?,
    };
    matches!(url.scheme(), "http" | "https").then(|| url.to_string())
}

// MARK: Reading

/// Reads what an address answered: JSON Feed, RSS or Atom, or a page whose
/// `<link rel="alternate">` names feeds.
pub fn document(body: &[u8], base: &str) -> Document {
    let base_url = Url::parse(base).ok();
    let parser = feed_rs::parser::Builder::new().base_uri(Some(base)).build();
    if let Ok(feed) = parser.parse(body) {
        return Document::Feed(parsed(feed, base_url.as_ref()));
    }
    let page = String::from_utf8_lossy(body);
    let head: String = page
        .trim_start_matches('\u{feff}')
        .trim_start()
        .chars()
        .take(2048)
        .collect::<String>()
        .to_ascii_lowercase();
    if head.starts_with('{') || head.starts_with('[') {
        return Document::Junk;
    }
    let named = alternates(&page, base_url.as_ref());
    if !named.is_empty() || head.contains("<html") || head.contains("<!doctype html") {
        return Document::Page(named);
    }
    Document::Junk
}

fn parsed(feed: feed_rs::model::Feed, base: Option<&Url>) -> ParsedFeed {
    let site = feed
        .links
        .iter()
        .find(|l| l.rel.as_deref().is_none_or(|r| r == "alternate"))
        .and_then(|l| resolve(Some(&l.href), base));
    let icon = feed
        .icon
        .as_ref()
        .or(feed.logo.as_ref())
        .and_then(|i| resolve(Some(&i.uri), base));
    let mut items = Vec::new();
    for entry in feed.entries {
        let link = entry
            .links
            .iter()
            .find(|l| l.rel.as_deref().is_none_or(|r| r == "alternate"))
            .or(entry.links.first())
            .and_then(|l| resolve(Some(&l.href), base))
            .or_else(|| (entry.id.starts_with("http")).then(|| entry.id.clone()));
        let Some(link) = link else { continue };
        let item_base = Url::parse(&link).ok();
        let html = entry
            .content
            .as_ref()
            .and_then(|c| c.body.clone())
            .unwrap_or_default();
        let summary = entry
            .summary
            .as_ref()
            .map(|s| s.content.clone())
            .unwrap_or_default();
        let mut title = entry
            .title
            .as_ref()
            .map(|t| plain_text(&t.content))
            .unwrap_or_default();
        if title.is_empty() {
            title = headline(&plain_text(if summary.is_empty() {
                &html
            } else {
                &summary
            }));
        }
        let image = media_image(&entry, base)
            .or_else(|| {
                entry
                    .links
                    .iter()
                    .find(|l| {
                        l.rel.as_deref() == Some("enclosure")
                            && l.media_type
                                .as_deref()
                                .is_some_and(|t| t.starts_with("image/"))
                    })
                    .and_then(|l| resolve(Some(&l.href), base))
            })
            .or_else(|| {
                first_image(
                    if html.is_empty() { &summary } else { &html },
                    item_base.as_ref(),
                )
            });
        let key = if entry.id.is_empty() {
            link.clone()
        } else {
            entry.id.clone()
        };
        items.push(ParsedItem {
            key,
            title,
            link,
            date: entry
                .published
                .as_ref()
                .or(entry.updated.as_ref())
                .map(|at| at.timestamp().as_millisecond() as f64),
            image,
        });
    }
    ParsedFeed {
        title: feed
            .title
            .map(|t| plain_text(&t.content))
            .unwrap_or_default(),
        site,
        icon,
        items,
    }
}

const IMAGE_ENDINGS: [&str; 7] = [".jpg", ".jpeg", ".png", ".gif", ".webp", ".avif", ".svg"];

/// media:thumbnail first, then media:content or an enclosure that is a picture.
fn media_image(entry: &feed_rs::model::Entry, base: Option<&Url>) -> Option<String> {
    for media in &entry.media {
        if let Some(thumbnail) = media.thumbnails.first()
            && let Some(found) = resolve(Some(&thumbnail.image.uri), base)
        {
            return Some(found);
        }
    }
    for media in &entry.media {
        for content in &media.content {
            let Some(url) = content.url.as_ref() else {
                continue;
            };
            let typed = content
                .content_type
                .as_ref()
                .is_some_and(|t| t.to_string().starts_with("image/"));
            let path = url.path().to_ascii_lowercase();
            if (typed
                || (content.content_type.is_none()
                    && IMAGE_ENDINGS.iter().any(|e| path.ends_with(e))))
                && let Some(found) = resolve(Some(url.as_str()), base)
            {
                return Some(found);
            }
        }
    }
    None
}

static LINK_TAG: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)<link\b[^>]*>").unwrap());
static IMG_TAG: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)<img\b[^>]*>").unwrap());
static ATTRIBUTE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r#"([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#).unwrap()
});
static MARKUP: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"<[^>]*>").unwrap());

pub fn attributes(tag: &str) -> HashMap<String, String> {
    let mut out = HashMap::new();
    for found in ATTRIBUTE.captures_iter(tag) {
        let value = found
            .get(2)
            .or(found.get(3))
            .or(found.get(4))
            .map(|m| m.as_str().to_string())
            .unwrap_or_default();
        out.entry(found[1].to_ascii_lowercase()).or_insert(value);
    }
    out
}

/// The feeds a page names in its head, in its order.
pub fn alternates(page: &str, base: Option<&Url>) -> Vec<String> {
    const TYPES: [&str; 5] = [
        "application/rss+xml",
        "application/atom+xml",
        "application/feed+json",
        "application/rdf+xml",
        "application/json",
    ];
    let mut found: Vec<String> = Vec::new();
    for tag in LINK_TAG.find_iter(page) {
        let attributes = attributes(tag.as_str());
        let rel = attributes
            .get("rel")
            .map(|r| r.to_ascii_lowercase())
            .unwrap_or_default();
        let kind = attributes
            .get("type")
            .map(|t| t.to_ascii_lowercase())
            .unwrap_or_default();
        if !rel.split_whitespace().any(|r| r == "alternate")
            || !TYPES.iter().any(|t| kind.starts_with(t))
        {
            continue;
        }
        let href = attributes.get("href").map(|h| decode_entities(h));
        if let Some(url) = resolve(href.as_deref(), base)
            && !found.contains(&url)
        {
            found.push(url);
        }
    }
    found
}

/// The first picture in a post's HTML, for feeds with no media of their own.
pub fn first_image(html: &str, base: Option<&Url>) -> Option<String> {
    for tag in IMG_TAG.find_iter(html).take(5) {
        let attributes = attributes(tag.as_str());
        // Tracking pixels and emoji are not a post's picture.
        if attributes
            .get("width")
            .and_then(|w| w.parse::<u32>().ok())
            .is_some_and(|w| w < 32)
        {
            continue;
        }
        let src = attributes.get("src").map(|s| decode_entities(s));
        if let Some(found) = resolve(src.as_deref(), base) {
            return Some(found);
        }
    }
    None
}

// MARK: Text

/// Markup taken out, entities read and spaces folded, for a title.
pub fn plain_text(text: &str) -> String {
    let stripped = if text.contains('<') {
        MARKUP.replace_all(text, " ").into_owned()
    } else {
        text.to_string()
    };
    decode_entities(&stripped)
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

pub fn decode_entities(text: &str) -> String {
    if !text.contains('&') {
        return text.to_string();
    }
    let named = |name: &str| -> Option<&'static str> {
        Some(match name {
            "amp" => "&",
            "lt" => "<",
            "gt" => ">",
            "quot" => "\"",
            "apos" => "'",
            "nbsp" => " ",
            "hellip" => "…",
            "mdash" => "—",
            "ndash" => "–",
            "lsquo" => "‘",
            "rsquo" => "’",
            "ldquo" => "“",
            "rdquo" => "”",
            "laquo" => "«",
            "raquo" => "»",
            "copy" => "©",
            _ => return None,
        })
    };
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(amp) = rest.find('&') {
        out.push_str(&rest[..amp]);
        let after = &rest[amp + 1..];
        let window: String = after.chars().take(12).collect();
        if let Some(semi) = window.find(';') {
            let name = &after[..semi];
            let value = if let Some(hex) = name.strip_prefix("#x").or(name.strip_prefix("#X")) {
                u32::from_str_radix(hex, 16)
                    .ok()
                    .and_then(char::from_u32)
                    .map(String::from)
            } else if let Some(decimal) = name.strip_prefix('#') {
                decimal
                    .parse::<u32>()
                    .ok()
                    .and_then(char::from_u32)
                    .map(String::from)
            } else {
                named(name).map(String::from)
            };
            if let Some(value) = value {
                out.push_str(&value);
                rest = &after[semi + 1..];
                continue;
            }
        }
        out.push('&');
        rest = after;
    }
    out.push_str(rest);
    out
}

/// A post with no title shows the start of its text.
pub fn headline(text: &str) -> String {
    if text.chars().count() > 140 {
        let mut short: String = text.chars().take(139).collect();
        short.push('…');
        short
    } else {
        text.to_string()
    }
}

// MARK: Keeping posts

/// The posts a check read, ready to keep: one per key, newest first, a post
/// that names no date keeping the moment it was first seen (and the feed's
/// own order among those seen at once).
pub fn merge(parsed: &[ParsedItem], feed: &str, previous: &[Item], now: f64) -> Vec<Item> {
    let before: HashMap<&str, &Item> = previous.iter().map(|i| (i.id.as_str(), i)).collect();
    let mut seen = HashSet::new();
    let mut out: Vec<Item> = Vec::new();
    for (index, post) in parsed.iter().enumerate() {
        let id = format!("{feed}\u{1f}{}", post.key);
        if !seen.insert(id.clone()) {
            continue;
        }
        let date = post
            .date
            .or_else(|| before.get(id.as_str()).map(|i| i.date))
            .unwrap_or(now - index as f64 * 1000.0);
        out.push(Item {
            id,
            feed: feed.to_string(),
            title: post.title.clone(),
            link: post.link.clone(),
            date,
            image: post.image.clone(),
        });
    }
    out.sort_by(|a, b| b.date.total_cmp(&a.date));
    out.truncate(ITEMS_PER_FEED);
    out
}

/// Read marks for posts no feed still lists are let go.
pub fn prune(read: &BTreeSet<String>, items: &[Item]) -> BTreeSet<String> {
    let known: HashSet<&str> = items.iter().map(|i| i.id.as_str()).collect();
    read.iter()
        .filter(|id| known.contains(id.as_str()))
        .cloned()
        .collect()
}

// MARK: OPML

#[derive(Clone, Debug, PartialEq)]
pub struct Outline {
    pub url: String,
    pub title: String,
    pub site: Option<String>,
}

/// Every outline with an `xmlUrl`, folders flattened, in the file's order.
pub fn outlines(opml: &[u8]) -> Vec<Outline> {
    use quick_xml::XmlVersion;
    use quick_xml::events::Event;
    let mut reader = quick_xml::Reader::from_reader(opml);
    let mut buffer = Vec::new();
    let mut found = Vec::new();
    loop {
        match reader.read_event_into(&mut buffer) {
            Ok(Event::Start(element)) | Ok(Event::Empty(element))
                if element
                    .local_name()
                    .as_ref()
                    .eq_ignore_ascii_case("outline") =>
            {
                let mut attributes: HashMap<String, String> = HashMap::new();
                for attribute in element.attributes().flatten() {
                    let key = attribute.key.local_name().as_ref().to_ascii_lowercase();
                    let value = attribute
                        .normalized_value(XmlVersion::Implicit1_0)
                        .map(|v| v.into_owned())
                        .unwrap_or_else(|_| attribute.value.to_string());
                    attributes.entry(key).or_insert(value);
                }
                if let Some(url) = attributes.get("xmlurl").and_then(|u| address(u)) {
                    let title = attributes
                        .get("title")
                        .or(attributes.get("text"))
                        .map(|t| t.trim().to_string())
                        .unwrap_or_default();
                    found.push(Outline {
                        url: url.to_string(),
                        title,
                        site: attributes.get("htmlurl").cloned(),
                    });
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
        buffer.clear();
    }
    found
}

fn escape(s: &str) -> String {
    s.replace('&', "&amp;")
        .replace('"', "&quot;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
}

pub fn display_name(feed: &Feed) -> String {
    let own = feed.name.trim();
    if !own.is_empty() {
        return own.to_string();
    }
    if !feed.title.is_empty() {
        return feed.title.clone();
    }
    Url::parse(&feed.url)
        .ok()
        .and_then(|u| u.host_str().map(str::to_string))
        .unwrap_or_else(|| feed.url.clone())
}

pub fn opml(feeds: &[Feed]) -> String {
    let mut lines = vec![
        r#"<?xml version="1.0" encoding="UTF-8"?>"#.to_string(),
        r#"<opml version="2.0">"#.to_string(),
        "  <head><title>Openbar RSS</title></head>".to_string(),
        "  <body>".to_string(),
    ];
    for feed in feeds {
        let name = escape(&display_name(feed));
        let site = feed
            .site
            .as_ref()
            .map(|s| format!(r#" htmlUrl="{}""#, escape(s)))
            .unwrap_or_default();
        lines.push(format!(
            r#"    <outline type="rss" text="{name}" title="{name}" xmlUrl="{}"{site}/>"#,
            escape(&feed.url)
        ));
    }
    lines.push("  </body>".to_string());
    lines.push("</opml>".to_string());
    lines.push(String::new());
    lines.join("\n")
}
