// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

import Foundation

/// RSS (#339): the four formats, a site's page leading to its feed, OPML both
/// ways, dates as feeds write them, and what is kept between checks.
enum NotchRSSTests {
    static func run(_ suite: TestSuite) {
        formats(suite)
        junk(suite)
        discovery(suite)
        opml(suite)
        dates(suite)
        keeping(suite)
        addresses(suite)
        strings(suite)
    }

    static let base = URL(string: "https://example.com/feed.xml")

    static let rss2 = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:atom="http://www.w3.org/2005/Atom">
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
    </rss>
    """

    static let rss1 = """
    <?xml version="1.0"?>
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
    </rdf:RDF>
    """

    static let atom = """
    <?xml version="1.0" encoding="utf-8"?>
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
        <media:group><media:content url="https://atom.example.net/hello.jpg" medium="image"/></media:group>
        <author><name>Somebody</name></author>
      </entry>
      <entry>
        <title>Second entry</title>
        <link href="https://atom.example.net/second"/>
        <id>tag:atom.example.net,2026:2</id>
        <published>2026-11-27T08:00:00Z</published>
        <updated>2026-11-28T09:00:00Z</updated>
      </entry>
    </feed>
    """

    static let json = """
    {"version": "https://jsonfeed.org/version/1.1", "title": "JSON Things", "home_page_url": "https://json.example.com/",
     "icon": "https://json.example.com/icon.png",
     "items": [
       {"id": "1", "url": "https://json.example.com/1", "title": "JSON one", "date_published": "2026-11-25T10:00:00-05:00",
        "image": "https://json.example.com/1.png"},
       {"id": 2, "url": "https://json.example.com/2", "content_text": "A microblog post with no title at all", "date_published": "2026-11-26T10:00:00Z"},
       {"id": "3", "content_html": "<p>no link, so it is left out</p>"}
     ]}
    """

    static func parsed(_ text: String, base: URL? = base) -> NotchRSSParsedFeed? {
        if case .feed(let feed) = NotchRSSSupport.document(Data(text.utf8), base: base) { return feed }
        return nil
    }

    private static func formats(_ suite: TestSuite) {
        let rss = parsed(rss2)
        suite.expect(rss?.title == "Example & Co" && rss?.site == "https://example.com/"
                     && rss?.icon == "https://example.com/logo.png",
                     "RSS 2.0 names the channel, its site and its image, not the image's own title")
        suite.expect(rss?.items.map(\.title) == ["First post", "Second", "No title here, only text and"],
                     "RSS 2.0 titles lose their markup; a post without one shows the start of its text")
        suite.expect(rss?.items.map(\.link) == ["https://example.com/1", "https://example.com/2", "https://example.com/3"],
                     "a relative link is read against the feed's address")
        suite.expect(rss?.items.map(\.key) == ["post-1", "https://example.com/2", "https://example.com/3"],
                     "the guid keys a post, its link when it has none")
        suite.expect(rss?.items.map(\.image) == ["https://cdn.example.com/1.jpg", "https://cdn.example.com/2.png",
                                                 "https://example.com/pics/3.webp"],
                     "media:thumbnail, an image enclosure, or the first picture in the text")
        suite.expect(rss?.items.allSatisfy { $0.date != nil } == true, "every RSS 2.0 date reads, GMT, offsets and EST")

        let rdf = parsed(rss1)
        suite.expect(rdf?.title == "Old School" && rdf?.items.count == 1 && rdf?.items.first?.title == "RDF item"
                     && rdf?.items.first?.key == "https://old.example.org/a" && rdf?.items.first?.date != nil,
                     "RSS 1.0 (RDF) items sit beside the channel and date with dc:date")

        let feed = parsed(atom, base: URL(string: "https://atom.example.net/atom.xml"))
        suite.expect(feed?.title == "Atom Blog" && feed?.site == "https://atom.example.net/"
                     && feed?.icon == "https://atom.example.net/favicon.png",
                     "Atom: the alternate link is the site, the self link is not, the icon is read against the feed")
        suite.expect(feed?.items.map(\.title) == ["Hello & welcome", "Second entry"]
                     && feed?.items.first?.link == "https://atom.example.net/hello"
                     && feed?.items.first?.image == "https://atom.example.net/hello.jpg",
                     "Atom entries: HTML titles decoded, the alternate link, media:content in a group")
        let second = feed?.items.last?.date
        suite.expect(second == NotchRSSSupport.date("2026-11-27T08:00:00Z") && feed?.items.first?.date != nil,
                     "an Atom entry dates by published before updated, fractions of a second and all")

        let jsonFeed = parsed(json)
        suite.expect(jsonFeed?.title == "JSON Things" && jsonFeed?.icon == "https://json.example.com/icon.png"
                     && jsonFeed?.items.count == 2,
                     "JSON Feed reads, and an item without a link is left out")
        suite.expect(jsonFeed?.items.last?.title == "A microblog post with no title at all"
                     && jsonFeed?.items.last?.key == "2" && jsonFeed?.items.first?.image == "https://json.example.com/1.png",
                     "a JSON item without a title shows its text; numeric ids key it")
    }

    private static func junk(_ suite: TestSuite) {
        suite.expect(NotchRSSSupport.document(Data("not a feed at all".utf8), base: base) == .junk,
                     "plain text is junk")
        suite.expect(NotchRSSSupport.document(Data("{\"hello\": 1}".utf8), base: base) == .junk,
                     "JSON that is not a JSON Feed is junk")
        suite.expect(NotchRSSSupport.document(Data([0xff, 0x00, 0x13, 0x37]), base: base) == .junk,
                     "bytes are junk")
        let cut = String(rss2.prefix(rss2.count / 2 + 300))
        if case .feed(let feed) = NotchRSSSupport.document(Data(cut.utf8), base: base) {
            suite.expect(feed.title == "Example & Co", "a feed cut short keeps what was read before the break")
        } else {
            suite.expect(false, "a feed cut short keeps what was read before the break")
        }
        suite.expect(NotchRSSSupport.document(Data("<svg xmlns=\"http://www.w3.org/2000/svg\"></svg>".utf8), base: base) == .junk,
                     "other XML is junk")
    }

    private static func discovery(_ suite: TestSuite) {
        let page = """
        <!doctype html><html><head><title>Site</title>
        <link rel="stylesheet" href="/style.css">
        <link rel="alternate" type="application/rss+xml" title="Posts" href="/feed.xml?x=1&amp;y=2">
        <LINK REL='alternate' TYPE='application/atom+xml' HREF='https://example.com/atom'>
        <link rel="alternate" hreflang="de" href="/de/">
        <link rel="alternate" type="application/feed+json" href="//example.com/feed.json">
        </head><body></body></html>
        """
        let site = URL(string: "https://example.com/blog/")
        suite.expect(NotchRSSSupport.document(Data(page.utf8), base: site) == .page([
            URL(string: "https://example.com/feed.xml?x=1&y=2")!, URL(string: "https://example.com/atom")!,
            URL(string: "https://example.com/feed.json")!,
        ]), "a page names its feeds in order: RSS, Atom and JSON, relative and protocol-relative, not a language")
        suite.expect(NotchRSSSupport.document(Data("<html><body>no feeds</body></html>".utf8), base: site) == .page([]),
                     "a page without feeds names none")
    }

    private static func opml(_ suite: TestSuite) {
        let file = """
        <?xml version="1.0"?>
        <opml version="1.0"><head><title>Mine</title></head><body>
          <outline text="Tech">
            <outline type="rss" text="Example" title="Example &amp; Co" xmlUrl="https://example.com/feed.xml" htmlUrl="https://example.com/"/>
            <outline text="Nested"><outline text="Deep" xmlurl="feed://deep.example.org/rss"/></outline>
          </outline>
          <outline text="No feed here" htmlUrl="https://nothing.example/"/>
          <outline text="Bad" xmlUrl="javascript:alert(1)"/>
        </body></opml>
        """
        let outlines = NotchRSSSupport.outlines(fromOPML: Data(file.utf8))
        suite.expect(outlines == [
            .init(url: "https://example.com/feed.xml", title: "Example & Co", site: "https://example.com/"),
            .init(url: "https://deep.example.org/rss", title: "Deep", site: nil),
        ], "OPML: every outline with a feed, folders flattened, feed:// read as https, other schemes left out")

        var renamed = NotchRSSFeed(id: "a", url: "https://example.com/feed.xml", title: "Example")
        renamed.name = "Mine <&> \"quoted\""
        renamed.site = "https://example.com/"
        let plain = NotchRSSFeed(id: "b", url: "https://other.example/rss?a=1&b=2", title: "Other")
        let written = NotchRSSSupport.opml([renamed, plain])
        let back = NotchRSSSupport.outlines(fromOPML: Data(written.utf8))
        suite.expect(back == [
            .init(url: "https://example.com/feed.xml", title: "Mine <&> \"quoted\"", site: "https://example.com/"),
            .init(url: "https://other.example/rss?a=1&b=2", title: "Other", site: nil),
        ], "an exported OPML reads back the same: names, addresses with queries, and sites")
        suite.expect(NotchRSSSupport.outlines(fromOPML: Data("not xml".utf8)).isEmpty, "a file that is not OPML names nothing")
    }

    private static func dates(_ suite: TestSuite) {
        let reference = NotchRSSSupport.date("2026-11-28T10:00:00Z")
        let same = ["Sat, 28 Nov 2026 10:00:00 GMT", "Sat, 28 Nov 2026 10:00:00 +0000", "28 Nov 2026 10:00:00 GMT",
                    "Sat, 28 Nov 2026 11:00:00 +0100", "Sat, 28 Nov 2026 05:00:00 EST", "2026-11-28T10:00:00+00:00",
                    "2026-11-28t10:00:00z", "2026-11-28T10:00:00.5Z", "2026-11-28T12:00:00+0200", "Sat, 28 Nov 2026 10:00 GMT"]
        let read = same.map { NotchRSSSupport.date($0) }
        suite.expect(reference != nil && read.allSatisfy { $0.map { abs($0.timeIntervalSince(reference!)) < 1 } == true },
                     "RFC 822 and ISO 8601 dates as feeds write them all read as the same moment: \(zip(same, read).filter { $0.1 == nil }.map(\.0))")
        suite.expect(NotchRSSSupport.date("yesterday") == nil && NotchRSSSupport.date("") == nil && NotchRSSSupport.date(nil) == nil,
                     "an unreadable date is none")
    }

    private static func keeping(_ suite: TestSuite) {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let old = now.addingTimeInterval(-86_400)
        let posts = [
            NotchRSSParsedItem(key: "a", title: "A", link: "https://x/a", date: nil),
            NotchRSSParsedItem(key: "b", title: "B", link: "https://x/b", date: nil),
            NotchRSSParsedItem(key: "c", title: "C", link: "https://x/c", date: old),
            NotchRSSParsedItem(key: "a", title: "A again", link: "https://x/a", date: nil),
        ]
        let first = NotchRSSSupport.merge(posts, feed: "f", previous: [], now: now)
        suite.expect(first.map(\.title) == ["A", "B", "C"], "undated posts keep the feed's order and the first of a repeated key")
        let later = NotchRSSSupport.merge(posts, feed: "f", previous: first, now: now.addingTimeInterval(3600))
        suite.expect(later.map(\.date) == first.map(\.date), "an undated post keeps the moment it was first seen")
        let many = (0..<80).map { NotchRSSParsedItem(key: "\($0)", title: "\($0)", link: "https://x/\($0)",
                                                     date: now.addingTimeInterval(Double($0))) }
        let kept = NotchRSSSupport.merge(many, feed: "f", previous: [], now: now)
        suite.expect(kept.count == NotchRSSSupport.itemsPerFeed && kept.first?.title == "79", "the newest 50 posts are kept")

        let feeds = [NotchRSSFeed(id: "f", url: "https://x/feed"), NotchRSSFeed(id: "g", url: "https://y/feed")]
        let other = NotchRSSSupport.merge([NotchRSSParsedItem(key: "z", title: "Z", link: "https://y/z", date: now.addingTimeInterval(10))],
                                          feed: "g", previous: [], now: now)
        let orphan = NotchRSSItem(id: "gone\u{1F}q", feed: "gone", title: "Q", link: "https://q", date: now.addingTimeInterval(99))
        let timeline = NotchRSSSupport.timeline(first + other + [orphan], feeds: feeds)
        suite.expect(timeline.map(\.title) == ["Z", "A", "B", "C"], "one list from every feed, newest first, without removed feeds")
        suite.expect(NotchRSSSupport.timeline(first + other, feeds: feeds, showing: "g").map(\.title) == ["Z"],
                     "a filter shows one feed")
        let read: Set<String> = [first[0].id, "gone\u{1F}q", other[0].id]
        suite.expect(NotchRSSSupport.prune(read: read, items: first + other) == [first[0].id, other[0].id],
                     "read marks for posts no longer listed are let go")
        suite.expect(first[0].id != other[0].id && first[0].id.hasPrefix("f"), "two feeds never share a post's id")

        // What the service writes survives a restart, read marks included.
        struct Stored: Codable { var feeds: [NotchRSSFeed]; var items: [NotchRSSItem]; var read: [String] }
        var broken = feeds[0]
        broken.problem = .status(503)
        let stored = Stored(feeds: [broken, feeds[1]], items: first, read: [first[1].id])
        let data = try? JSONEncoder().encode(stored)
        let back = data.flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        suite.expect(back?.feeds == stored.feeds && back?.items == stored.items && back?.read == stored.read,
                     "feeds, their problems, posts and read marks round-trip through the store")
    }

    private static func addresses(_ suite: TestSuite) {
        suite.expect(NotchRSSSupport.address("example.com/feed")?.absoluteString == "https://example.com/feed"
                     && NotchRSSSupport.address(" http://example.com ")?.absoluteString == "http://example.com"
                     && NotchRSSSupport.address("feed://example.com/rss")?.absoluteString == "https://example.com/rss"
                     && NotchRSSSupport.address("feed:https://example.com/rss")?.absoluteString == "https://example.com/rss",
                     "a bare host gets https; feed: addresses become web addresses")
        suite.expect(NotchRSSSupport.address("") == nil && NotchRSSSupport.address("ftp://example.com") == nil
                     && NotchRSSSupport.address("file:///etc/passwd") == nil && NotchRSSSupport.address("two words") == nil,
                     "only web addresses are taken")
        suite.expect(NotchRSSSupport.sameFeed("https://Example.com/feed/", "http://example.com/feed")
                     && !NotchRSSSupport.sameFeed("https://example.com/feed?a=1", "https://example.com/feed?a=2"),
                     "the same feed whatever the host's case, a trailing slash or http")
        suite.expect(NotchRSSSupport.resolve("javascript:alert(1)", against: base) == nil
                     && NotchRSSSupport.resolve("data:image/png;base64,AA", against: base) == nil,
                     "a post's link or picture is a web address or nothing")
        var feed = NotchRSSFeed(id: "x", url: "https://blog.example.com/feed")
        suite.expect(feed.displayName == "blog.example.com" && feed.iconURL?.absoluteString == "https://blog.example.com/favicon.ico",
                     "a feed with no title shows its host and the site's favicon")
        feed.title = "Blog"
        feed.name = "  "
        suite.expect(feed.displayName == "Blog", "a blank name keeps the feed's own title")
    }

    private static func strings(_ suite: TestSuite) {
        for language in AppLanguage.allCases {
            let text = FeatureStrings.notchRSS(language)
            suite.expect(text.imported(3).contains("3") && text.status(404).contains("404") && !text.title.isEmpty,
                         "RSS formats keep their number in \(language.rawValue)")
        }
    }
}
