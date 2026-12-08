// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

/// The protocol anything on the computer uses to reach the island (#410):
/// `openbar notify`, `openbar ask`, `openbar mcp` and any script written
/// from docs/island-protocol.md. One JSON object over the hooks' own socket,
/// answered with one JSON object:
///
///     {"openbar":"external","v":1,"hook":"ask","pid":4242,
///      "event":{"source":"deploy.sh","text":"Ship it?","options":["yes","no"],"timeout":300}}
///
/// Compiled into the app and into the `openbar` command, and kept the same
/// as `windows/src-tauri/src/external/protocol.rs`.
public enum IslandProtocol {
    public static let sender = "external"
    public static let version = 1

    public static let maximumSource = 40
    public static let maximumTitle = 80
    public static let maximumText = 1000
    public static let maximumOptions = 6
    public static let maximumOption = 40
    public static let defaultTimeout = 300
    public static let maximumTimeout = 86_400
    /// Requests one source may send in any minute.
    public static let ratePerMinute = 10
    /// Requests every source together may send in any minute: a loop that
    /// names each notice differently is held back too.
    public static let totalPerMinute = 30
    public static let maximumQuestions = 8
    public static let maximumNotices = 20
    /// How long a notice stays when nobody clicks it.
    public static let noticeLifetime: TimeInterval = 600
    public static let yesNo = ["yes", "no"]

    public enum Hook: String, Equatable, Sendable { case notify, ask }
    public enum Level: String, Equatable, CaseIterable, Sendable { case info, success, error }

    /// Why an ask got no answer, or a request was turned away.
    public enum Reason: String, Equatable, Sendable {
        case timeout, dismissed, hidden, busy, invalid, unsupported
        case rateLimited = "rate-limited"
    }

    /// One request, checked and cut to the limits.
    public struct Request: Equatable, Sendable {
        public var hook: Hook
        public var pid: Int32
        public var source: String
        public var title: String?
        public var text: String
        /// An absolute folder, standardized; nil when none or not absolute.
        public var project: String?
        public var level: Level
        public var options: [String]
        public var timeout: Int

        /// Whether it is the plain yes/no question.
        public var isYesNo: Bool { options == IslandProtocol.yesNo }

        public init(hook: Hook, pid: Int32 = 0, source: String, title: String? = nil, text: String,
                    project: String? = nil, level: Level = .info, options: [String] = IslandProtocol.yesNo,
                    timeout: Int = IslandProtocol.defaultTimeout) {
            self.hook = hook
            self.pid = pid
            self.source = source
            self.title = title
            self.text = text
            self.project = project
            self.level = level
            self.options = options
            self.timeout = timeout
        }
    }

    public enum Decoded: Equatable, Sendable {
        case request(Request)
        case refused(Reason, detail: String?)
    }

    // MARK: Reading

    /// Whether the input is meant for this protocol, told without parsing
    /// anything that plainly isn't.
    public static func isExternal(_ data: Data) -> Bool {
        guard data.range(of: Data("\"external\"".utf8)) != nil,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return json["openbar"] as? String == sender
    }

    public static func decode(_ data: Data) -> Decoded {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              json["openbar"] as? String == sender else { return .refused(.unsupported, detail: "openbar") }
        return decode(json)
    }

    public static func decode(_ json: [String: Any]) -> Decoded {
        guard let v = json["v"] as? NSNumber, !isBool(v), v.doubleValue == Double(version) else {
            return .refused(.unsupported, detail: "v")
        }
        guard let hook = (json["hook"] as? String).flatMap(Hook.init(rawValue:)) else {
            return .refused(.unsupported, detail: "hook")
        }
        guard let event = json["event"] as? [String: Any] else { return .refused(.invalid, detail: "event") }
        let pid = (json["pid"] as? NSNumber).map { Int32(clamping: $0.int64Value) } ?? 0

        guard let rawSource = event["source"] as? String else { return .refused(.invalid, detail: "source") }
        let source = cut(clean(rawSource, keepsLines: false), to: maximumSource)
        guard !source.isEmpty else { return .refused(.invalid, detail: "source") }
        guard let rawText = event["text"] as? String else { return .refused(.invalid, detail: "text") }
        let text = cut(clean(rawText, keepsLines: true), to: maximumText)
        guard !text.isEmpty else { return .refused(.invalid, detail: "text") }

        var title: String?
        if let value = event["title"], !(value is NSNull) {
            guard let raw = value as? String else { return .refused(.invalid, detail: "title") }
            let cleaned = cut(clean(raw, keepsLines: false), to: maximumTitle)
            title = cleaned.isEmpty ? nil : cleaned
        }
        var project: String?
        if let value = event["project"], !(value is NSNull) {
            guard let raw = value as? String else { return .refused(.invalid, detail: "project") }
            project = folder(raw)
        }
        var request = Request(hook: hook, pid: pid, source: source, title: title, text: text, project: project)
        switch hook {
        case .notify:
            if let value = event["level"], !(value is NSNull) {
                guard let level = (value as? String).flatMap(Level.init(rawValue:)) else {
                    return .refused(.invalid, detail: "level")
                }
                request.level = level
            }
        case .ask:
            if let value = event["options"], !(value is NSNull) {
                guard let list = value as? [Any], let options = options(list) else {
                    return .refused(.invalid, detail: "options")
                }
                request.options = options
            }
            if let value = event["timeout"], !(value is NSNull) {
                // Whole seconds, as Windows and Linux read them: 300 or 300.0, not 2.5.
                guard let number = value as? NSNumber, !isBool(number), number.doubleValue.isFinite,
                      number.doubleValue.rounded() == number.doubleValue,
                      number.doubleValue >= 1, number.doubleValue <= Double(maximumTimeout) else {
                    return .refused(.invalid, detail: "timeout")
                }
                request.timeout = Int(number.doubleValue)
            }
        }
        return .request(request)
    }

