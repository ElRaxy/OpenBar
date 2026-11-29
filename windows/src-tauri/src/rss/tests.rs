// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

//! The same feeds as NotchRSSTests.swift: the four formats, a site's page
//! leading to its feeds, OPML both ways, and what is kept between checks.

use std::collections::BTreeSet;

use super::model::*;
use super::{Checked, State, Stored, apply, due};

const RSS2: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/" xmlns:atom="http://www.w3.org/2005/Atom">
<channel>
  <title>Example &amp; Co</title>
  <link>https://example.com/</link>
  <atom:link href="https://example.com/feed.xml" rel="self" type="application/rss+xml"/>
  <image><url>https://example.com/logo.png</url><title>Logo title</title><link>https://example.com/</link></image>
  <item>
    <title>First &lt;b&gt;post&lt;/b&gt;</title>
    <link>https://example.com/1</link>
    <guid isPermaLink="false">post-1</guid>
    <pubDate>Sat, 28 Nov 2026 10:00:00 GMT</pubDate>
    <media:thumbnail url="https://cdn.example.com/1.jpg"/>
  </item>
  <item>
    <title>Second</title>
    <link>/2</link>
    <pubDate>Fri, 27 Nov 2026 09:30:00 +0100</pubDate>
    <enclosure url="https://cdn.example.com/2.png" type="image/png" length="1"/>
  </item>
  <item>
    <link>https://example.com/3</link>
    <description><![CDATA[<p>No title here, only <b>text</b> and <img src="/pics/3.webp" width="600"></p>]]></description>
    <pubDate>Thu, 26 Nov 2026 08:00:00 EST</pubDate>
  </item>
</channel>
</rss>"#;

const RSS1: &str = r#"<?xml version="1.0"?>
<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns="http://purl.org/rss/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel rdf:about="https://old.example.org/">
    <title>Old School</title>
    <link>https://old.example.org/</link>
  </channel>
  <item rdf:about="https://old.example.org/a">
    <title>RDF item</title>
    <link>https://old.example.org/a</link>
    <dc:date>2026-11-20T12:00:00+02:00</dc:date>
  </item>
</rdf:RDF>"#;

const ATOM: &str = r#"<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:media="http://search.yahoo.com/mrss/">
  <title type="text">Atom Blog</title>
  <link rel="self" href="https://atom.example.net/atom.xml"/>
  <link href="https://atom.example.net/"/>
  <icon>/favicon.png</icon>
  <entry>
    <title type="html">Hello &amp;amp; welcome</title>
    <link rel="alternate" type="text/html" href="https://atom.example.net/hello"/>
    <id>tag:atom.example.net,2026:1</id>
    <updated>2026-11-28T08:00:00.123456Z</updated>
    <media:group><media:content url="https://atom.example.net/hello.jpg" medium="image" type="image/jpeg"/></media:group>
  </entry>
  <entry>
    <title>Second entry</title>
    <link href="https://atom.example.net/second"/>
    <id>tag:atom.example.net,2026:2</id>
    <published>2026-11-27T08:00:00Z</published>
    <updated>2026-11-28T09:00:00Z</updated>
  </entry>
</feed>"#;

const JSON: &str = r#"{"version": "https://jsonfeed.org/version/1.1", "title": "JSON Things", "home_page_url": "https://json.example.com/",
 "icon": "https://json.example.com/icon.png",
 "items": [
   {"id": "1", "url": "https://json.example.com/1", "title": "JSON one", "date_published": "2026-11-25T10:00:00-05:00",
    "image": "https://json.example.com/1.png"},
   {"id": "2", "url": "https://json.example.com/2", "content_text": "A microblog post with no title at all", "date_published": "2026-11-26T10:00:00Z"}
 ]}"#;

fn feed(text: &str, base: &str) -> ParsedFeed {
    match document(text.as_bytes(), base) {
        Document::Feed(feed) => feed,
        other => panic!("not a feed: {other:?}"),
    }
}

fn at(text: &str) -> f64 {
    let stamp: jiff_free::Stamp = text.parse().unwrap();
    stamp.0
}

