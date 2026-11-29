// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

import Foundation

// The RSS section (#339): the feeds the person follows, the posts they last
// gave, and what has been read. Everything here is pure, so the tests read
// RSS 2.0, RSS 1.0, Atom, JSON Feed and OPML without a network.

/// Why a feed's last check failed; the words are picked when it is shown.
enum NotchRSSProblem: Codable, Equatable {
    case unreachable
    case status(Int)
    case notFeed
}

struct NotchRSSFeed: Codable, Equatable, Identifiable {
    var id: String
    /// The feed itself, after a site address led to it.
    var url: String
    /// The person's own name for it; empty keeps the feed's.
    var name: String = ""
    /// What the feed calls itself.
    var title: String = ""
    var site: String?
    var icon: String?
    var etag: String?
    var lastModified: String?
    var problem: NotchRSSProblem?
    var checked: Date?

    var displayName: String {
        let own = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty { return own }
        if !title.isEmpty { return title }
        return URL(string: url)?.host ?? url
    }

    /// The feed's own picture, else the site's favicon.
    var iconURL: URL? {
        if let icon, let url = URL(string: icon) { return url }
        guard let base = URL(string: site ?? url), let host = base.host, let scheme = base.scheme else { return nil }
        return URL(string: "\(scheme)://\(host)/favicon.ico")
    }
}

struct NotchRSSItem: Codable, Equatable, Identifiable {
    /// The feed's id and the post's own key, so two feeds never share one.
    var id: String
    var feed: String
    var title: String
    var link: String
    /// When it was published, or first seen for a post that does not say.
    var date: Date
    var image: String?
}

struct NotchRSSParsedItem: Equatable {
    var key: String
    var title: String
    var link: String
    var date: Date?
    var image: String?
}

struct NotchRSSParsedFeed: Equatable {
    var title: String = ""
    var site: String?
    var icon: String?
    var items: [NotchRSSParsedItem] = []
}

/// What an address answered with: a feed, or a page that may name some.
enum NotchRSSDocument: Equatable {
    case feed(NotchRSSParsedFeed)
    case page([URL])
    case junk
}

enum NotchRSSInterval: Int, CaseIterable {
    case quarter = 15, half = 30, hour = 60

    static let `default` = NotchRSSInterval.half

    static func current(in defaults: UserDefaults = .standard) -> NotchRSSInterval {
        NotchRSSInterval(rawValue: defaults.integer(forKey: DefaultsKey.notchRSSInterval)) ?? .default
    }

    var seconds: TimeInterval { TimeInterval(rawValue * 60) }
}