    /// 1 to 6 choices, each cleaned and cut, none twice (case aside).
    public static func options(_ list: [Any]) -> [String]? {
        guard (1...maximumOptions).contains(list.count) else { return nil }
        var seen = Set<String>()
        var result: [String] = []
        for item in list {
            guard let raw = item as? String else { return nil }
            let option = cut(clean(raw, keepsLines: false), to: maximumOption)
            guard !option.isEmpty, seen.insert(option.lowercased()).inserted else { return nil }
            result.append(option)
        }
        return result
    }

    /// An absolute folder, without `.` and `..`; nil for anything else.
    public static func folder(_ raw: String) -> String? {
        let trimmed = clean(raw, keepsLines: false)
        guard trimmed.hasPrefix("/") else { return nil }
        let standard = (trimmed as NSString).standardizingPath
        guard standard.count > 1 else { return standard == "/" ? "/" : nil }
        return standard.hasSuffix("/") ? String(standard.dropLast()) : standard
    }

    public static func isBool(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    // MARK: Plain text

    /// Text as the island shows it: no control characters, nothing that
    /// turns the direction of text around, trimmed. Line breaks stay only in
    /// a notice's or question's text; elsewhere they, and tabs, are spaces.
    public static func clean(_ raw: String, keepsLines: Bool) -> String {
        var scalars = String.UnicodeScalarView()
        let unified = raw.replacingOccurrences(of: "\r\n", with: "\n")
        for scalar in unified.unicodeScalars {
            switch scalar.value {
            case 0x0A: scalars.append(keepsLines ? scalar : " ")
            case 0x09, 0x0D: scalars.append(" ")
            case 0x00...0x1F, 0x7F...0x9F: continue
            // Embeddings, overrides and isolates (LRE…RLO, LRI…PDI).
            case 0x202A...0x202E, 0x2066...0x2069: continue
            // Line and paragraph separators read as line breaks.
            case 0x2028, 0x2029: scalars.append(keepsLines ? "\n" : " ")
            default: scalars.append(scalar)
            }
        }
        return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// At most `limit` characters (Unicode scalars, as Rust counts them), the
    /// last of a longer text being "…".
    public static func cut(_ text: String, to limit: Int) -> String {
        let scalars = text.unicodeScalars
        guard scalars.count > limit, limit > 0 else { return text }
        var kept = String.UnicodeScalarView(scalars.prefix(limit - 1))
        while let last = kept.last, CharacterSet.whitespacesAndNewlines.contains(last) { kept.removeLast() }
        return String(kept) + "…"
    }

    // MARK: Writing

    public static func encode(_ request: Request) -> Data {
        var event: [String: Any] = ["source": request.source, "text": request.text]
        if let title = request.title { event["title"] = title }
        if let project = request.project { event["project"] = project }
        switch request.hook {
        case .notify: event["level"] = request.level.rawValue
        case .ask:
            event["options"] = request.options
            event["timeout"] = request.timeout
        }
        let message: [String: Any] = ["openbar": sender, "v": version, "hook": request.hook.rawValue,
                                      "pid": Int(request.pid), "event": event]
        return (try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    /// The answer to a notice.
    public static func notifyReply(_ reason: Reason? = nil, detail: String? = nil) -> Data {
        var body: [String: Any] = ["ok": reason == nil]
        if let reason { body["reason"] = reason.rawValue }
        if let detail { body["detail"] = detail }
        return json(body)
    }

    /// The answer to a question: the choice, or why there is none.
    public static func answerReply(_ answer: String?, reason: Reason? = nil, detail: String? = nil) -> Data {
        var body: [String: Any] = ["answer": answer.map { $0 as Any } ?? NSNull()]
        if answer == nil, let reason { body["reason"] = reason.rawValue }
        if let detail { body["detail"] = detail }
        return json(body)
    }

    /// The answer to whichever hook the request was, for a refusal.
    public static func refusal(_ hook: Hook?, _ reason: Reason, detail: String? = nil) -> Data {
        hook == .notify ? notifyReply(reason, detail: detail) : answerReply(nil, reason: reason, detail: detail)
    }

    /// The hook a request names, read loosely to answer even one refused.
    public static func hook(of data: Data) -> Hook? {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return (json?["hook"] as? String).flatMap(Hook.init(rawValue:))
    }

    static func json(_ body: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    // MARK: Rate

    /// Ten requests per source in any minute, the source compared without
    /// case, and thirty from all of them together. A clock set back forgets
    /// what now lies ahead of it.
    public struct RateLimiter: Sendable {
        private var sent: [String: [Date]] = [:]
        public var limit: Int
        public var total: Int
        public var window: TimeInterval

        public init(limit: Int = IslandProtocol.ratePerMinute, total: Int = IslandProtocol.totalPerMinute,
                    window: TimeInterval = 60) {
            self.limit = limit
            self.total = total
            self.window = window
        }

        public mutating func allows(_ source: String, at now: Date) -> Bool {
            sent = sent.mapValues { $0.filter { now.timeIntervalSince($0) < window && $0 <= now } }.filter { !$0.value.isEmpty }
            let key = source.lowercased()
            let times = sent[key] ?? []
            guard times.count < limit, sent.values.reduce(0, { $0 + $1.count }) < total else { return false }
            sent[key] = times + [now]
            return true
        }
    }
}
