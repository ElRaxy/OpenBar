// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import AppKit
import Foundation

/// Discord's bot as a phone channel (#497): the phone bridge's Telegram
/// calls answered through Discord's REST API, and Discord's Gateway read
/// into Telegram's updates for getUpdates. HTTPS without cookies, cache or
/// redirects; the token is never logged. What needs no network is in
/// DiscordDialect.
actor DiscordAPI: PhoneTransport {
    static let defaultBase = "https://discord.com/api/v10"
    /// GUILDS, GUILD_MESSAGES, DIRECT_MESSAGES and MESSAGE_CONTENT.
    static let intents = 1 | 1 << 9 | 1 << 12 | 1 << 15
    /// Without getUpdates for this long, the Gateway closes until the next one.
    static let idleAfter: TimeInterval = 120
    /// A slash command's "thinking…" waits this long for the bridge's answer.
    static let commandWait: TimeInterval = 10
    /// An interaction's token works this long.
    static let tokenFor: TimeInterval = 900
    /// A force_reply prompt stands for the next message this long.
    static let promptFor: TimeInterval = 600
    /// Typing lasts ten seconds on Discord; renewed at most this often.
    static let typingEvery: TimeInterval = 8
    /// A request refused for a missing permission isn't sent again this soon:
    /// Discord shuts out an address after too many refused requests.
    static let refusedFor: TimeInterval = 60
    /// An empty message makes the Gateway start afresh at most this often.
    static let intentCheck: TimeInterval = 600
    /// Discord lets a thread be renamed twice in ten minutes.
    static let renames = 2
    static let renameWindow: TimeInterval = 600
    /// What came while the Gateway was down is fetched back this far.
    static let backfillFor: TimeInterval = 600
    /// Files a bot may fetch.
    static let downloadLimit = 25 * 1024 * 1024
    /// Mention the linked person on messages that ring, so a phone surely
    /// sounds. Off: being a member of the session's thread is enough.
    static let mentionOnRing = false

    /// The REST API's address: Discord's, or a stand-in in development builds.
    static var base: String {
        var base = defaultBase
        #if OPENBAR_DEVELOPMENT
        if let custom = ProcessInfo.processInfo.environment["OPENBAR_DISCORD_API"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty { base = custom }
        #endif
        while base.hasSuffix("/") { base.removeLast() }
        return base
    }

    /// A stand-in Gateway, development builds only (ws:// allowed there).
    static var gatewayOverride: URL? {
        #if OPENBAR_DEVELOPMENT
        if let text = ProcessInfo.processInfo.environment["OPENBAR_DISCORD_GATEWAY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
           let url = URL(string: text), ["ws", "wss"].contains(url.scheme?.lowercased() ?? "") {
            return url
        }
        #endif
        return nil
    }

    /// Discord's own Gateway only (wss on discord.gg), or the stand-in's host.
    static func gatewayURL(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text) else { return nil }
        if let custom = gatewayOverride {
            return url.scheme == custom.scheme && url.host == custom.host ? url : nil
        }
        guard url.scheme?.lowercased() == "wss", let host = url.host?.lowercased(),
              host == "discord.gg" || host.hasSuffix(".discord.gg") else { return nil }
        return url
    }

    private let token: String
    private let session: URLSession
    private let wake: DiscordWake
    private let restBase = DiscordAPI.base
    private var closed = false
    /// The token was refused: nothing more is asked with it.
    private var revoked = false

    // Who and where.
    private var botID: String?
    /// The roles servers give the bot: mentioning one is mentioning the bot.
    private var botRoles: Set<String> = []
    /// When an empty message from the person last made the Gateway start
    /// afresh, to learn whether Message Content Intent is off.
    private var intentCheckedAt: Date?
    private var appID: String?
    private var linkedChat: Int64?
    private var linkedUser: Int64?
    private var linkedGuild: String?
    /// The channel a thread belongs to, and channels known not to be threads.
    private var parents: [String: String] = [:]
    private var notThreads: Set<String> = []
    /// The channel each recent message is in, for edits, deletions and reactions.
    private var channelOf: [Int64: Int64] = [:]
    private var channelOrder: [Int64] = []

    // What the bridge's earlier calls left to finish.
    private var nonces: Set<String> = []
    private var nonceOrder: [String] = []
    private var reacted: Set<Int64> = []
    private var typedAt: [Int64: Date] = [:]
    private var prompts: [String: (message: Int64, at: Date)] = [:]
    private var interactions: [String: (token: String, app: String, at: Date)] = [:]
    private var commandsWaiting: [String: [(token: String, app: String)]] = [:]
    /// Slash commands' answers, edited through their interaction while its token lasts.
    private var responses: [Int64: (token: String, app: String, at: Date)] = [:]
    private var refusedUntil: [String: (until: Date, failure: PhoneFailure)] = [:]
    private var renameWanted: [String: String] = [:]
    private var renamedAt: [String: [Date]] = [:]
    private var renameTimers: [String: Task<Void, Never>] = [:]

    // Rate limits, per route and its channel, server or webhook.
    private var bucketOf: [String: String] = [:]
    private var buckets: [String: (remaining: Int, reset: Date)] = [:]
    private var globalUntil: Date?

    // getUpdates.
    private var queue: [[String: Any]] = []
    /// Counted from the clock, so a new token's updates come after the old one's offset.
    private var nextUpdate = Int64(Date().timeIntervalSince1970 * 1000)
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var lastPoll = Date.distantPast
    private var pendingProblem: String?
    private var seenIDs: Set<String> = []
    private var seenOrder: [String] = []
    /// Where the person wrote last, and when: fetched back after a fresh start.
    private var lastMessage: [String: String] = [:]
    private var activeAt: [String: Date] = [:]

    // The Gateway.
    private enum Refusal { case unauthorized, intentOff, broken }
    private var socket: URLSessionWebSocketTask?
    private var generation = 0
    private var connecting = false
    private var sequence: Int?
    private var sessionID: String?
    private var resumeURL: String?
    private var acked = true
    private var heartbeat: Task<Void, Never>?
    private var reconnect: Task<Void, Never>?
    /// Which reconnect is the current one: a cancelled one never connects.
    private var reconnectGeneration = 0
    private var idle: Task<Void, Never>?
    private var tries = 0
    /// A session was made while getUpdates was called: a new one fetches what came between.
    private var identified = false
    private var refusal: (kind: Refusal, until: Date)?

    init(token: String) {
        self.token = token
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.waitsForConnectivity = false
        session = URLSession(configuration: config, delegate: DiscordSessionDelegate(), delegateQueue: nil)
        // Asleep, the Gateway's connection dies without a word: it starts again on waking.
        let wake = DiscordWake()
        self.wake = wake
        wake.observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak wake] _ in
                guard let api = wake?.api else { return }
                Task { await api.woke() }
            }
        wake.api = self
    }

    deinit {
        if let observer = wake.observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        session.invalidateAndCancel()
    }

    nonisolated func close() {
        Task { await self.shutdown() }
    }

    private func shutdown() {
        guard !closed else { return }
        closed = true
        closeSocket(ending: true)
        cancelReconnect()
        idle?.cancel()
        renameTimers.values.forEach { $0.cancel() }
        renameTimers = [:]
        wakeAll()
    }

    // MARK: The bridge's calls

    func call(_ method: String, _ body: [String: Any], timeout: TimeInterval) async throws -> Any {
        guard !closed else { throw PhoneFailure.network }
        if revoked { throw PhoneFailure.unauthorized }
        switch method {
        case "getUpdates": return try await updates(body)
        case "getMe": return try await me(body)
        case "getFile":
            guard let file = body["file_id"] as? String, !file.isEmpty else { throw PhoneFailure.refused(400, "bad request") }
            return ["file_id": file, "file_path": file]
        case "setMyCommands": return try await setCommands(body)
        case "createForumTopic": return try await makeThread(body)
        case "editForumTopic": return rename(body)
        case "sendChatAction":
            guard let channel = DiscordDialect.channel(of: body) else { return true }
            if let at = typedAt[channel], Date().timeIntervalSince(at) < Self.typingEvery { return true }
            typedAt[channel] = Date()
        case "setMessageReaction":
            if let message = DiscordDialect.snow(body["message_id"]), reacted.contains(message) { return true }
        default: break
        }
        var target = DiscordDialect.Target(app: appID)
        if let message = DiscordDialect.snow(body["message_id"]) { target.channel = channelOf[message] }
        if method == "sendMessage" { target.nonce = newNonce() }
        if method == "answerCallbackQuery", let tap = (body["callback_query_id"] as? String).flatMap({ interactions[$0] }) {
            target.app = tap.app
            target.token = tap.token
        }
        guard var request = DiscordDialect.request(method, body, target: target) else {
            // A tap answered without words: Discord heard back when it came.
            if method == "answerCallbackQuery" { return true }
            throw PhoneFailure.refused(400, DiscordDialect.refused)
        }
        if Self.mentionOnRing, method == "sendMessage", var json = request.json as? [String: Any],
           (json["flags"] as? Int ?? 0) & DiscordDialect.silent == 0, let user = linkedUser,
           let content = json["content"] as? String, !content.isEmpty {
            json["content"] = PhoneHTML.clip("<@\(user)> " + content, utf16: DiscordDialect.contentLimit).text
            json["allowed_mentions"] = ["parse": [String](), "users": [String(user)]]
            request.json = json
        }
        learnThread(body)
        if method == "sendMessage", let channel = DiscordDialect.channel(of: body),
           let answer = try await answerCommand(String(channel), body) {
            return answer
        }
        if ["editMessageText", "editMessageReplyMarkup", "deleteMessage"].contains(method),
           let edited = try await editAnswer(method, body) {
            return edited
        }
        let result = try await send(request, timeout: timeout)
        switch method {
        case "sendMessage":
            let message = result as? [String: Any] ?? [:]
            if let id = DiscordDialect.snow(message["id"]), let channel = DiscordDialect.snow(message["channel_id"]) {
                remember(id, in: channel)
                wrote(id, in: String(channel))
                if (body["reply_markup"] as? [String: Any])?["force_reply"] != nil { prompts[String(channel)] = (id, Date()) }
                await answered(String(channel))
            }
            return Self.sent(message)
        case "editMessageText", "editMessageReplyMarkup":
            return Self.sent(result as? [String: Any] ?? [:])
        case "setMessageReaction":
            if let message = DiscordDialect.snow(body["message_id"]) {
                reacted.insert(message)
                if reacted.count > 1000 { reacted.removeAll() }
            }
            return true
        default:
            return true
        }
    }

    /// A message Discord made, as the bridge reads Telegram's: its id and chat.
    private static func sent(_ message: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        if let id = DiscordDialect.snow(message["id"]) { out["message_id"] = NSNumber(value: id) }
        if let channel = DiscordDialect.snow(message["channel_id"]) { out["chat"] = ["id": NSNumber(value: channel)] }
        return out
    }

    func upload(_ method: String, _ fields: [String: Any], files: [PhoneUpload], timeout: TimeInterval) async throws -> Any {
        guard !closed else { throw PhoneFailure.network }
        if revoked { throw PhoneFailure.unauthorized }
        guard let form = DiscordDialect.form(DiscordDialect.formFields(fields), files: files, nonce: newNonce()) else {
            throw PhoneFailure.refused(400, DiscordDialect.refused)
        }
        let request = DiscordDialect.Request(verb: "POST", path: "/channels/\(form.channel)/messages", json: form.payload)
        learnThread(fields)
        let message = try await send(request, files: form.files, timeout: timeout) as? [String: Any] ?? [:]
        if let id = DiscordDialect.snow(message["id"]), let channel = DiscordDialect.snow(message["channel_id"]) {
            remember(id, in: channel)
            wrote(id, in: String(channel))
            await answered(String(channel))
        }
        let sent = Self.sent(message)
        // An album is one message here; Telegram answers with one a picture.
        return method == "sendMediaGroup" ? [sent] : sent
    }

    func download(_ filePath: String, timeout: TimeInterval) async throws -> Data {
        guard let url = URL(string: filePath), let host = url.host?.lowercased() else {
            throw PhoneFailure.refused(400, "file not available")
        }
        // Only Discord's file servers, over HTTPS; a stand-in's own address in development.
        var allowed = url.scheme?.lowercased() == "https" && ["cdn.discordapp.com", "media.discordapp.net"].contains(host)
        if restBase != Self.defaultBase, let stand = URL(string: restBase), stand.host?.lowercased() == host,
           stand.scheme == url.scheme { allowed = true }
        guard allowed else { throw PhoneFailure.refused(400, "file not available") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue(Self.agent, forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw PhoneFailure.network
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, data.count <= Self.downloadLimit else {
            throw (400..<500).contains(status) ? PhoneFailure.refused(status, "file not available") : PhoneFailure.network
        }
        return data
    }

    // MARK: getUpdates

    private func updates(_ body: [String: Any]) async throws -> Any {
        lastPoll = Date()
        watchIdle()
        openGateway()
        let offset = (body["offset"] as? NSNumber)?.int64Value ?? 0
        // Numbers never fall behind what the bridge read (a clock set back,
        // then a new token), or every update would fall below its offset.
        nextUpdate = max(nextUpdate, offset - 1)
        if offset == -1 {
            // Taps and messages from while nothing listened are dropped. A
            // problem waits for the reads that follow, which tell Settings.
            if revoked { throw PhoneFailure.unauthorized }
            queue.removeAll()
            return [[String: Any]]()
        }
        try refusalFailure()
        if let problem = pendingProblem {
            pendingProblem = nil
            throw PhoneFailure.problem(problem)
        }
        queue.removeAll { (($0["update_id"] as? NSNumber)?.int64Value ?? 0) < offset }
        let wait = (body["timeout"] as? NSNumber)?.doubleValue ?? 0
        if queue.isEmpty, wait > 0 { await waitForUpdate(wait) }
        lastPoll = Date()
        guard !closed else { throw PhoneFailure.network }
        try refusalFailure()
        return queue
    }

    /// Why the Gateway can't be read: a refused token, Message Content Intent
    /// off (until a connection works again), or a wait Discord asked for.
    private func refusalFailure() throws {
        guard let refusal else { return }
        switch refusal.kind {
        case .unauthorized: throw PhoneFailure.unauthorized
        case .intentOff: throw PhoneFailure.problem(PhoneProblem.intentOff)
        case .broken: if refusal.until > Date() { throw PhoneFailure.network }
        }
    }

    private func waitForUpdate(_ seconds: TimeInterval) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                guard queue.isEmpty, !closed, refusal == nil || refusal?.kind == .broken else { return continuation.resume() }
                waiters[id] = continuation
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(seconds))
                    await self?.wake(id)
                }
            }
        } onCancel: {
            Task { await self.wake(id) }
        }
    }

    private func wake(_ id: UUID) {
        waiters.removeValue(forKey: id)?.resume()
    }

    private func wakeAll() {
        let all = waiters.values
        waiters = [:]
        all.forEach { $0.resume() }
    }

    private func push(_ update: [String: Any]) {
        var update = update
        nextUpdate += 1
        update["update_id"] = NSNumber(value: nextUpdate)
        queue.append(update)
        if queue.count > 500 { queue.removeFirst(queue.count - 500) }
        wakeAll()
    }

    /// The Gateway stays open only while getUpdates is called.
    private func watchIdle() {
        guard idle == nil else { return }
        idle = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self, await self.idleCheck() else { return }
            }
        }
    }

    /// False once the Gateway was closed for want of getUpdates.
    private func idleCheck() -> Bool {
        guard Date().timeIntervalSince(lastPoll) > Self.idleAfter else { return true }
        closeSocket(ending: true)
        cancelReconnect()
        idle = nil
        // Nothing listened meanwhile: what comes before the next session is dropped, not fetched back.
        identified = false
        return false
    }

    // MARK: getMe

    private func me(_ body: [String: Any]) async throws -> Any {
        let user = try await send(.init(verb: "GET", path: "/users/@me", json: nil)) as? [String: Any] ?? [:]
        // A person's own token works too, and is never taken: only a bot's says so.
        guard user["bot"] as? Bool == true, let id = user["id"] as? String else { throw PhoneFailure.unauthorized }
        botID = id
        if appID == nil {
            let app = (try? await send(.init(verb: "GET", path: "/oauth2/applications/@me", json: nil))) as? [String: Any]
            appID = app?["id"] as? String
        }
        let name = user["username"] as? String ?? "bot"
        var result: [String: Any] = ["id": NSNumber(value: Int64(id) ?? 0), "is_bot": NSNumber(value: true), "username": name,
                                     "first_name": (user["global_name"] as? String) ?? name,
                                     "has_topics_enabled": NSNumber(value: false)]
        if let appID { result["application_id"] = appID }
        guard let chat = DiscordDialect.snow(body["chat_id"]) else { return result }
        linkedChat = chat
        linkedUser = DiscordDialect.snow(body["user_id"])
        do {
            let channel = try await send(.init(verb: "GET", path: "/channels/\(chat)", json: nil), scope: .chat) as? [String: Any] ?? [:]
            let type = (channel["type"] as? NSNumber)?.intValue ?? -1
            // A server's text channel keeps a thread per session; a DM can't,
            // nor an announcement channel (it takes threads of its own kind only).
            result["has_topics_enabled"] = NSNumber(value: type == 0)
            linkedGuild = channel["guild_id"] as? String
            if let guild = linkedGuild,
               let info = (try? await send(.init(verb: "GET", path: "/guilds/\(guild)?with_counts=true", json: nil))) as? [String: Any],
               let count = info["approximate_member_count"] as? NSNumber {
                // The people there besides the bot itself: one means the person alone.
                result["member_count"] = NSNumber(value: max(0, count.intValue - 1))
            }
        } catch PhoneFailure.network {
            throw PhoneFailure.network
        } catch {
            // The channel is gone or out of reach; sending there says so.
        }
        return result
    }

    // MARK: Threads

    private func makeThread(_ body: [String: Any]) async throws -> Any {
        guard let chat = DiscordDialect.snow(body["chat_id"]),
              let request = DiscordDialect.request("createForumTopic", body) else { throw PhoneFailure.refused(400, DiscordDialect.refused) }
        let name = body["name"] as? String ?? ""
        var made: [String: Any]
        if linkedUser == nil {
            // A private thread is seen by its members only: without the person
            // known (getMe tells), they couldn't be added to it.
            made = try await send(DiscordDialect.publicThread(chat: chat, name: name)) as? [String: Any] ?? [:]
        } else {
            do {
                made = try await send(request) as? [String: Any] ?? [:]
            } catch let failure as PhoneFailure {
                switch failure {
                case .problem(_), .refused(_, _):
                    if case .refused(_, let reason) = failure, PhoneRefusal.blocked(reason) { throw failure }
                    // Private threads can't be made here: a public one instead.
                    made = try await send(DiscordDialect.publicThread(chat: chat, name: name)) as? [String: Any] ?? [:]
                default:
                    throw failure
                }
            }
        }
        guard let id = made["id"] as? String, let thread = Int64(id) else { throw PhoneFailure.network }
        parents[id] = String(chat)
        activeAt[id] = Date()
        // A member of the thread hears of it and sees it in the list.
        if let user = linkedUser {
            _ = try? await send(.init(verb: "PUT", path: "/channels/\(id)/thread-members/\(user)", json: nil))
        }
        return ["message_thread_id": NSNumber(value: thread), "name": made["name"] as? String ?? ""]
    }

    /// A thread's new name goes once Discord's limit lets it; only the last one wanted.
    private func rename(_ body: [String: Any]) -> Any {
        guard let request = DiscordDialect.request("editForumTopic", body), let thread = request.channel else { return true }
        renameWanted[thread] = (request.json as? [String: Any])?["name"] as? String
        pumpRename(thread)
        return true
    }

    private func pumpRename(_ thread: String) {
        guard !closed, renameTimers[thread] == nil, let name = renameWanted[thread] else { return }
        let now = Date()
        let recent = (renamedAt[thread] ?? []).filter { now.timeIntervalSince($0) < Self.renameWindow }
        renamedAt[thread] = recent
        let wait = recent.count < Self.renames ? 0 : Self.renameWindow - now.timeIntervalSince(recent[0]) + 1
        renameTimers[thread] = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            await self?.sendRename(thread, name)
        }
    }

    private func sendRename(_ thread: String, _ name: String) async {
        guard !closed else { return }
        let wanted = renameWanted[thread] ?? name
        var retry = false
        do {
            _ = try await send(.init(verb: "PATCH", path: "/channels/\(thread)", json: ["name": wanted]), scope: .thread)
            renamedAt[thread, default: []].append(Date())
            if renameWanted[thread] == wanted { renameWanted[thread] = nil }
        } catch PhoneFailure.network {
            // Didn't reach Discord, or its limit holds: again in a while.
            retry = true
        } catch PhoneFailure.tooMany(_) {
            retry = true
        } catch {
            renameWanted[thread] = nil
        }
        renameTimers[thread] = nil
        guard retry else { return pumpRename(thread) }
        renameTimers[thread] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            await self?.retryRename(thread)
        }
    }

    private func retryRename(_ thread: String) {
        renameTimers[thread] = nil
        pumpRename(thread)
    }

    // MARK: Commands and taps

    private func application() async throws -> String {
        if let appID { return appID }
        let app = try await send(.init(verb: "GET", path: "/oauth2/applications/@me", json: nil)) as? [String: Any]
        guard let id = app?["id"] as? String else { throw PhoneFailure.network }
        appID = id
        return id
    }

    /// The slash commands, registered only when they changed: Discord allows
    /// few new ones a day.
    private func setCommands(_ body: [String: Any]) async throws -> Any {
        let app = try await application()
        guard let request = DiscordDialect.request("setMyCommands", body, target: .init(app: app)) else { return true }
        let wanted = request.json as? [[String: Any]] ?? []
        let registered = try await send(.init(verb: "GET", path: "/applications/\(app)/commands", json: nil)) as? [[String: Any]] ?? []
        func names(_ list: [[String: Any]]) -> [String] {
            list.map { "\($0["name"] as? String ?? "")\u{1}\($0["description"] as? String ?? "")" }.sorted()
        }
        if names(registered) != names(wanted) { _ = try await send(request) }
        return true
    }

    /// The bridge's message where a slash command waits: it takes the place
    /// of the command's "thinking…". Nil when none waits there, or the
    /// "thinking…" couldn't be replaced (it goes, and the message is sent as any).
    private func answerCommand(_ channel: String, _ body: [String: Any]) async throws -> Any? {
        guard var waiting = commandsWaiting[channel], !waiting.isEmpty else { return nil }
        let command = waiting.removeFirst()
        commandsWaiting[channel] = waiting.isEmpty ? nil : waiting
        var json = DiscordDialect.message(body, nonce: nil, edit: true)
        json["flags"] = nil
        let path = "/webhooks/\(command.app)/\(command.token)/messages/@original"
        guard let made = try? await send(.init(verb: "PATCH", path: path, json: json), scope: .other) as? [String: Any],
              let id = DiscordDialect.snow(made["id"]) else {
            await dropThinking(command.app, command.token)
            return nil
        }
        remember(id, in: Int64(channel) ?? 0)
        wrote(id, in: channel)
        responses[id] = (command.token, command.app, Date())
        if responses.count > 200 { responses = responses.filter { Date().timeIntervalSince($0.value.at) < Self.tokenFor } }
        if (body["reply_markup"] as? [String: Any])?["force_reply"] != nil { prompts[channel] = (id, Date()) }
        // Any other command there is answered too.
        await answered(channel)
        return ["message_id": NSNumber(value: id), "chat": ["id": NSNumber(value: DiscordDialect.snow(body["chat_id"]) ?? 0)]]
    }

    /// An edit or deletion of a command's answer, through its interaction
    /// while the token lasts; nil for any other message.
    private func editAnswer(_ method: String, _ body: [String: Any]) async throws -> Any? {
        guard let id = DiscordDialect.snow(body["message_id"]), let answer = responses[id],
              Date().timeIntervalSince(answer.at) < Self.tokenFor else { return nil }
        let path = "/webhooks/\(answer.app)/\(answer.token)/messages/\(id)"
        switch method {
        case "deleteMessage":
            _ = try await send(.init(verb: "DELETE", path: path, json: nil), scope: .message)
            responses[id] = nil
            return true
        case "editMessageReplyMarkup":
            let keyboard = (body["reply_markup"] as? [String: Any])?["inline_keyboard"]
            _ = try await send(.init(verb: "PATCH", path: path, json: ["components": DiscordDialect.components(keyboard)]), scope: .message)
        default:
            var json = DiscordDialect.message(body, nonce: nil, edit: true)
            json["flags"] = nil
            _ = try await send(.init(verb: "PATCH", path: path, json: json), scope: .message)
        }
        return ["message_id": NSNumber(value: id)]
    }

    /// The bridge answered in a channel where a slash command waits: its
    /// "thinking…" goes.
    private func answered(_ channel: String) async {
        for waiting in commandsWaiting.removeValue(forKey: channel) ?? [] { await dropThinking(waiting.app, waiting.token) }
    }

    private func dropThinking(_ app: String, _ token: String) async {
        _ = try? await send(.init(verb: "DELETE", path: "/webhooks/\(app)/\(token)/messages/@original", json: nil))
    }

    private func commandTimedOut(_ channel: String, _ token: String) async {
        guard let waiting = commandsWaiting[channel]?.first(where: { $0.token == token }) else { return }
        commandsWaiting[channel]?.removeAll { $0.token == token }
        if commandsWaiting[channel]?.isEmpty == true { commandsWaiting[channel] = nil }
        await dropThinking(waiting.app, waiting.token)
    }

    // MARK: REST

    static var agent: String { "DiscordBot (https://openbar.run, \(AppInfo.version))" }

    /// A thread the bridge names with its chat (one kept from an earlier run,
    /// say): it is that chat's, and an error about it is about a thread.
    private func learnThread(_ body: [String: Any]) {
        guard let thread = DiscordDialect.snow(body["message_thread_id"]), let chat = DiscordDialect.snow(body["chat_id"]),
              parents[String(thread)] == nil else { return }
        parents[String(thread)] = String(chat)
        notThreads.remove(String(thread))
    }

    /// The newest message in a channel the person may answer in, and when:
    /// after a fresh start, what came after it is fetched back.
    private func wrote(_ message: Int64, in channel: String) {
        if (lastMessage[channel].flatMap { Int64($0) } ?? 0) < message { lastMessage[channel] = String(message) }
        activeAt[channel] = Date()
    }

    private func remember(_ message: Int64, in channel: Int64) {
        if channelOf[message] == nil { channelOrder.append(message) }
        channelOf[message] = channel
        if channelOrder.count > 2000 { channelOf[channelOrder.removeFirst()] = nil }
    }

    private func newNonce() -> String {
        let nonce = String(UInt64.random(in: 1_000_000_000_000_000...9_000_000_000_000_000_000))
        nonces.insert(nonce)
        nonceOrder.append(nonce)
        if nonceOrder.count > 500 { nonces.remove(nonceOrder.removeFirst()) }
        return nonce
    }

    /// What a request is about, which decides what its error means: a
    /// message, the linked chat, a session's thread or anything else.
    private func scope(_ request: DiscordDialect.Request) -> DiscordDialect.Scope {
        guard let channel = request.channel else { return .other }
        if request.path.contains("/messages/") { return .message }
        if let linkedChat, channel == String(linkedChat) { return .chat }
        if parents[channel] != nil { return .thread }
        return .other
    }

    /// A route's limits, kept apart per channel, server or webhook.
    private static func route(_ request: DiscordDialect.Request) -> (route: String, major: String) {
        let parts = request.path.split(separator: "?")[0].split(separator: "/").map(String.init)
        var major = ""
        if parts.count >= 2, ["channels", "guilds", "webhooks"].contains(parts[0]) {
            major = parts[0] + "/" + parts[1] + (parts[0] == "webhooks" && parts.count >= 3 ? "/" + parts[2] : "")
        }
        let tokens = ["webhooks", "interactions"].contains(parts.first ?? "")
        let template = parts.enumerated().map { index, part -> String in
            if index > 0, parts[index - 1] == "reactions" { return "{emoji}" }
            // An interaction's id and token are new every time: one route for all of them.
            if tokens, index == 2 { return "{token}" }
            return (index != 1 || tokens) && part.allSatisfy(\.isNumber) ? "{id}" : part
        }.joined(separator: "/")
        return (request.verb + " " + template, major)
    }

    private func send(_ request: DiscordDialect.Request, scope: DiscordDialect.Scope? = nil, files: [PhoneUpload]? = nil,
                      timeout: TimeInterval = 20, retried: Bool = false) async throws -> Any {
        guard !closed else { throw PhoneFailure.network }
        if revoked { throw PhoneFailure.unauthorized }
        let scope = scope ?? self.scope(request)
        let (route, major) = Self.route(request)
        // A refusal is kept by the route and its channel, and by what it makes:
        // a private thread may be refused where a public one isn't, a file
        // where words aren't.
        var refusedKey = route + "|" + major
        if let kind = (request.json as? [String: Any])?["type"] as? Int { refusedKey += "#\(kind)" }
        if files?.isEmpty == false { refusedKey += "#files" }
        if let refusal = refusedUntil[refusedKey] {
            if refusal.until > Date() { throw refusal.failure }
            refusedUntil[refusedKey] = nil
        }
        var wait: TimeInterval = 0
        if let globalUntil { wait = globalUntil.timeIntervalSinceNow }
        if let bucket = buckets[(bucketOf[route] ?? route) + "|" + major], bucket.remaining <= 0 {
            wait = max(wait, bucket.reset.timeIntervalSinceNow)
        }
        // A long wait can't hold the bridge's queue: the next look tries again.
        if wait > 5 { throw PhoneFailure.network }
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        guard let url = URL(string: restBase + request.path) else { throw PhoneFailure.refused(400, DiscordDialect.refused) }
        var urlRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        urlRequest.httpMethod = request.verb
        urlRequest.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue(Self.agent, forHTTPHeaderField: "User-Agent")
        if let files, !files.isEmpty {
            let boundary = "openbar-\(UUID().uuidString)"
            urlRequest.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            urlRequest.httpBody = Self.multipart(request.json, files: files, boundary: boundary)
        } else if let json = request.json {
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            urlRequest.httpBody = try? JSONSerialization.data(withJSONObject: json)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: urlRequest)
        } catch {
            throw PhoneFailure.network
        }
        guard let http = response as? HTTPURLResponse else { throw PhoneFailure.network }
        if let bucket = http.value(forHTTPHeaderField: "X-RateLimit-Bucket") {
            bucketOf[route] = bucket
            if let remaining = http.value(forHTTPHeaderField: "X-RateLimit-Remaining").flatMap(Int.init),
               let after = http.value(forHTTPHeaderField: "X-RateLimit-Reset-After").flatMap(Double.init) {
                buckets[bucket + "|" + major] = (remaining, Date().addingTimeInterval(after))
                // A webhook's limits are per token: the spent ones go.
                if buckets.count > 300 { buckets = buckets.filter { $0.value.reset > Date() } }
            }
        }
        if (200..<300).contains(http.statusCode) {
            if data.isEmpty { return NSNull() }
            return (try? JSONSerialization.jsonObject(with: data)) ?? NSNull()
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let code = (json["code"] as? NSNumber)?.intValue
        let header = http.value(forHTTPHeaderField: "Retry-After")
        if http.statusCode == 429 {
            let until = Date().addingTimeInterval(DiscordDialect.retryAfter(json, header: header))
            if json["global"] as? Bool == true {
                globalUntil = until
            } else {
                buckets[(bucketOf[route] ?? route) + "|" + major] = (0, until)
            }
        }
        // A thread put away for want of messages: back out of the archive, and once more.
        if code == 50083, !retried, let thread = request.channel, scope == .thread || scope == .message {
            _ = try? await send(.init(verb: "PATCH", path: "/channels/\(thread)", json: ["archived": false]), scope: .thread, retried: true)
            return try await send(request, scope: scope, files: files, timeout: timeout, retried: true)
        }
        var failure = DiscordDialect.failure(status: http.statusCode, body: json, scope: scope, retryHeader: header)
        // An interaction's token is its own: one refused says nothing of the bot's.
        if failure == .unauthorized, request.path.hasPrefix("/webhooks/") || request.path.hasPrefix("/interactions/") {
            failure = .refused(401, DiscordDialect.queryOld)
        }
        var remember = false
        switch failure {
        case .unauthorized:
            revoked = true
        case .problem:
            remember = true
        case .refused(_, let words) where code == 50001 && (words == DiscordDialect.chatGone || words == DiscordDialect.threadGone):
            remember = true
        default:
            break
        }
        if remember {
            refusedUntil[refusedKey] = (Date().addingTimeInterval(Self.refusedFor), failure)
            if refusedUntil.count > 200 { refusedUntil = refusedUntil.filter { $0.value.until > Date() } }
        }
        throw failure
    }

    private static func multipart(_ json: Any?, files: [PhoneUpload], boundary: String) -> Data {
        var body = Data()
        func line(_ text: String) { body.append(Data((text + "\r\n").utf8)) }
        if let json, let data = try? JSONSerialization.data(withJSONObject: json) {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"payload_json\"")
            line("Content-Type: application/json")
            line("")
            body.append(data)
            line("")
        }
        for (index, file) in files.enumerated() {
            line("--\(boundary)")
            // A name from a path can hold quotes or line breaks; neither may reach the header.
            let name = file.name.map { "\"\r\n\\".contains($0) ? "_" : $0 }.reduce(into: "") { $0.append($1) }
            line("Content-Disposition: form-data; name=\"files[\(index)]\"; filename=\"\(name)\"")
            line("Content-Type: \(file.mime)")
            line("")
            body.append(file.data)
            line("")
        }
        line("--\(boundary)--")
        return body
    }

    // MARK: Gateway

    private func openGateway() {
        guard socket == nil, !connecting, reconnect == nil, !closed, !revoked else { return }
        // Discord asked for a wait (or the intent was off): not before it's over.
        if let refusal, refusal.until > Date() { return }
        connecting = true
        Task { await connect() }
    }

    private func connect() async {
        defer { connecting = false }
        guard !closed, socket == nil else { return }
        var url = sessionID != nil ? Self.gatewayURL(resumeURL) : nil
        if url == nil {
            sessionID = nil
            sequence = nil
            if let custom = Self.gatewayOverride {
                url = custom
            } else {
                do {
                    let info = try await send(.init(verb: "GET", path: "/gateway/bot", json: nil)) as? [String: Any] ?? [:]
                    if let limit = info["session_start_limit"] as? [String: Any],
                       (limit["remaining"] as? NSNumber)?.intValue == 0 {
                        // Discord's daily starts are used up: none until they come back.
                        let after = ((limit["reset_after"] as? NSNumber)?.doubleValue ?? 60_000) / 1000
                        refusal = (.broken, Date().addingTimeInterval(after))
                        wakeAll()
                        return
                    }
                    url = Self.gatewayURL(info["url"] as? String)
                } catch PhoneFailure.unauthorized {
                    refused(.unauthorized, for: .infinity)
                    return
                } catch {
                    scheduleReconnect()
                    return
                }
            }
        }
        // Closed for want of getUpdates while Discord was asked where to connect: not now.
        guard wanted, socket == nil, var parts = url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) else {
            if url == nil { refusal = (.broken, Date().addingTimeInterval(300)) }
            return
        }
        parts.queryItems = [URLQueryItem(name: "v", value: "10"), URLQueryItem(name: "encoding", value: "json")]
        guard let address = parts.url else { return }
        let task = session.webSocketTask(with: address)
        task.maximumMessageSize = 16 * 1024 * 1024
        generation += 1
        let current = generation
        socket = task
        acked = true
        task.resume()
        // The reader holds the transport weakly: closed by the bridge, it goes.
        Task { [weak self] in
            while true {
                let frame: URLSessionWebSocketTask.Message
                do {
                    frame = try await task.receive()
                } catch {
                    await self?.socketClosed(current, code: task.closeCode.rawValue)
                    return
                }
                guard let self else { return }
                await self.received(frame, current)
            }
        }
    }

    private func refused(_ kind: Refusal, for seconds: TimeInterval) {
        refusal = (kind, seconds.isFinite ? Date().addingTimeInterval(seconds) : .distantFuture)
        if kind == .unauthorized { revoked = true }
        wakeAll()
    }

    private func closeSocket(ending: Bool) {
        heartbeat?.cancel()
        heartbeat = nil
        generation += 1
        if ending {
            // A normal close ends the session: the next connection starts afresh.
            socket?.cancel(with: .normalClosure, reason: nil)
            sessionID = nil
            sequence = nil
        } else {
            // Closed without a word, the session can be resumed.
            socket?.cancel()
        }
        socket = nil
    }

    private func socketClosed(_ current: Int, code: Int) {
        guard current == generation else { return }
        heartbeat?.cancel()
        heartbeat = nil
        socket = nil
        switch code {
        case 4004:
            refused(.unauthorized, for: .infinity)
            return
        case 4013, 4014:
            // Message Content Intent is off: asked again in a while, not at
            // once, as every start counts against Discord's daily limit.
            refused(.intentOff, for: 300)
            return
        case 4010, 4011, 4012:
            refused(.broken, for: 300)
            return
        case 4007, 4009:
            sessionID = nil
            sequence = nil
        default:
            break
        }
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard !closed, reconnect == nil, Date().timeIntervalSince(lastPoll) < Self.idleAfter else { return }
        tries += 1
        let delay = min(60, pow(2, Double(min(tries, 6)))) * Double.random(in: 0.5...1.5)
        reconnectGeneration += 1
        let mine = reconnectGeneration
        reconnect = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.reconnectNow(mine)
        }
    }

    private func reconnectNow(_ mine: Int) {
        guard mine == reconnectGeneration else { return }
        reconnect = nil
        openGateway()
    }

    private func cancelReconnect() {
        reconnect?.cancel()
        reconnect = nil
        reconnectGeneration += 1
    }

    /// Wanted at all: getUpdates was called lately and nothing closed it.
    private var wanted: Bool { !closed && !revoked && Date().timeIntervalSince(lastPoll) < Self.idleAfter }

    /// Back from sleep: the old connection is surely gone; resumed at once.
    fileprivate func woke() {
        guard socket != nil || reconnect != nil, wanted else { return }
        closeSocket(ending: false)
        cancelReconnect()
        tries = 0
        openGateway()
    }

    private func sendFrame(_ payload: [String: Any]) {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        socket.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }

    private func received(_ frame: URLSessionWebSocketTask.Message, _ current: Int) async {
        guard current == generation else { return }
        let data: Data
        switch frame {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: return
        }
        guard let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let op = (payload["op"] as? NSNumber)?.intValue else { return }
        if let number = payload["s"] as? NSNumber { sequence = number.intValue }
        switch op {
        case 10:
            let interval = ((payload["d"] as? [String: Any])?["heartbeat_interval"] as? NSNumber)?.doubleValue ?? 41_250
            beat(every: interval / 1000, current)
            if let sessionID, let sequence {
                sendFrame(["op": 6, "d": ["token": token, "session_id": sessionID, "seq": sequence]])
            } else {
                sendFrame(["op": 2, "d": ["token": token, "intents": Self.intents,
                                          "properties": ["os": "macos", "browser": "Openbar", "device": "Openbar"]]])
            }
        case 11:
            acked = true
        case 1:
            sendFrame(["op": 1, "d": sequence.map { NSNumber(value: $0) } ?? NSNull()])
        case 7:
            closeSocket(ending: false)
            scheduleReconnect()
        case 9:
            let resumable = payload["d"] as? Bool ?? false
            closeSocket(ending: false)
            if !resumable {
                sessionID = nil
                sequence = nil
            }
            scheduleReconnect()
        case 0:
            await dispatch(payload["t"] as? String ?? "", payload["d"] as? [String: Any] ?? [:])
        default:
            break
        }
    }

    private func beat(every interval: TimeInterval, _ current: Int) {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            // The first beat at a random point of the interval, as Discord asks.
            var wait = interval * Double.random(in: 0...1)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(wait))
                guard let self, !Task.isCancelled, await self.beatNow(current) else { return }
                wait = interval
            }
        }
    }

    /// False when the last beat went unanswered: the connection is dead
    /// though it looks open, and is made again.
    private func beatNow(_ current: Int) -> Bool {
        guard current == generation, socket != nil else { return false }
        guard acked else {
            closeSocket(ending: false)
            scheduleReconnect()
            return false
        }
        acked = false
        sendFrame(["op": 1, "d": sequence.map { NSNumber(value: $0) } ?? NSNull()])
        return true
    }

    private func dispatch(_ type: String, _ event: [String: Any]) async {
        switch type {
        case "READY":
            sessionID = event["session_id"] as? String
            resumeURL = event["resume_gateway_url"] as? String
            botID = (event["user"] as? [String: Any])?["id"] as? String ?? botID
            appID = (event["application"] as? [String: Any])?["id"] as? String ?? appID
            tries = 0
            refusal = nil
            let again = identified
            identified = true
            // Off the reader, so taps and heartbeats aren't held while it fetches.
            if again { Task { await self.backfill() } }
        case "RESUMED":
            tries = 0
            refusal = nil
        case "GUILD_CREATE":
            // The role a server gives the bot, which people often mention instead of it.
            for role in event["roles"] as? [[String: Any]] ?? [] {
                if let botID, (role["tags"] as? [String: Any])?["bot_id"] as? String == botID, let id = role["id"] as? String {
                    botRoles.insert(id)
                }
            }
            for thread in event["threads"] as? [[String: Any]] ?? [] { learn(thread) }
            for channel in event["channels"] as? [[String: Any]] ?? [] { learn(channel) }
        case "THREAD_CREATE", "THREAD_UPDATE", "CHANNEL_CREATE":
            learn(event)
        case "THREAD_LIST_SYNC":
            for thread in event["threads"] as? [[String: Any]] ?? [] { learn(thread) }
        case "MESSAGE_CREATE":
            await message(event)
        case "INTERACTION_CREATE":
            // Off the reader: a tap has three seconds, whatever else is under way.
            Task { await self.interaction(event) }
        default:
            break
        }
    }

    /// A channel's place: a thread's parent, or not a thread.
    private func learn(_ channel: [String: Any]) {
        guard let id = channel["id"] as? String else { return }
        let type = (channel["type"] as? NSNumber)?.intValue ?? 0
        if [10, 11, 12].contains(type), let parent = channel["parent_id"] as? String {
            parents[id] = parent
        } else {
            notThreads.insert(id)
        }
    }

    /// A server's channel the bot hasn't seen: asked once whether it's a thread.
    private func locate(_ channel: String, guild: Bool) async {
        guard guild, parents[channel] == nil, !notThreads.contains(channel), channel != linkedChat.map(String.init) else { return }
        do {
            if let found = try await send(.init(verb: "GET", path: "/channels/\(channel)", json: nil)) as? [String: Any] { learn(found) }
        } catch PhoneFailure.network {
            // Not known yet: asked again with the next message there.
        } catch PhoneFailure.tooMany(_) {
            // The same.
        } catch {
            notThreads.insert(channel)
        }
    }

    /// What an event in this channel needs said: the bot, and the chat a thread is in.
    private func seen(_ channel: String, sticky: Int64? = nil) -> DiscordDialect.Seen {
        DiscordDialect.Seen(bot: botID.flatMap { Int64($0) }, parent: parents[channel].flatMap { Int64($0) }, sticky: sticky)
    }

    /// The linked chat or one of its threads; anywhere until a chat is linked.
    private func ours(_ channel: String) -> Bool {
        guard let linkedChat else { return true }
        return (parents[channel] ?? channel) == String(linkedChat)
    }

    private func message(_ event: [String: Any]) async {
        guard let id = event["id"] as? String, let channel = event["channel_id"] as? String,
              let number = Int64(id), let channelNumber = Int64(channel), seenIDs.insert(id).inserted else { return }
        seenOrder.append(id)
        if seenOrder.count > 2000 { seenIDs.remove(seenOrder.removeFirst()) }
        let guild = event["guild_id"] != nil
        await locate(channel, guild: guild)
        let author = event["author"] as? [String: Any]
        let mine = ours(channel)
        // Where messages are, for edits and reactions: the linked chat's, a
        // DM's, and any while linking, not the whole server's.
        if mine || !guild { remember(number, in: channelNumber) }
        if let botID, author?["id"] as? String == botID {
            // The bot wrote in this chat, but not from here: another computer uses the same bot and chat.
            let type = (event["type"] as? NSNumber)?.intValue ?? 0
            let nonce = (event["nonce"] as? String) ?? (event["nonce"] as? NSNumber)?.stringValue ?? ""
            if linkedChat != nil, mine, type == 0 || type == 19, event["webhook_id"] == nil,
               event["interaction_metadata"] == nil, event["interaction"] == nil, !nonces.contains(nonce) {
                pendingProblem = PhoneProblem.sharedChannel
                wakeAll()
            }
            return
        }
        guard author?["bot"] as? Bool != true, event["webhook_id"] == nil, mine else { return }
        if guild, linkedChat != nil, Self.emptied(event), DiscordDialect.snow(author?["id"]) == linkedUser,
           Date().timeIntervalSince(intentCheckedAt ?? .distantPast) >= Self.intentCheck {
            // The person's words didn't come: maybe Message Content Intent went
            // off. A fresh session tells (Discord refuses it with 4014 then).
            intentCheckedAt = Date()
            restartSession()
        }
        // A server's message while linking that isn't to the bot: its right
        // code still links, a wrong one is someone else's word, not a try.
        let addressed = linkedChat != nil || !guild || mentionsBot(event)
        var event = event
        if let content = event["content"] as? String, !botRoles.isEmpty {
            // Mentioning the bot's role is mentioning the bot: left out of the words.
            event["content"] = botRoles.reduce(content) { $0.replacingOccurrences(of: "<@&\($1)>", with: "") }
        }
        // A prompt that asked for an answer stands for the next message there.
        let prompt = prompts.removeValue(forKey: channel).flatMap { Date().timeIntervalSince($0.at) < Self.promptFor ? $0.message : nil }
        let messages = DiscordDialect.messages(event, seen: seen(channel, sticky: prompt))
        wrote(number, in: channel)
        for var message in messages {
            if !addressed { message["addressed"] = NSNumber(value: false) }
            push(["message": message])
        }
    }

    /// Whether a message is to the bot: it mentions the bot, or the role a
    /// server gives it.
    private func mentionsBot(_ event: [String: Any]) -> Bool {
        guard let botID else { return false }
        let content = event["content"] as? String ?? ""
        let users = (event["mentions"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        let roles = event["mention_roles"] as? [String] ?? []
        return users.contains(botID) || content.contains("<@\(botID)>") || content.contains("<@!\(botID)>")
            || roles.contains(where: botRoles.contains) || botRoles.contains { content.contains("<@&\($0)>") }
    }

    /// A new Gateway session at once, not a resumed one.
    private func restartSession() {
        guard socket != nil || reconnect != nil else { return }
        closeSocket(ending: true)
        cancelReconnect()
        openGateway()
    }

    private func interaction(_ event: [String: Any]) async {
        guard let id = event["id"] as? String, let token = event["token"] as? String,
              let channel = event["channel_id"] as? String ?? (event["channel"] as? [String: Any])?["id"] as? String else { return }
        await locate(channel, guild: event["guild_id"] != nil)
        // Only taps in this computer's chat: another computer with the same
        // bot answers its own. Before the bridge has told the chat (a start
        // offline), every tap is answered and the bridge sorts them.
        guard ours(channel) else { return }
        let app = event["application_id"] as? String ?? appID ?? ""
        let kind = (event["type"] as? NSNumber)?.intValue ?? 0
        guard kind == 2 || kind == 3 else { return }
        // The message tapped is where its edits go.
        if let tapped = DiscordDialect.snow((event["message"] as? [String: Any])?["id"]), let place = Int64(channel) {
            remember(tapped, in: place)
        }
        let member = (event["member"] as? [String: Any])?["user"] as? [String: Any] ?? event["user"] as? [String: Any]
        let stranger = linkedUser != nil && DiscordDialect.snow(member?["id"]) != linkedUser
        // Discord wants an answer within three seconds, before the bridge has
        // looked: "thinking…" for a command (only a stranger sees theirs, and
        // it goes at once), nothing to show for a tap.
        var answer: [String: Any] = ["type": kind == 2 ? 5 : 6]
        if kind == 2, stranger { answer["data"] = ["flags": DiscordDialect.ephemeral] }
        let callback = DiscordDialect.Request(verb: "POST", path: "/interactions/\(id)/\(token)/callback", json: answer)
        do {
            _ = try await send(callback, scope: .other)
        } catch PhoneFailure.network {
            // Once more after a moment: Discord waits three seconds. Refused then,
            // it had the first one already (an interaction is answered once).
            try? await Task.sleep(for: .milliseconds(300))
            do { _ = try await send(callback, scope: .other) } catch PhoneFailure.refused(_, _) {} catch { return }
        } catch PhoneFailure.tooMany(_) {
            try? await Task.sleep(for: .milliseconds(300))
            guard (try? await send(callback, scope: .other)) != nil else { return }
        } catch PhoneFailure.refused(_, _) where kind == 3 {
            // Answered already (another computer with the same bot, before it
            // knew its chat): the tap still stands, and the bridge answers it
            // by editing its message.
        } catch {
            return
        }
        if kind == 2, stranger {
            await dropThinking(app, token)
            return
        }
        interactions[id] = (token, app, Date())
        if interactions.count > 200 {
            interactions = interactions.filter { Date().timeIntervalSince($0.value.at) < 900 }
        }
        guard let update = DiscordDialect.interaction(event, seen: seen(channel)) else { return }
        if kind == 2 {
            commandsWaiting[channel, default: []].append((token, app))
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.commandWait))
                await self?.commandTimedOut(channel, token)
            }
        }
        push(update)
    }

    /// Whether a person's message came without anything in it: Discord
    /// hides the words from a bot without Message Content Intent.
    private static func emptied(_ event: [String: Any]) -> Bool {
        let author = event["author"] as? [String: Any]
        guard (event["type"] as? NSNumber)?.intValue ?? 0 == 0, author?["bot"] as? Bool != true, event["webhook_id"] == nil else {
            return false
        }
        for key in ["attachments", "embeds", "sticker_items", "components"] where !((event[key] as? [Any]) ?? []).isEmpty {
            return false
        }
        return (event["content"] as? String ?? "").isEmpty && event["poll"] == nil && event["message_snapshots"] == nil
    }

    /// After a fresh start, what was written meanwhile in the chat and the
    /// threads written in lately comes through as if it had just arrived.
    private func backfill() async {
        guard linkedChat != nil else { return }
        let since = Date().addingTimeInterval(-Self.backfillFor)
        let channels = activeAt.filter { $0.value > since }.sorted { $0.value > $1.value }.prefix(10).map(\.key)
        for channel in channels {
            guard let after = lastMessage[channel],
                  let found = (try? await send(.init(verb: "GET", path: "/channels/\(channel)/messages?after=\(after)&limit=50",
                                                     json: nil))) as? [[String: Any]] else { continue }
            let ordered = found.sorted { (UInt64($0["id"] as? String ?? "") ?? 0) < (UInt64($1["id"] as? String ?? "") ?? 0) }
            for var event in ordered {
                // The bot's own messages come back without the nonce they went
                // with: they'd read as another computer's.
                guard let id = DiscordDialect.snow(event["id"]), (event["author"] as? [String: Any])?["bot"] as? Bool != true,
                      Double(DiscordDialect.madeAt(id)) >= since.timeIntervalSince1970 else { continue }
                if let linkedGuild { event["guild_id"] = linkedGuild }
                if event["channel_id"] == nil { event["channel_id"] = channel }
                await message(event)
            }
        }
    }
}

/// Redirects are never followed: the token goes to Discord only.
private final class DiscordSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

/// Lets the wake observer reach the transport without keeping it alive.
private final class DiscordWake: @unchecked Sendable {
    weak var api: DiscordAPI?
    var observer: NSObjectProtocol?
}

extension PhoneChannel {
    /// The transport for a bot's token on this channel.
    func transport(token: String) -> PhoneTransport {
        switch kind {
        case .telegram: return TelegramAPI(token: token)
        case .discord: return DiscordAPI(token: token)
        }
    }
}
