// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

// Notifications away from the computer through channels other than
// Telegram (#214): ntfy, which can also answer Allow and Deny, and Bark,
// Slack, Discord and a webhook, which only tell. What needs no network
// lives here: the settings, the secrets' shape and what each channel is
// sent. Windows follows the same cases in `windows/src-tauri/src/phone/`,
// both checked against `phone_cases.json`.

enum AwayChannelKind: String, CaseIterable, Codable, Hashable {
    case ntfy
    case bark
    case slack
    case discord
    case webhook

    var title: String {
        switch self {
        case .ntfy: return "ntfy"
        case .bark: return "Bark"
        case .slack: return "Slack"
        case .discord: return "Discord"
        case .webhook: return "Webhook"
        }
    }

    /// Where it goes when the person names no server of their own.
    var defaultServer: String? {
        switch self {
        case .ntfy: return "https://ntfy.sh"
        case .bark: return "https://api.day.app"
        default: return nil
        }
    }

    /// Its message can be changed afterwards to say how the request ended.
    var edits: Bool { self == .discord }
    /// Its notification can carry Allow and Deny.
    var answers: Bool { self == .ntfy }
    /// It can arrive without a sound; the others are skipped in quiet hours.
    var silent: Bool { self != .slack }

    /// The keychain item that holds its secret.
    var secretName: String { "away-" + rawValue }
}

/// One channel as Settings keeps it; its keys and addresses are in the keychain.
struct AwayChannelSettings: Codable, Equatable, Identifiable {
    var kind: AwayChannelKind
    var enabled = true
    var events: [String] = AwayEvent.allCases.filter(AwayEvent.requests.contains).map(\.rawValue)
    /// Messages carry only the agent, the project and the kind of request.
    var hideCode = false

    var id: String { kind.rawValue }
    var eventSet: Set<AwayEvent> { Set(events.compactMap(AwayEvent.init(rawValue:))) }

    init(kind: AwayChannelKind) { self.kind = kind }

    /// The channels in Settings, one of each kind at most, in the order added.
    static func load(_ defaults: UserDefaults = .standard) -> [AwayChannelSettings] {
        guard let text = defaults.string(forKey: DefaultsKey.notchSessionsAwayChannels),
              let list = try? JSONDecoder().decode([AwayChannelSettings].self, from: Data(text.utf8)) else { return [] }
        var seen: Set<AwayChannelKind> = []
        return list.filter { seen.insert($0.kind).inserted }
    }

    static func save(_ channels: [AwayChannelSettings], _ defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(channels) else { return }
        defaults.set(String(decoding: data, as: UTF8.self), forKey: DefaultsKey.notchSessionsAwayChannels)
    }
}

/// What a channel needs to reach the person, kept in the keychain as JSON.
struct AwayChannelSecret: Codable, Equatable {
    /// ntfy: the topic; its answers come back on `<topic>-answers`.
    var topic: String?
    /// ntfy: an access token for a server that wants one.
    var token: String?
    /// ntfy and Bark: the person's own server; the public one when nil.
    var server: String?
    /// Bark: the device key.
    var key: String?
    /// Slack, Discord, webhook: the address to post to.
    var url: String?

    static func decode(_ text: String?) -> AwayChannelSecret? {
        guard let text else { return nil }
        return try? JSONDecoder().decode(AwayChannelSecret.self, from: Data(text.utf8))
    }

    var text: String { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}" }

    /// The server, without a trailing slash, or the kind's own.
    func base(_ kind: AwayChannelKind) -> URL? {
        var text = (server ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { text = kind.defaultServer ?? "" }
        while text.hasSuffix("/") { text.removeLast() }
        return AwayChannelSecret.webURL(text)
    }

    /// Everything the kind needs is there and reads.
    func complete(_ kind: AwayChannelKind) -> Bool {
        switch kind {
        case .ntfy: return base(kind) != nil && AwayNtfy.validTopic(topic ?? "")
        case .bark: return base(kind) != nil && !(key ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        case .slack, .discord, .webhook: return AwayChannelSecret.webURL(url ?? "") != nil
        }
    }

    /// An http or https address with a host; nothing else is posted to.
    static func webURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = url.host, !host.isEmpty else { return nil }
        return url
    }
}

/// ntfy's topics and the answers that come back on them.
enum AwayNtfy {
    /// A topic is only as private as its name, so the suggested one is long and random.
    static func makeTopic() -> String {
        let letters = Array("abcdefghijkmnopqrstuvwxyz23456789")
        var generator = SystemRandomNumberGenerator()
        return "openbar-" + String((0..<24).map { _ in letters.randomElement(using: &generator)! })
    }