/// ISO 8601 UTC moments for the tests, without naming feed-rs' date crate.
mod jiff_free {
    pub struct Stamp(pub f64);
    impl std::str::FromStr for Stamp {
        type Err = ();
        fn from_str(s: &str) -> Result<Self, ()> {
            // yyyy-mm-ddThh:mm:ssZ only.
            let n = |r: std::ops::Range<usize>| s[r].parse::<i64>().map_err(|_| ());
            let (y, mo, d, h, mi, se) = (
                n(0..4)?,
                n(5..7)?,
                n(8..10)?,
                n(11..13)?,
                n(14..16)?,
                n(17..19)?,
            );
            let a = (14 - mo) / 12;
            let yy = y + 4800 - a;
            let mm = mo + 12 * a - 3;
            let jdn = d + (153 * mm + 2) / 5 + 365 * yy + yy / 4 - yy / 100 + yy / 400 - 32045;
            let days = jdn - 2_440_588;
            Ok(Stamp(
                ((days * 86_400 + h * 3600 + mi * 60 + se) * 1000) as f64,
            ))
        }
    }
}

#[test]
fn rss2_reads_channel_items_pictures_and_dates() {
    let rss = feed(RSS2, "https://example.com/feed.xml");
    assert_eq!(rss.title, "Example & Co");
    assert_eq!(rss.site.as_deref(), Some("https://example.com/"));
    assert_eq!(rss.icon.as_deref(), Some("https://example.com/logo.png"));
    let titles: Vec<_> = rss.items.iter().map(|i| i.title.as_str()).collect();
    assert_eq!(
        titles,
        ["First post", "Second", "No title here, only text and"]
    );
    let links: Vec<_> = rss.items.iter().map(|i| i.link.as_str()).collect();
    assert_eq!(
        links,
        [
            "https://example.com/1",
            "https://example.com/2",
            "https://example.com/3"
        ]
    );
    let images: Vec<_> = rss.items.iter().map(|i| i.image.as_deref()).collect();
    assert_eq!(
        images,
        [
            Some("https://cdn.example.com/1.jpg"),
            Some("https://cdn.example.com/2.png"),
            Some("https://example.com/pics/3.webp")
        ]
    );
    assert_eq!(rss.items[0].key, "post-1");
    assert_eq!(rss.items[0].date, Some(at("2026-11-28T10:00:00Z")));
    assert_eq!(rss.items[1].date, Some(at("2026-11-27T08:30:00Z")));
    assert_eq!(rss.items[2].date, Some(at("2026-11-26T13:00:00Z")));
}

#[test]
fn rss1_items_beside_the_channel() {
    let rdf = feed(RSS1, "https://old.example.org/index.rdf");
    assert_eq!(rdf.title, "Old School");
    assert_eq!(rdf.items.len(), 1);
    assert_eq!(rdf.items[0].title, "RDF item");
    assert_eq!(rdf.items[0].link, "https://old.example.org/a");
    assert_eq!(rdf.items[0].date, Some(at("2026-11-20T10:00:00Z")));
}

#[test]
fn atom_site_icon_entries_and_media() {
    let atom = feed(ATOM, "https://atom.example.net/atom.xml");
    assert_eq!(atom.title, "Atom Blog");
    assert_eq!(atom.site.as_deref(), Some("https://atom.example.net/"));
    assert_eq!(
        atom.icon.as_deref(),
        Some("https://atom.example.net/favicon.png")
    );
    assert_eq!(atom.items[0].title, "Hello & welcome");
    assert_eq!(atom.items[0].link, "https://atom.example.net/hello");
    assert_eq!(
        atom.items[0].image.as_deref(),
        Some("https://atom.example.net/hello.jpg")
    );
    assert_eq!(
        atom.items[1].date,
        Some(at("2026-11-27T08:00:00Z")),
        "published before updated"
    );
    assert!(atom.items[0].date.is_some());
}

#[test]
fn json_feed_titles_and_images() {
    let json = feed(JSON, "https://json.example.com/feed.json");
    assert_eq!(json.title, "JSON Things");
    assert_eq!(
        json.icon.as_deref(),
        Some("https://json.example.com/icon.png")
    );
    assert_eq!(json.items.len(), 2);
    assert_eq!(
        json.items[0].image.as_deref(),
        Some("https://json.example.com/1.png")
    );
    assert_eq!(json.items[1].title, "A microblog post with no title at all");
    assert_eq!(json.items[0].date, Some(at("2026-11-25T15:00:00Z")));
}

