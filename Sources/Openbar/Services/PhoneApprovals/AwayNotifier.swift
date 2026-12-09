// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import AppKit
import Combine
import CoreGraphics
import os

/// Notifications away from the computer through ntfy, Bark, Slack, Discord
/// and a webhook (#214), next to Telegram's own bridge. While the person is
/// away, each request and end of turn a channel is set to hear of goes out
/// there; ntfy's Allow and Deny come back on a second topic and answer the
/// request the way the island would, marked as coming from the phone.
@MainActor
final class AwayNotifier: ObservableObject {
    static let shared = AwayNotifier()
    private static let log = Logger(subsystem: "com.openbar.app", category: "away-notifications")

    /// The channels as Settings has them.
    @Published private(set) var channels: [AwayChannelSettings] = []
    /// Each channel's secret, once read from the keychain.
    @Published private(set) var secrets: [AwayChannelKind: AwayChannelSecret] = [:]
    /// What went wrong last, by channel, for Settings.
    @Published private(set) var problems: [AwayChannelKind: String] = [:]
    /// A test or a save under way.
    @Published private(set) var busy: Set<AwayChannelKind> = []

    /// A request told of: its one-time id for ntfy's buttons, and what each
    /// channel was sent, so Discord's message can say how it ended.
    private struct Open {
        let session: String
        let request: String
        let revision: String?
        let id: String
        var notice: AwayNotice
        var discord: String?
        var answering = false
        var settled = false
    }

    private var running = false
    private var subscriptions: Set<AnyCancellable> = []
    private var timer: Timer?
    private var resync: DispatchWorkItem?
    private var settings = PhoneSettings.load()
    private var open: [String: Open] = [:]
    private var byID: [String: String] = [:]
    private var ends: Set<String> = []
    private var endsReady = false
    private var listeners: [AwayChannelKind: Task<Void, Never>] = [:]
    private var listenKeys: [AwayChannelKind: String] = [:]
    private lazy var http = AwayHTTP()

    // MARK: Lifecycle