    /// Letters, digits, `-` and `_`, as ntfy takes them, long enough not to be guessed.
    static func validTopic(_ topic: String) -> Bool {
        topic.range(of: #"^[A-Za-z0-9_-]{12,64}$"#, options: .regularExpression) != nil
    }

    static func answerTopic(_ topic: String) -> String { topic + "-answers" }

    /// The link the ntfy app subscribes from: `ntfy://<host>/<topic>`, with
    /// `secure=false` for a server of one's own without https.
    static func subscribeLink(_ secret: AwayChannelSecret) -> String? {
        guard let base = secret.base(.ntfy), let host = base.host, let topic = secret.topic, validTopic(topic) else { return nil }
        let port = base.port.map { ":\($0)" } ?? ""
        let path = base.path.isEmpty || base.path == "/" ? "" : base.path
        return "ntfy://\(host)\(port)\(path)/\(topic)" + (base.scheme == "http" ? "?secure=false" : "")
    }

    /// An answer as the notification's buttons publish it: `<id>:allow` or `<id>:deny`.
    static func answer(_ message: String) -> (id: String, allow: Bool)? {
        let parts = message.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 32, parts[0].allSatisfy(\.isHexDigit) else { return nil }
        switch parts[1] {
        case "allow": return (String(parts[0]).lowercased(), true)
        case "deny": return (String(parts[0]).lowercased(), false)
        default: return nil
        }
    }

    /// A one-time id for a request's buttons: 128 random bits.
    static func makeID() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &generator)) }.joined()
    }
}

/// What every channel but Telegram is told about one thing, in plain words.
struct AwayNotice: Equatable {
    enum Kind: String {
        /// A session waits on the person.
        case request
        /// A request ended; only Discord and the webhook hear of it.
        case settled
        /// A turn ended: finished, an error or a plan's limit.
        case ended
        /// Send test from Settings.
        case test
    }

    var kind: Kind
    var event: AwayEvent?
    /// The request's one-time id, or the end's; ntfy's buttons carry it.
    var id: String
    var agent: String
    var agentID: String
    var project: String
    var session: String
    /// "Wants to run a command.", "Finished.", …
    var summary: String
    /// The command, the change, the question or the last reply, cut short;
    /// nil with Don't send code on.
    var detail: String?
    /// How a request ended, for `settled`.
    var outcome: String?
    /// In quiet hours: no sound where the channel can arrive without one.
    var silent = false
    /// ntfy may offer Allow and Deny.
    var answerable = false
    var at: Date

    var title: String { session.isEmpty || session == project ? "\(agent) · \(project)" : "\(agent) · \(project) · \(session)" }
}

/// What the notices say, built from a session and its request.
enum AwayNotices {
    /// The longest detail a notice carries; the rest is on the computer.
    static let detailLimit = 500
    static let more = "The full request is on the computer."

    static func plain(_ ask: ClaudePermission) -> String {
        if ask.asksQuestions {
            return ask.questions.map { question in
                ([question.question] + question.options.map { "• " + $0.label }).joined(separator: "\n")
            }.joined(separator: "\n\n")
        }
        if PhoneMessages.isPlan(ask) { return ask.detail.trimmingCharacters(in: .whitespacesAndNewlines) }
        if !ask.diffs.isEmpty {
            return ask.diffs.map { "\($0.change == .delete ? "deleted" : $0.change == .add ? "new" : "edit") \($0.path)" }
                .joined(separator: "\n")
        }
        return ask.detail.trimmingCharacters(in: .newlines)
    }

    /// The text cut to the limit, saying so where it was cut.
    static func cut(_ text: String, more note: String = more) -> String {
        let (shown, left) = PhoneHTML.clip(text, utf16: detailLimit)
        return left > 0 ? shown.trimmingCharacters(in: .whitespaces) + "…\n" + note : shown
    }

    static func request(_ ask: ClaudePermission, of session: ClaudeSession, name: String, id: String, hideCode: Bool,
                        silent: Bool, at: Date) -> AwayNotice {
        let detail = plain(ask)
        return AwayNotice(kind: .request, event: AwayEvent.of(ask), id: id, agent: session.provider.displayName,
                          agentID: session.provider.rawValue, project: session.project, session: name,
                          summary: PhoneMessages.kind(ask), detail: hideCode || detail.isEmpty ? nil : cut(detail),
                          silent: silent, answerable: !ask.asksQuestions, at: at)
    }

    static func ended(_ kind: SessionSoundKind, of session: ClaudeSession, name: String, id: String, hideCode: Bool,
                      silent: Bool, at: Date) -> AwayNotice {
        let summary: String
        switch kind {
        case .error: summary = "Stopped on an error."
        case .limit: summary = "Stopped at its usage limit."
        default: summary = "Finished."
        }
        let last = session.lastText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let detail = !hideCode && kind == .finished && !last.isEmpty ? cut(last, more: "The rest is on the computer.") : nil
        return AwayNotice(kind: .ended, event: AwayEvent.of(kind), id: id, agent: session.provider.displayName,
                          agentID: session.provider.rawValue, project: session.project, session: name, summary: summary,
                          detail: detail, silent: silent, at: at)
    }