#[test]
fn junk_is_not_a_feed() {
    for body in [
        &b"not a feed at all"[..],
        b"{\"hello\": 1}",
        &[0xff, 0x00, 0x13, 0x37],
        b"<svg xmlns=\"http://www.w3.org/2000/svg\"></svg>",
    ] {
        assert_eq!(
            document(body, "https://example.com/"),
            Document::Junk,
            "{body:?}"
        );
    }
}

#[test]
fn a_page_names_its_feeds() {
    let page = r#"<!doctype html><html><head><title>Site</title>
    <link rel="stylesheet" href="/style.css">
    <link rel="alternate" type="application/rss+xml" title="Posts" href="/feed.xml?x=1&amp;y=2">
    <LINK REL='alternate' TYPE='application/atom+xml' HREF='https://example.com/atom'>
    <link rel="alternate" hreflang="de" href="/de/">
    <link rel="alternate" type="application/feed+json" href="//example.com/feed.json">
    </head><body></body></html>"#;
    assert_eq!(
        document(page.as_bytes(), "https://example.com/blog/"),
        Document::Page(vec![
            "https://example.com/feed.xml?x=1&y=2".into(),
            "https://example.com/atom".into(),
            "https://example.com/feed.json".into()
        ])
    );
    assert_eq!(
        document(
            b"<html><body>no feeds</body></html>",
            "https://example.com/"
        ),
        Document::Page(vec![])
    );
}

#[test]
fn opml_reads_nested_outlines_and_round_trips() {
    let file = r#"<?xml version="1.0"?>
    <opml version="1.0"><head><title>Mine</title></head><body>
      <outline text="Tech">
        <outline type="rss" text="Example" title="Example &amp; Co" xmlUrl="https://example.com/feed.xml" htmlUrl="https://example.com/"/>
        <outline text="Nested"><outline text="Deep" xmlurl="feed://deep.example.org/rss"/></outline>
      </outline>
      <outline text="No feed here" htmlUrl="https://nothing.example/"/>
      <outline text="Bad" xmlUrl="javascript:alert(1)"/>
    </body></opml>"#;
    assert_eq!(
        outlines(file.as_bytes()),
        vec![
            Outline {
                url: "https://example.com/feed.xml".into(),
                title: "Example & Co".into(),
                site: Some("https://example.com/".into())
            },
            Outline {
                url: "https://deep.example.org/rss".into(),
                title: "Deep".into(),
                site: None
            },
        ]
    );
    let renamed = Feed {
        id: "a".into(),
        url: "https://example.com/feed.xml".into(),
        name: "Mine <&> \"quoted\"".into(),
        title: "Example".into(),
        site: Some("https://example.com/".into()),
        ..Feed::default()
    };
    let plain = Feed {
        id: "b".into(),
        url: "https://other.example/rss?a=1&b=2".into(),
        title: "Other".into(),
        ..Feed::default()
    };
    let back = outlines(opml(&[renamed, plain]).as_bytes());
    assert_eq!(
        back,
        vec![
            Outline {
                url: "https://example.com/feed.xml".into(),
                title: "Mine <&> \"quoted\"".into(),
                site: Some("https://example.com/".into())
            },
            Outline {
                url: "https://other.example/rss?a=1&b=2".into(),
                title: "Other".into(),
                site: None
            },
        ]
    );
    assert!(outlines(b"not xml").is_empty());
}