    /// Starts with the Sessions section.
    func start() {
        guard !running else { return }
        running = true
        channels = AwayChannelSettings.load()
        settings = PhoneSettings.load()
        loadSecrets()
        ClaudeSessionService.shared.$sessions
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.sync() } }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.settingsChanged() } }
            .store(in: &subscriptions)
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().publisher(for: Notification.Name(name))
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.sync() } }
                .store(in: &subscriptions)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.settingsChanged()
                self?.sync()
            }
        }
        sync()
    }

    func stop() {
        guard running else { return }
        running = false
        subscriptions.removeAll()
        timer?.invalidate()
        timer = nil
        for task in listeners.values { task.cancel() }
        listeners = [:]
        listenKeys = [:]
        endsReady = false
    }

    private func settingsChanged() {
        let next = AwayChannelSettings.load()
        let nextSettings = PhoneSettings.load()
        guard next != channels || nextSettings != settings else { return }
        let wasOn = Set(channels.filter(\.enabled).map(\.kind))
        channels = next
        settings = nextSettings
        // A channel switched on starts from now: nothing seen before goes out later.
        if !Set(next.filter(\.enabled).map(\.kind)).subtracting(wasOn).isEmpty { endsReady = false }
        listen()
        sync()
    }

    private func loadSecrets() {
        #if OPENBAR_DEVELOPMENT
        // Development builds only: stand-in channels for tests, never the keychain.
        if let text = ProcessInfo.processInfo.environment["OPENBAR_PHONE_TEST_SECRETS"],
           let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] {
            var found: [AwayChannelKind: AwayChannelSecret] = [:]
            for (key, value) in json {
                guard let kind = AwayChannelKind(rawValue: key),
                      let data = try? JSONSerialization.data(withJSONObject: value),
                      let secret = AwayChannelSecret.decode(String(decoding: data, as: UTF8.self)) else { continue }
                found[kind] = secret
            }
            secrets = found
            listen()
            return
        }
        #endif
        Task.detached(priority: .utility) {
            var found: [AwayChannelKind: AwayChannelSecret] = [:]
            for kind in AwayChannelKind.allCases {
                if let secret = AwayChannelSecret.decode(KeychainSecret.read(kind.secretName)) { found[kind] = secret }
            }
            await MainActor.run {
                let notifier = AwayNotifier.shared
                notifier.secrets = found
                notifier.listen()
                notifier.sync()
            }
        }
    }

    // MARK: Settings actions

    /// Adds a channel, or turns it back on, with what reaches it.
    func save(_ kind: AwayChannelKind, secret: AwayChannelSecret) async -> Bool {
        guard secret.complete(kind) else {
            problems[kind] = PhoneApprovalStrings.channelIncomplete(kind)
            return false
        }
        busy.insert(kind)
        defer { busy.remove(kind) }
        let text = secret.text
        let saved = await Task.detached(priority: .userInitiated) {
            KeychainSecret.write(text, kind.secretName, label: "Openbar \(kind.title)")
        }.value
        guard saved else {
            problems[kind] = PhoneApprovalStrings.keychainFailed
            return false
        }
        secrets[kind] = secret
        problems[kind] = nil
        var list = AwayChannelSettings.load()
        if let at = list.firstIndex(where: { $0.kind == kind }) {
            list[at].enabled = true
        } else {
            list.append(AwayChannelSettings(kind: kind))
        }
        AwayChannelSettings.save(list)
        settingsChanged()
        return true
    }

    /// Takes a channel out: it stops at once and its secret is deleted.
    func remove(_ kind: AwayChannelKind) {
        listeners[kind]?.cancel()
        listeners[kind] = nil
        listenKeys[kind] = nil
        secrets[kind] = nil
        problems[kind] = nil
        Task.detached(priority: .userInitiated) { KeychainSecret.delete(kind.secretName) }
        AwayChannelSettings.save(AwayChannelSettings.load().filter { $0.kind != kind })
        settingsChanged()
    }

    func update(_ channel: AwayChannelSettings) {
        var list = AwayChannelSettings.load()
        guard let at = list.firstIndex(where: { $0.kind == channel.kind }) else { return }
        list[at] = channel
        AwayChannelSettings.save(list)
        settingsChanged()
    }

    /// A test notification, with Allow and Deny where the channel can answer.
    func sendTest(_ kind: AwayChannelKind) {
        guard let secret = secrets[kind] else { return }
        busy.insert(kind)
        let notice = AwayNotices.test(at: Date())
        Task {
            let result = await post(notice, to: kind, secret: secret)
            busy.remove(kind)
            problems[kind] = result.failed ? PhoneApprovalStrings.channelFailed(kind) : nil
        }
    }

    // MARK: Sending

    /// Looks at what waits and what ended, and tells the channels.
    func sync() {
        guard running else { return }
        let targets = channels.filter { $0.enabled && secrets[$0.kind]?.complete($0.kind) == true }
        guard !targets.isEmpty else {
            open = [:]
            byID = [:]
            endsReady = false
            return
        }
        let service = ClaudeSessionService.shared
        let sessions = service.sessions.filter { $0.id != ClaudeSessionSample.id }
        var live: [String: (session: ClaudeSession, ask: ClaudePermission)] = [:]
        for session in sessions where !service.autoAllowed.contains(session.id) {
            for ask in session.asks { live[Self.key(session.id, ask.requestID)] = (session, ask) }
        }
        for (key, entry) in open where !entry.answering {
            if let now = live[key], !entry.settled, Self.revision(now.ask) == entry.revision { continue }
            if !entry.settled {
                let session = sessions.first { $0.id == entry.session }
                let answer = session?.phoneAnswers.last { $0.id == entry.request }
                let outcome: PhoneOutcome = live[key] != nil ? .changed
                    : answer.map { Self.outcome(of: $0.verdict) } ?? (session == nil ? .gone : .answeredElsewhere)
                settle(key, outcome, targets: targets)
            }
            open[key] = nil
            byID = byID.filter { $0.value != key }
        }
        let away = PhoneAway.sends(settings, locked: Self.locked(), idle: Self.idle())
        if away {
            var fresh = false
            for (key, item) in live where open[key] == nil {
                let event = AwayEvent.of(item.ask)
                let delivery = PhoneAway.delivery(item.session, event: event)
                let wanted = targets.filter { $0.eventSet.contains(event) }
                guard delivery != .skip, !wanted.isEmpty else { continue }
                if Date().timeIntervalSince(item.ask.since) < 1.5 { fresh = true; continue }
                let id = AwayNtfy.makeID()
                let name = service.displayName(item.session)
                let entry = Open(session: item.session.id, request: item.ask.requestID, revision: Self.revision(item.ask), id: id,
                                 notice: AwayNotices.request(item.ask, of: item.session, name: name, id: id, hideCode: false,
                                                             silent: delivery == .silent, at: Date()))
                open[key] = entry
                byID[id] = key
                for channel in wanted {
                    guard delivery == .ring || channel.kind.silent else { continue }
                    let notice = AwayNotices.request(item.ask, of: item.session, name: name, id: id, hideCode: channel.hideCode,
                                                     silent: delivery == .silent, at: Date())
                    send(notice, to: channel.kind, key: key)
                }
            }
            if fresh { scheduleResync() }
        }
        var current: Set<String> = []
        for session in sessions {
            guard let ending = NotchSessionWaitingSound.terminal(session) else { continue }
            let turn = session.turnStarted.map { String($0.timeIntervalSince1970) } ?? ending.id
            let id = "\(session.id)\u{1}\(turn)"
            current.insert(id)
            guard endsReady, away, !ends.contains(id), let event = AwayEvent.of(ending.kind) else { continue }
            let delivery = PhoneAway.delivery(session, event: event)
            guard delivery != .skip else { continue }
            let name = service.displayName(session)
            for channel in targets where channel.eventSet.contains(event) && (delivery == .ring || channel.kind.silent) {
                let notice = AwayNotices.ended(ending.kind, of: session, name: name, id: AwayNtfy.makeID(),
                                               hideCode: channel.hideCode, silent: delivery == .silent, at: Date())
                send(notice, to: channel.kind, key: nil)
            }
        }
        ends.formUnion(current)
        if ends.count > 2048 { ends = current }
        endsReady = true
    }

    private func scheduleResync() {
        resync?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.sync() } }
        resync = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    private func send(_ notice: AwayNotice, to kind: AwayChannelKind, key: String?) {
        guard let secret = secrets[kind] else { return }
        Task {
            let result = await post(notice, to: kind, secret: secret)
            if result.failed {
                problems[kind] = PhoneApprovalStrings.channelFailed(kind)
            } else if problems[kind] == PhoneApprovalStrings.channelFailed(kind) {
                problems[kind] = nil
            }
            if kind == .discord, let key, let message = result.message, var entry = open[key] {
                entry.discord = message
                open[key] = entry
            }
        }
    }

    /// Tells the channels that edit, and the webhook, how a request ended.
    private func settle(_ key: String, _ outcome: PhoneOutcome, targets: [AwayChannelSettings]) {
        guard var entry = open[key], !entry.settled else { return }
        entry.settled = true
        open[key] = entry
        var notice = entry.notice
        notice.kind = .settled
        notice.outcome = AwayNotices.outcome(outcome)
        notice.at = Date()
        for channel in targets where channel.eventSet.contains(notice.event ?? .permission) {
            switch channel.kind {
            case .discord:
                guard let message = entry.discord, let secret = secrets[.discord],
                      let base = AwayChannelSecret.webURL(secret.url ?? "") else { continue }
                var edited = notice
                edited.detail = channel.hideCode ? nil : entry.notice.detail
                Task { _ = await http.send(AwayPayloads.discord(edited), to: Self.discordMessage(base, message), method: "PATCH") }
            case .webhook:
                var told = notice
                told.detail = nil
                send(told, to: .webhook, key: nil)
            default:
                continue
            }
        }
    }

    /// Posts one notice; the message id Discord gave it.
    private func post(_ notice: AwayNotice, to kind: AwayChannelKind, secret: AwayChannelSecret) async -> AwayHTTP.Result {
        switch kind {
        case .ntfy:
            guard let base = secret.base(.ntfy), let topic = secret.topic else { return .init(failed: true) }
            return await http.send(AwayPayloads.ntfy(notice, topic: topic, server: base, token: secret.token), to: base,
                                   bearer: secret.token)
        case .bark:
            guard let base = secret.base(.bark), let key = secret.key else { return .init(failed: true) }
            return await http.send(AwayPayloads.bark(notice, key: key), to: base.appendingPathComponent("push"))
        case .slack:
            guard let url = AwayChannelSecret.webURL(secret.url ?? "") else { return .init(failed: true) }
            return await http.send(AwayPayloads.slack(notice), to: url)
        case .discord:
            guard let url = AwayChannelSecret.webURL(secret.url ?? ""),
                  var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return .init(failed: true) }
            parts.queryItems = (parts.queryItems ?? []).filter { $0.name != "wait" } + [URLQueryItem(name: "wait", value: "true")]
            guard let waiting = parts.url else { return .init(failed: true) }
            return await http.send(AwayPayloads.discord(notice), to: waiting)
        case .webhook:
            guard let url = AwayChannelSecret.webURL(secret.url ?? "") else { return .init(failed: true) }
            return await http.send(AwayPayloads.webhook(notice), to: url)
        }
    }

    private static func discordMessage(_ webhook: URL, _ message: String) -> URL {
        var parts = URLComponents(url: webhook, resolvingAgainstBaseURL: false)
        parts?.query = nil
        return (parts?.url ?? webhook).appendingPathComponent("messages").appendingPathComponent(message)
    }

    // MARK: ntfy's answers

    /// Listens on each ntfy channel's answer topic while it is on.
    private func listen() {
        let wanted = running ? channels.filter { $0.enabled && $0.kind.answers } : []
        for kind in Array(listeners.keys) where !wanted.contains(where: { $0.kind == kind }) {
            listeners[kind]?.cancel()
            listeners[kind] = nil
            listenKeys[kind] = nil
        }
        for channel in wanted {
            guard let secret = secrets[channel.kind], secret.complete(channel.kind), let base = secret.base(channel.kind),
                  let topic = secret.topic else { continue }
            let mark = secret.text
            if listenKeys[channel.kind] == mark, listeners[channel.kind] != nil { continue }
            listeners[channel.kind]?.cancel()
            listenKeys[channel.kind] = mark
            let url = base.appendingPathComponent(AwayNtfy.answerTopic(topic)).appendingPathComponent("json")
            let token = secret.token
            let http = http
            // Answers published before listening started are never acted on.
            let since = Int(Date().timeIntervalSince1970)
            listeners[channel.kind] = Task { [weak self] in
                var backoff: UInt64 = 2
                var from = since
                while !Task.isCancelled {
                    do {
                        for try await line in try await http.stream(url, since: from, bearer: token) {
                            backoff = 2
                            guard let data = line.data(using: .utf8),
                                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                                  json["event"] as? String == "message" else { continue }
                            if let time = json["time"] as? Int { from = max(from, time + 1) }
                            guard let text = json["message"] as? String, let answer = AwayNtfy.answer(text) else { continue }
                            await MainActor.run { self?.answered(answer.id, allow: answer.allow) }
                        }
                    } catch {
                        if Task.isCancelled { break }
                        AwayNotifier.log.info("ntfy: listening stopped, trying again")
                    }
                    try? await Task.sleep(nanoseconds: backoff * 1_000_000_000)
                    backoff = min(backoff * 2, 60)
                }
            }
        }
    }

    /// An answer from ntfy: only for a request still open, by the one-time
    /// id its notification carried, and only while it says what it said.
    private func answered(_ id: String, allow: Bool) {
        guard let key = byID[id], var entry = open[key], !entry.settled, !entry.answering else { return }
        let service = ClaudeSessionService.shared
        guard let ask = service.sessions.first(where: { $0.id == entry.session })?.ask(entry.request),
              !ask.asksQuestions, Self.revision(ask) == entry.revision else { return }
        entry.answering = true
        open[key] = entry
        byID[id] = nil
        service.decide(entry.session, request: entry.request, allow ? .allow : .deny, revision: entry.revision,
                       origin: .phone) { [weak self] answered in
            MainActor.assumeIsolated {
                guard let self, var entry = self.open[key] else { return }
                entry.answering = false
                self.open[key] = entry
                let outcome: PhoneOutcome = !answered ? .failed : PhoneMessages.isPlan(ask) ? (allow ? .planApproved(nil) : .keptPlanning)
                    : (allow ? .allowed : .denied)
                let targets = self.channels.filter { $0.enabled && self.secrets[$0.kind]?.complete($0.kind) == true }
                self.settle(key, outcome, targets: targets)
                Self.log.info("answered a request from ntfy")
            }
        }
    }

    // MARK: Helpers

    private static func key(_ session: String, _ request: String) -> String { session + "\u{1}" + request }

    private static func revision(_ ask: ClaudePermission) -> String? { ask.content.map { $0.revision(ask) } }

    private static func outcome(of verdict: ClaudePhoneAnswer.Verdict) -> PhoneOutcome {
        switch verdict {
        case .allowed: return .allowed
        case .always: return .always
        case .denied: return .denied
        case .planApproved: return .planApproved(nil)
        case .keptPlanning: return .keptPlanning
        case .answered: return .answered([])
        case .skipped: return .skipped
        }
    }

    private static func locked() -> Bool {
        KeepAwakeAutomationSupport.isScreenLocked(sessionDictionary: CGSessionCopyCurrentDictionary() as? [String: Any])
    }

    private static func idle() -> TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }
}