    static func test(at: Date) -> AwayNotice {
        AwayNotice(kind: .test, event: nil, id: String(repeating: "0", count: 32), agent: "Openbar", agentID: "openbar",
                   project: "Test", session: "", summary: "Test from Openbar. Requests from your sessions come here while you’re away from the computer.",
                   detail: nil, answerable: true, at: at)
    }

    /// How a request ended, in the words Telegram's messages end with.
    static func outcome(_ outcome: PhoneOutcome) -> String {
        switch outcome {
        case .allowed: return "Allowed from your phone"
        case .always: return "Always allowed from your phone"
        case .denied: return "Denied from your phone"
        case .planApproved: return "Plan approved from your phone"
        case .keptPlanning: return "Kept planning, from your phone"
        case .answered: return "Answered from your phone"
        case .skipped: return "Skipped from your phone"
        case .answeredElsewhere: return "Answered on the computer"
        case .gone: return "No longer waiting"
        case .changed: return "The request changed"
        case .failed: return "That didn’t reach the session"
        }
    }
}

/// The body each channel is sent.
enum AwayPayloads {
    static func text(_ notice: AwayNotice) -> String {
        var lines = [notice.summary]
        if let detail = notice.detail { lines.append(detail) }
        if let outcome = notice.outcome { lines.append(outcome) }
        return lines.joined(separator: "\n\n")
    }

    /// ntfy's JSON publish, to the server's root.
    static func ntfy(_ notice: AwayNotice, topic: String, server: URL, token: String?) -> [String: Any] {
        var body: [String: Any] = [
            "topic": topic,
            "title": notice.title,
            "message": text(notice),
            "priority": notice.silent ? 1 : (notice.kind == .request ? 4 : 3),
        ]
        if notice.answerable, notice.kind == .request || notice.kind == .test {
            let answers = server.appendingPathComponent(AwayNtfy.answerTopic(topic)).absoluteString
            var headers: [String: String] = [:]
            if let token, !token.isEmpty { headers["Authorization"] = "Bearer " + token }
            body["actions"] = [("Allow", "allow"), ("Deny", "deny")].map { label, word -> [String: Any] in
                var action: [String: Any] = ["action": "http", "label": label, "url": answers, "method": "POST",
                                             "body": "\(notice.id):\(word)", "clear": true]
                if !headers.isEmpty { action["headers"] = headers }
                return action
            }
        }
        return body
    }

    static func bark(_ notice: AwayNotice, key: String) -> [String: Any] {
        ["device_key": key, "title": notice.title, "body": text(notice), "group": notice.project,
         "level": notice.silent ? "passive" : (notice.kind == .request ? "timeSensitive" : "active")]
    }

    /// Slack's `mrkdwn`: only &, < and > mean anything.
    static func slackEscape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    static func slack(_ notice: AwayNotice) -> [String: Any] {
        var lines = ["*\(slackEscape(notice.title))*", slackEscape(notice.summary)]
        if let detail = notice.detail { lines.append("```\(slackEscape(detail).replacingOccurrences(of: "```", with: "`\u{200B}``"))```") }
        if let outcome = notice.outcome { lines.append("_\(slackEscape(outcome))_") }
        return ["text": lines.joined(separator: "\n")]
    }

    /// Discord's markdown, at most 2,000 characters, never pinging anyone.
    static func discord(_ notice: AwayNotice) -> [String: Any] {
        var lines = ["**\(discordEscape(notice.title))**", discordEscape(notice.summary)]
        if let detail = notice.detail {
            lines.append("```\n\(detail.replacingOccurrences(of: "```", with: "`\u{200B}``"))\n```")
        }
        if let outcome = notice.outcome { lines.append("*\(discordEscape(outcome))*") }
        var body: [String: Any] = ["content": PhoneHTML.clip(lines.joined(separator: "\n"), utf16: 1990).text,
                                   "allowed_mentions": ["parse": [String]()]]
        // Discord's @silent: delivered without a push.
        if notice.silent { body["flags"] = 4096 }
        return body
    }

    static func discordEscape(_ text: String) -> String {
        var out = ""
        for character in text {
            if "\\*_~`|>[]".contains(character) { out.append("\\") }
            out.append(character)
        }
        return out
    }

    /// The webhook's documented JSON (docs/away-webhook.md).
    static func webhook(_ notice: AwayNotice) -> [String: Any] {
        let formatter = ISO8601DateFormatter()
        var body: [String: Any] = [
            "version": 1,
            "type": notice.kind.rawValue,
            "id": notice.id,
            "agent": notice.agent,
            "agentId": notice.agentID,
            "project": notice.project,
            "session": notice.session,
            "summary": notice.summary,
            "quiet": notice.silent,
            "at": formatter.string(from: notice.at),
        ]
        if let event = notice.event { body["event"] = event.rawValue }
        if let detail = notice.detail { body["detail"] = detail }
        if let outcome = notice.outcome { body["outcome"] = outcome }
        return body
    }
}
