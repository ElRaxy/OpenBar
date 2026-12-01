// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

import AppKit
import Foundation

/// The RSS section's feeds and posts (#339). Feeds are checked only while the
/// section is on, every 15 to 60 minutes, with the validators each server
/// gave last time, so an unchanged feed answers 304 and costs nothing. A feed
/// that fails keeps the posts it gave before and says why in Settings.
@MainActor
final class NotchRSSService: ObservableObject {
    static let shared = NotchRSSService()

    enum AddProblem: Equatable {
        case address, duplicate, opml
        case fetch(NotchRSSProblem)
    }

    @Published private(set) var feeds: [NotchRSSFeed] = []
    @Published private(set) var items: [NotchRSSItem] = []
    @Published private(set) var read: Set<String> = []
    @Published private(set) var refreshing = false
    @Published private(set) var adding = false
    @Published var addProblem: AddProblem?
    /// The feed the page shows alone; nil shows every feed.
    @Published var filter: String?

    private var timer: Timer?
    private var interval: NotchRSSInterval?
    private let session: URLSession

    private struct Stored: Codable {
        var feeds: [NotchRSSFeed]
        var items: [NotchRSSItem]
        var read: [String]
    }

    private let storeURL: URL?

    init(storeURL: URL? = PrivateFileStore.containerURL?.appendingPathComponent("RSS/state.json")) {
        self.storeURL = storeURL
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = NotchRSSSupport.timeout
        configuration.timeoutIntervalForResource = NotchRSSSupport.timeout * 3
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Openbar/\(version) (RSS; +https://github.com/wrr-studio/OpenBar)",
            "Accept": "application/rss+xml, application/atom+xml, application/feed+json, application/xml;q=0.9, text/xml;q=0.9, text/html;q=0.8, */*;q=0.5",
        ]
        session = URLSession(configuration: configuration)
        load()
    }

    var timeline: [NotchRSSItem] { NotchRSSSupport.timeline(items, feeds: feeds, showing: filter) }
    var unreadCount: Int { NotchRSSSupport.timeline(items, feeds: feeds).filter { !read.contains($0.id) }.count }
    func feed(_ id: String) -> NotchRSSFeed? { feeds.first { $0.id == id } }

    // MARK: Running