#[test]
fn merge_keeps_order_first_sight_and_fifty() {
    let now = 2_000_000_000_000.0;
    let posts = vec![
        ParsedItem {
            key: "a".into(),
            title: "A".into(),
            link: "https://x/a".into(),
            ..Default::default()
        },
        ParsedItem {
            key: "b".into(),
            title: "B".into(),
            link: "https://x/b".into(),
            ..Default::default()
        },
        ParsedItem {
            key: "c".into(),
            title: "C".into(),
            link: "https://x/c".into(),
            date: Some(now - 86_400_000.0),
            image: None,
        },
        ParsedItem {
            key: "a".into(),
            title: "A again".into(),
            link: "https://x/a".into(),
            ..Default::default()
        },
    ];
    let first = merge(&posts, "f", &[], now);
    assert_eq!(
        first.iter().map(|i| i.title.as_str()).collect::<Vec<_>>(),
        ["A", "B", "C"]
    );
    let later = merge(&posts, "f", &first, now + 3_600_000.0);
    assert_eq!(
        later.iter().map(|i| i.date).collect::<Vec<_>>(),
        first.iter().map(|i| i.date).collect::<Vec<_>>()
    );
    let many: Vec<_> = (0..80)
        .map(|n| ParsedItem {
            key: n.to_string(),
            title: n.to_string(),
            link: format!("https://x/{n}"),
            date: Some(now + f64::from(n)),
            image: None,
        })
        .collect();
    let kept = merge(&many, "f", &[], now);
    assert_eq!(kept.len(), ITEMS_PER_FEED);
    assert_eq!(kept[0].title, "79");
    let read: BTreeSet<String> = [first[0].id.clone(), "gone\u{1f}q".to_string()].into();
    assert_eq!(prune(&read, &first), [first[0].id.clone()].into());
}

#[test]
fn addresses_and_same_feeds() {
    assert_eq!(
        address("example.com/feed").unwrap().as_str(),
        "https://example.com/feed"
    );
    assert_eq!(
        address("feed://example.com/rss").unwrap().as_str(),
        "https://example.com/rss"
    );
    assert_eq!(
        address("feed:https://example.com/rss").unwrap().as_str(),
        "https://example.com/rss"
    );
    for bad in ["", "ftp://example.com", "file:///etc/passwd", "two words"] {
        assert!(address(bad).is_none(), "{bad}");
    }
    assert!(same_feed(
        "https://Example.com/feed/",
        "http://example.com/feed"
    ));
    assert!(!same_feed(
        "https://example.com/feed?a=1",
        "https://example.com/feed?a=2"
    ));
    assert_eq!(resolve(Some("javascript:alert(1)"), None), None);
    assert_eq!(
        display_name(&Feed {
            url: "https://blog.example.com/feed".into(),
            ..Feed::default()
        }),
        "blog.example.com"
    );
}

#[test]
fn a_failed_check_keeps_the_posts_and_says_why() {
    let mut stored = Stored {
        feeds: vec![Feed {
            id: "f".into(),
            url: "https://x/feed".into(),
            title: "X".into(),
            ..Feed::default()
        }],
        ..Stored::default()
    };
    let parsed = ParsedFeed {
        title: "X news".into(),
        items: vec![ParsedItem {
            key: "1".into(),
            title: "One".into(),
            link: "https://x/1".into(),
            date: Some(5.0),
            image: None,
        }],
        ..ParsedFeed::default()
    };
    apply(
        &mut stored,
        "f",
        Checked::Feed(parsed, Some("\"v1\"".into()), None),
        10.0,
    );
    assert_eq!(stored.items.len(), 1);
    assert_eq!(stored.feeds[0].etag.as_deref(), Some("\"v1\""));
    apply(
        &mut stored,
        "f",
        Checked::Failed(Problem::Status { code: 503 }),
        20.0,
    );
    assert_eq!(stored.items.len(), 1, "posts stay");
    assert_eq!(stored.feeds[0].problem, Some(Problem::Status { code: 503 }));
    apply(&mut stored, "f", Checked::NotModified, 30.0);
    assert_eq!(stored.feeds[0].problem, None);
    assert_eq!(stored.feeds[0].title, "X news");

    // What is written reads back after a restart, read marks included.
    stored.read.insert(stored.items[0].id.clone());
    let back: Stored = serde_json::from_slice(&serde_json::to_vec(&stored).unwrap()).unwrap();
    assert_eq!(back.feeds, stored.feeds);
    assert_eq!(back.items, stored.items);
    assert_eq!(back.read, stored.read);
}

#[test]
fn feeds_are_due_only_while_on() {
    let mut state = State::default();
    state.stored.feeds.push(Feed {
        id: "f".into(),
        checked: Some(0.0),
        ..Feed::default()
    });
    assert!(!due(&state, 10_000_000.0), "off");
    state.active = Some(15);
    assert!(due(&state, 15.0 * 60_000.0), "a round later");
    assert!(!due(&state, 10.0 * 60_000.0), "not yet");
    state.refreshing = true;
    assert!(!due(&state, 99.0 * 60_000.0), "one check at a time");
}