enum NotchRSSSupport {
    /// Posts kept per feed, newest first.
    static let itemsPerFeed = 50
    /// A feed or page larger than this is not read.
    static let maximumSize = 5 << 20
    static let timeout: TimeInterval = 20

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        NotchSupport.isEnabled(in: defaults) && NotchSupport.modules(in: defaults).contains(.rss)
    }

    // MARK: Addresses

    /// What the person typed, as a web address: a bare host gets https, and
    /// feed: and feed:// become https too. Nil for anything else.
    static func address(_ typed: String) -> URL? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("feed://") { text = "https://" + text.dropFirst(7) }
        else if lower.hasPrefix("feed:") { text = String(text.dropFirst(5)) }
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") {
            guard !text.contains("://") else { return nil }
            text = "https://" + text
        }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// Two addresses for the same feed: case of the host, a trailing slash and http/https aside.
    static func sameFeed(_ a: String, _ b: String) -> Bool {
        func key(_ s: String) -> String {
            guard let url = URL(string: s), let host = url.host?.lowercased() else { return s.lowercased() }
            var path = url.path
            while path.hasSuffix("/") { path.removeLast() }
            return host + path + (url.query.map { "?" + $0 } ?? "")
        }
        return key(a) == key(b)
    }

    /// `link` read against `base`, kept only when it is a web address.
    static func resolve(_ link: String?, against base: URL?) -> String? {
        guard var text = link?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if text.hasPrefix("//") { text = (base?.scheme ?? "https") + ":" + text }
        guard let url = URL(string: text, relativeTo: base)?.absoluteURL,
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        return url.absoluteString
    }

    // MARK: Reading

    /// Reads what an address answered: JSON Feed, RSS or Atom, or a page whose
    /// `<link rel="alternate">` names feeds.
    static func document(_ data: Data, base: URL?) -> NotchRSSDocument {
        let head = String(decoding: data.prefix(2048), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        if head.hasPrefix("{") {
            return jsonFeed(data, base: base).map(NotchRSSDocument.feed) ?? .junk
        }
        if let feed = xmlFeed(data, base: base) { return .feed(feed) }
        let lower = head.lowercased()
        let named = alternates(in: String(decoding: data, as: UTF8.self), base: base)
        if !named.isEmpty || lower.contains("<html") || lower.contains("<!doctype html") { return .page(named) }
        return .junk
    }

    static func jsonFeed(_ data: Data, base: URL?) -> NotchRSSParsedFeed? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (object["version"] as? String)?.contains("jsonfeed.org") == true else { return nil }
        let site = resolve(object["home_page_url"] as? String, against: base)
        var feed = NotchRSSParsedFeed(title: plainText(object["title"] as? String ?? ""), site: site,
                                      icon: resolve((object["icon"] as? String) ?? (object["favicon"] as? String), against: base))
        for entry in object["items"] as? [[String: Any]] ?? [] {
            let link = resolve((entry["url"] as? String) ?? (entry["external_url"] as? String), against: base)
            let itemBase = link.flatMap(URL.init(string:)) ?? base
            let text = (entry["content_text"] as? String) ?? (entry["summary"] as? String) ?? ""
            let html = entry["content_html"] as? String ?? ""
            let title = plainText(entry["title"] as? String ?? "")
            let image = resolve((entry["image"] as? String) ?? (entry["banner_image"] as? String), against: itemBase)
                ?? firstImage(in: html, base: itemBase)
            let key = (entry["id"] as? String) ?? (entry["id"] as? NSNumber)?.stringValue ?? link ?? title
            guard let link, !key.isEmpty else { continue }
            feed.items.append(NotchRSSParsedItem(
                key: key, title: title.isEmpty ? headline(text.isEmpty ? plainText(html) : plainText(text)) : title,
                link: link, date: date((entry["date_published"] as? String) ?? (entry["date_modified"] as? String)),
                image: image))
        }
        return feed
    }

    static func xmlFeed(_ data: Data, base: URL?) -> NotchRSSParsedFeed? {
        let reader = NotchRSSXMLReader(base: base)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        _ = parser.parse()
        // A feed cut short still gives the posts read before the break.
        guard reader.isFeed, !(reader.feed.items.isEmpty && parser.parserError != nil && reader.feed.title.isEmpty)
        else { return nil }
        return reader.feed
    }

    /// The feeds a page names in its head, in its order.
    static func alternates(in page: String, base: URL?) -> [URL] {
        let types = ["application/rss+xml", "application/atom+xml", "application/feed+json",
                     "application/rdf+xml", "application/json"]
        var found: [URL] = []
        guard let tag = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive]) else { return [] }
        let whole = NSRange(page.startIndex..., in: page)
        for match in tag.matches(in: page, range: whole) {
            guard let range = Range(match.range, in: page) else { continue }
            let attributes = self.attributes(String(page[range]))
            let rel = attributes["rel"]?.lowercased().split(separator: " ") ?? []
            guard rel.contains("alternate"), let type = attributes["type"]?.lowercased(),
                  types.contains(where: { type.hasPrefix($0) }),
                  let href = resolve(attributes["href"].map(decodeEntities), against: base), let url = URL(string: href),
                  !found.contains(url) else { continue }
            found.append(url)
        }
        return found
    }

    static func attributes(_ tag: String) -> [String: String] {
        guard let pattern = try? NSRegularExpression(
            pattern: "([a-zA-Z_:][-a-zA-Z0-9_:.]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>]+))") else { return [:] }
        var out: [String: String] = [:]
        for match in pattern.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
            guard let name = Range(match.range(at: 1), in: tag) else { continue }
            let value = [2, 3, 4].lazy.compactMap { Range(match.range(at: $0), in: tag) }.first.map { String(tag[$0]) } ?? ""
            let key = tag[name].lowercased()
            if out[key] == nil { out[key] = value }
        }
        return out
    }

    /// The first picture in a post's HTML, for feeds with no media of their own.
    static func firstImage(in html: String, base: URL?) -> String? {
        guard html.range(of: "<img", options: .caseInsensitive) != nil,
              let tag = try? NSRegularExpression(pattern: "<img\\b[^>]*>", options: [.caseInsensitive]) else { return nil }
        for match in tag.matches(in: html, range: NSRange(html.startIndex..., in: html)).prefix(5) {
            guard let range = Range(match.range, in: html) else { continue }
            let attributes = self.attributes(String(html[range]))
            // Tracking pixels and emoji are not a post's picture.
            if let width = attributes["width"].flatMap(Int.init), width < 32 { continue }
            if let link = resolve(attributes["src"].map(decodeEntities), against: base) { return link }
        }
        return nil
    }

    // MARK: Text

    /// Markup taken out, entities read and spaces folded, for a title.
    static func plainText(_ text: String) -> String {
        var out = text
        if out.contains("<") {
            out = out.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
        }
        out = decodeEntities(out)
        return out.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
                                       "hellip": "…", "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’",
                                       "ldquo": "“", "rdquo": "”", "laquo": "«", "raquo": "»", "copy": "©"]
        var out = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            if let semi = after.prefix(12).firstIndex(of: ";") {
                let name = String(after[..<semi])
                var value: String?
                if name.hasPrefix("#x") || name.hasPrefix("#X") {
                    value = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else if name.hasPrefix("#") {
                    value = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else {
                    value = named[name]
                }
                if let value {
                    out += value
                    rest = after[after.index(after: semi)...]
                    continue
                }
            }
            out += "&"
            rest = after
        }
        return out + rest
    }

    /// A post with no title shows the start of its text.
    static func headline(_ text: String) -> String {
        text.count > 140 ? String(text.prefix(139)) + "…" : text
    }

    // MARK: Dates

    private static let posix = Locale(identifier: "en_US_POSIX")
    private static let rfc822Formats = [
        "EEE, d MMM yyyy HH:mm:ss zzz", "EEE, d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm zzz",
        "EEE, d MMM yyyy HH:mm Z", "d MMM yyyy HH:mm:ss zzz", "d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss",
        "EEE, d MMM yy HH:mm:ss zzz", "EEE, d MMM yyyy",
    ]
    private static let isoFormats = [
        "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX", "yyyy-MM-dd'T'HH:mm:ssZ",
        "yyyy-MM-dd'T'HH:mmXXXXX", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd",
    ]

    /// RFC 822 (RSS) and ISO 8601 (Atom, Dublin Core, JSON Feed), as feeds write them in practice.
    static func date(_ text: String?) -> Date? {
        guard var text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = posix
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        if text.first?.isNumber == true, text.count >= 10, text[text.index(text.startIndex, offsetBy: 4)] == "-" {
            // ISO with a lowercase t or z, or with more fraction digits than a format names.
            text = text.uppercased()
            if let dot = text.firstIndex(of: "."), let end = text[dot...].firstIndex(where: { "Z+-".contains($0) }) {
                let digits = text[text.index(after: dot)..<end]
                text = String(text[..<dot]) + "." + String((digits + "000").prefix(3)) + String(text[end...])
            }
            for format in isoFormats {
                formatter.dateFormat = format
                if let date = formatter.date(from: text) { return date }
            }
            return nil
        }
        // Spelled-out zones DateFormatter does not know.
        let zones = ["UT": "+0000", "EDT": "-0400", "EST": "-0500", "CDT": "-0500", "CST": "-0600",
                     "MDT": "-0600", "MST": "-0700", "PDT": "-0700", "PST": "-0800"]
        if let last = text.split(separator: " ").last, let zone = zones[String(last)] {
            text = String(text.dropLast(last.count)) + zone
        }
        text = text.replacingOccurrences(of: "  ", with: " ")
        for format in rfc822Formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    // MARK: Keeping posts

    /// The posts a check read, ready to keep: one per key, newest first, a
    /// post that names no date keeping the moment it was first seen (and the
    /// feed's own order among those seen at once).
    static func merge(_ parsed: [NotchRSSParsedItem], feed: String, previous: [NotchRSSItem], now: Date) -> [NotchRSSItem] {
        let before = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var out: [NotchRSSItem] = []
        for (index, post) in parsed.enumerated() {
            let id = feed + "\u{1F}" + post.key
            guard seen.insert(id).inserted else { continue }
            let date = post.date ?? before[id]?.date ?? now.addingTimeInterval(-Double(index))
            out.append(NotchRSSItem(id: id, feed: feed, title: post.title, link: post.link, date: date, image: post.image))
        }
        return Array(out.sorted { $0.date > $1.date }.prefix(itemsPerFeed))
    }

    /// Every feed's posts in one list, newest first.
    static func timeline(_ items: [NotchRSSItem], feeds: [NotchRSSFeed], showing filter: String? = nil) -> [NotchRSSItem] {
        let known = Set(feeds.map(\.id))
        return items.filter { known.contains($0.feed) && (filter == nil || $0.feed == filter) }
            .sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }

    /// Read marks for posts no feed still lists are let go.
    static func prune(read: Set<String>, items: [NotchRSSItem]) -> Set<String> {
        read.intersection(items.map(\.id))
    }

    // MARK: OPML

    struct Outline: Equatable {
        var url: String
        var title: String
        var site: String?
    }

    /// Every outline with an `xmlUrl`, folders flattened, in the file's order.
    static func outlines(fromOPML data: Data) -> [Outline] {
        let reader = NotchRSSOPMLReader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        _ = parser.parse()
        return reader.found
    }

    static func opml(_ feeds: [NotchRSSFeed], title: String = "Openbar RSS") -> String {
        func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        var lines = ["<?xml version=\"1.0\" encoding=\"UTF-8\"?>", "<opml version=\"2.0\">",
                     "  <head><title>\(escape(title))</title></head>", "  <body>"]
        for feed in feeds {
            let name = escape(feed.displayName)
            let site = feed.site.map { " htmlUrl=\"\(escape($0))\"" } ?? ""
            lines.append("    <outline type=\"rss\" text=\"\(name)\" title=\"\(name)\" xmlUrl=\"\(escape(feed.url))\"\(site)/>")
        }
        lines += ["  </body>", "</opml>", ""]
        return lines.joined(separator: "\n")
    }
}