    func syncWithPreferences() {
        guard NotchRSSSupport.isEnabled() else { stop(); return }
        let wanted = NotchRSSInterval.current()
        guard timer == nil || interval != wanted else { return }
        timer?.invalidate()
        interval = wanted
        let timer = Timer(timeInterval: wanted.seconds, repeats: true) { _ in
            Task { @MainActor in NotchRSSService.shared.refresh() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // Coming on, or back after a while: whatever is older than one round is read now.
        let stale = Date().addingTimeInterval(-wanted.seconds)
        if feeds.contains(where: { ($0.checked ?? .distantPast) < stale }) { refresh() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        interval = nil
    }

    // MARK: Checking

    private enum Answer {
        case notModified
        case document(NotchRSSDocument, etag: String?, lastModified: String?, url: URL)
        case failed(NotchRSSProblem)
    }

    private func get(_ url: URL, etag: String? = nil, lastModified: String? = nil) async -> Answer {
        var request = URLRequest(url: url)
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if let lastModified { request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since") }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return .failed(.unreachable) }
        if http.statusCode == 304 { return .notModified }
        guard (200..<300).contains(http.statusCode) else { return .failed(.status(http.statusCode)) }
        guard data.count <= NotchRSSSupport.maximumSize else { return .failed(.notFeed) }
        let final = http.url ?? url
        return .document(NotchRSSSupport.document(data, base: final),
                         etag: http.value(forHTTPHeaderField: "ETag"),
                         lastModified: http.value(forHTTPHeaderField: "Last-Modified"), url: final)
    }

    /// Checks every feed at once; a check already running is left to finish.
    func refresh() {
        guard !refreshing, !feeds.isEmpty else { return }
        refreshing = true
        let current = feeds
        Task {
            await withTaskGroup(of: (String, Answer).self) { group in
                for feed in current {
                    // A feed read with validators it no longer has posts for asks afresh.
                    let cached = items.contains { $0.feed == feed.id }
                    group.addTask { [self] in
                        guard let url = URL(string: feed.url) else { return (feed.id, .failed(.notFeed)) }
                        return (feed.id, await get(url, etag: cached ? feed.etag : nil,
                                                   lastModified: cached ? feed.lastModified : nil))
                    }
                }
                for await (id, answer) in group { apply(answer, to: id) }
            }
            read = NotchRSSSupport.prune(read: read, items: items)
            refreshing = false
            save()
        }
    }

    private func apply(_ answer: Answer, to id: String) {
        guard let index = feeds.firstIndex(where: { $0.id == id }) else { return }
        var feed = feeds[index]
        feed.checked = Date()
        switch answer {
        case .notModified:
            feed.problem = nil
        case .failed(let problem):
            feed.problem = problem
        case .document(.feed(let parsed), let etag, let lastModified, _):
            if !parsed.title.isEmpty { feed.title = parsed.title }
            feed.site = parsed.site ?? feed.site
            feed.icon = parsed.icon ?? feed.icon
            feed.etag = etag
            feed.lastModified = lastModified
            feed.problem = nil
            let previous = items.filter { $0.feed == id }
            items = items.filter { $0.feed != id }
                + NotchRSSSupport.merge(parsed.items, feed: id, previous: previous, now: Date())
        case .document:
            feed.problem = .notFeed
        }
        feeds[index] = feed
    }

    // MARK: Editing

    /// Adds the feed at `typed`, or the first one a site's page names.
    @discardableResult
    func add(_ typed: String) async -> Bool {
        addProblem = nil
        guard let url = NotchRSSSupport.address(typed) else { addProblem = .address; return false }
        guard !isFollowed(url) else { addProblem = .duplicate; return false }
        adding = true
        defer { adding = false }
        var answer = await get(url)
        if case .document(.page(let named), _, _, _) = answer {
            answer = .failed(.notFeed)
            for link in named.prefix(3) {
                guard !isFollowed(link) else { addProblem = .duplicate; return false }
                let next = await get(link)
                if case .document(.feed, _, _, _) = next { answer = next; break }
            }
        }
        guard case .document(.feed(let parsed), let etag, let lastModified, let final) = answer else {
            if case .failed(let problem) = answer { addProblem = .fetch(problem) } else { addProblem = .fetch(.notFeed) }
            return false
        }
        guard !isFollowed(final) else { addProblem = .duplicate; return false }
        let id = UUID().uuidString
        feeds.append(NotchRSSFeed(id: id, url: final.absoluteString, title: parsed.title, site: parsed.site,
                                  icon: parsed.icon, etag: etag, lastModified: lastModified, checked: Date()))
        items += NotchRSSSupport.merge(parsed.items, feed: id, previous: [], now: Date())
        save()
        return true
    }

    private func isFollowed(_ url: URL) -> Bool {
        feeds.contains { NotchRSSSupport.sameFeed($0.url, url.absoluteString) }
    }

    func remove(_ id: String) {
        feeds.removeAll { $0.id == id }
        items.removeAll { $0.feed == id }
        read = NotchRSSSupport.prune(read: read, items: items)
        if filter == id { filter = nil }
        save()
    }

    func rename(_ id: String, to name: String) {
        guard let index = feeds.firstIndex(where: { $0.id == id }) else { return }
        feeds[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
    }

    func move(_ id: String, by offset: Int) {
        guard let from = feeds.firstIndex(where: { $0.id == id }) else { return }
        let to = from + offset
        guard feeds.indices.contains(to) else { return }
        feeds.swapAt(from, to)
        save()
    }

    // MARK: Reading

    func setRead(_ id: String, _ isRead: Bool) {
        if isRead { read.insert(id) } else { read.remove(id) }
        save()
    }

    /// Every post the page shows now, so a filtered page leaves the other feeds as they are.
    func markAllRead() {
        read.formUnion(timeline.map(\.id))
        save()
    }

    func open(_ item: NotchRSSItem) {
        guard let url = URL(string: item.link) else { return }
        NSWorkspace.shared.open(url)
        setRead(item.id, true)
    }

    func copyLink(_ item: NotchRSSItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.link, forType: .string)
    }

    // MARK: OPML

    /// Adds the file's feeds not already followed and checks them; nil when it names none.
    func importOPML(_ data: Data) -> Int? {
        let outlines = NotchRSSSupport.outlines(fromOPML: data)
        guard !outlines.isEmpty else { return nil }
        var added = 0
        for outline in outlines where !feeds.contains(where: { NotchRSSSupport.sameFeed($0.url, outline.url) }) {
            feeds.append(NotchRSSFeed(id: UUID().uuidString, url: outline.url, title: outline.title, site: outline.site))
            added += 1
        }
        save()
        if added > 0, !refreshing { refresh() }
        return added
    }

    func exportOPML() -> String { NotchRSSSupport.opml(feeds) }

    // MARK: Store

    private func load() {
        guard let storeURL, let data = try? Data(contentsOf: storeURL),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        feeds = stored.feeds
        items = stored.items
        read = Set(stored.read)
    }

    private func save() {
        guard let storeURL else { return }
        let stored = Stored(feeds: feeds, items: items, read: read.sorted())
        guard let data = try? JSONEncoder().encode(stored),
              PrivateFileStore.createDirectory(at: storeURL.deletingLastPathComponent()) else { return }
        PrivateFileStore.write(data, to: storeURL)
    }
}