/// HTTPS posts without cookies, cache or redirects, and ntfy's stream of answers.
final class AwayHTTP: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    struct Result {
        var failed = false
        /// The id of the message Discord made.
        var message: String?
    }

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    private func request(_ url: URL, method: String, timeout: TimeInterval, bearer: String?) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Openbar/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        if let bearer, !bearer.isEmpty { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        return request
    }

    /// Posts JSON; fails on anything but a 2xx.
    func send(_ body: [String: Any], to url: URL, method: String = "POST", bearer: String? = nil) async -> Result {
        var request = request(url, method: method, timeout: 20, bearer: bearer)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return Result(failed: true) }
        request.httpBody = data
        guard let (reply, response) = try? await session.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            return Result(failed: true)
        }
        let json = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any]
        return Result(failed: false, message: json?["id"] as? String)
    }

    /// ntfy's JSON stream of a topic from a moment on, one message a line.
    func stream(_ url: URL, since: Int, bearer: String?) async throws -> AsyncThrowingStream<String, Error> {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.queryItems = [URLQueryItem(name: "since", value: String(since))]
        guard let address = parts?.url else { throw URLError(.badURL) }
        let request = request(address, method: "GET", timeout: 90, bearer: bearer)
        let (bytes, response) = try await session.bytes(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw URLError(.badServerResponse)
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