/// Reads RSS 2.0, RSS 1.0 (RDF) and Atom in one pass, by local names.
final class NotchRSSXMLReader: NSObject, XMLParserDelegate {
    private static let atom = "http://www.w3.org/2005/Atom"
    private static let media = "http://search.yahoo.com/mrss/"

    let base: URL?
    private(set) var feed = NotchRSSParsedFeed()
    private(set) var isFeed = false
    private var stack: [String] = []
    private var text = ""
    private var item: NotchRSSParsedItem?
    private var itemKey: String?
    private var itemHTML = ""
    private var itemSummary = ""
    private var itemSiteLink: String?
    private var itemAlternate: String?
    private var itemDate: Date?
    private var itemUpdated: Date?
    private var inImage = false
    private var atomFeed = false

    init(base: URL?) { self.base = base }

    private var parent: String? { stack.dropLast().last }
    private var itemBase: URL? { (itemAlternate ?? itemSiteLink).flatMap(URL.init(string:)) ?? base }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        let local = name
        if stack.isEmpty {
            switch local.lowercased() {
            case "rss", "rdf": isFeed = true
            case "feed": isFeed = namespaceURI == Self.atom || namespaceURI == nil || namespaceURI == ""; atomFeed = true
            default: isFeed = false; parser.abortParsing()
            }
        }
        stack.append(local)
        text = ""
        if local == "item" || local == "entry" {
            item = NotchRSSParsedItem(key: "", title: "", link: "")
            itemKey = attributes["about"] ?? attributes["rdf:about"]
            itemHTML = ""; itemSummary = ""; itemSiteLink = nil; itemAlternate = nil; itemDate = nil; itemUpdated = nil
            return
        }
        if local == "image" && namespaceURI != Self.media && item == nil { inImage = true }
        let isMedia = namespaceURI == Self.media
        if item != nil {
            switch local {
            case "thumbnail" where isMedia:
                if item?.image == nil { item?.image = SupportResolve.url(attributes["url"], base) }
            case "content" where isMedia:
                let type = attributes["type"]?.lowercased() ?? ""
                if item?.image == nil, attributes["medium"] == "image" || type.hasPrefix("image/") {
                    item?.image = SupportResolve.url(attributes["url"], base)
                }
            case "enclosure":
                if item?.image == nil, attributes["type"]?.lowercased().hasPrefix("image/") == true {
                    item?.image = SupportResolve.url(attributes["url"], base)
                }
            case "image" where attributes["href"] != nil:
                // itunes:image on an episode.
                if item?.image == nil { item?.image = SupportResolve.url(attributes["href"], base) }
            case "link" where attributes["href"] != nil:
                let rel = attributes["rel"]?.lowercased() ?? "alternate"
                let href = SupportResolve.url(attributes["href"], base)
                if rel == "alternate", itemAlternate == nil { itemAlternate = href }
                if rel == "enclosure", item?.image == nil, attributes["type"]?.lowercased().hasPrefix("image/") == true {
                    item?.image = href
                }
            default: break
            }
        } else if underChannel {
            switch local {
            case "link" where attributes["href"] != nil:
                let rel = attributes["rel"]?.lowercased() ?? "alternate"
                if rel == "alternate", feed.site == nil { feed.site = SupportResolve.url(attributes["href"], base) }
            case "image" where attributes["href"] != nil:
                if feed.icon == nil { feed.icon = SupportResolve.url(attributes["href"], base) }
            default: break
            }
        }
    }

    /// The element on top of the stack sits right under the channel (RSS) or the feed (Atom).
    private var underChannel: Bool { parent == "channel" || (atomFeed && stack.count == 2) }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) { text += String(decoding: CDATABlock, as: UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let local = name
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { stack.removeLast(); text = "" }
        let isMedia = namespaceURI == Self.media
        if local == "item" || local == "entry", var current = item {
            let link = itemAlternate ?? itemSiteLink ?? (itemKey.flatMap { $0.hasPrefix("http") ? $0 : nil })
            current.link = link ?? ""
            current.key = itemKey ?? link ?? current.title
            current.date = itemDate ?? itemUpdated
            if current.title.isEmpty {
                current.title = NotchRSSSupport.headline(NotchRSSSupport.plainText(itemSummary.isEmpty ? itemHTML : itemSummary))
            }
            if current.image == nil {
                current.image = NotchRSSSupport.firstImage(in: itemHTML.isEmpty ? itemSummary : itemHTML, base: itemBase)
            }
            if !current.link.isEmpty, !current.key.isEmpty { feed.items.append(current) }
            item = nil
            return
        }
        if local == "image" && inImage && !isMedia { inImage = false; return }
        if item != nil {
            guard parent == "item" || parent == "entry" else { return }
            switch local {
            case "title" where !isMedia: item?.title = NotchRSSSupport.plainText(value)
            case "link" where !value.isEmpty: itemSiteLink = itemSiteLink ?? SupportResolve.url(value, base)
            case "guid", "id": if !value.isEmpty { itemKey = value }
            case "pubDate", "published", "issued", "date", "created": itemDate = itemDate ?? NotchRSSSupport.date(value)
            case "updated", "modified": itemUpdated = itemUpdated ?? NotchRSSSupport.date(value)
            case "encoded": itemHTML = value
            case "content" where !isMedia: itemHTML = value
            case "description" where !isMedia, "summary" where !isMedia: itemSummary = value
            default: break
            }
            return
        }
        if inImage, local == "url", parent == "image" {
            if feed.icon == nil { feed.icon = SupportResolve.url(value, base) }
            return
        }
        guard underChannel else { return }
        switch local {
        case "title" where feed.title.isEmpty: feed.title = NotchRSSSupport.plainText(value)
        case "link" where !value.isEmpty && feed.site == nil: feed.site = SupportResolve.url(value, base)
        case "icon", "logo": if feed.icon == nil { feed.icon = SupportResolve.url(value, base) }
        default: break
        }
    }
}

private enum SupportResolve {
    static func url(_ text: String?, _ base: URL?) -> String? { NotchRSSSupport.resolve(text, against: base) }
}

/// Collects outlines that name a feed, whatever folders hold them.
final class NotchRSSOPMLReader: NSObject, XMLParserDelegate {
    private(set) var found: [NotchRSSSupport.Outline] = []

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        guard name.lowercased() == "outline" else { return }
        let lower = Dictionary(attributes.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        guard let feed = lower["xmlurl"], let url = NotchRSSSupport.address(feed) else { return }
        let title = (lower["title"] ?? lower["text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        found.append(.init(url: url.absoluteString, title: title, site: lower["htmlurl"]))
    }
}
