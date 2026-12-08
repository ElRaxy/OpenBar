// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation
#if canImport(IslandProtocol)
import IslandProtocol
#endif

/// A notice or a question from outside the island's agents (#410): from
/// `openbar notify`, `openbar ask`, `openbar mcp` or a script speaking
/// docs/island-protocol.md. It is a row of its own in the Sessions list.
struct IslandNotice: Identifiable, Equatable {
    enum Kind: Equatable {
        case notice(IslandProtocol.Level)
        case question(options: [String], deadline: Date)
    }

    let id: String
    let kind: Kind
    let source: String
    var title: String?
    /// Nil when Show previews was off as it came: never kept, never shown.
    var text: String?
    /// The absolute folder it was filed under, if any.
    let project: String?
    let date: Date
    /// Its folder is muted: listed, without sound or the island opening.
    var muted = false

    var isQuestion: Bool { if case .question = kind { true } else { false } }

    var options: [String] {
        if case .question(let options, _) = kind { return options }
        return []
    }

    var deadline: Date? {
        if case .question(_, let deadline) = kind { return deadline }
        return nil
    }

    /// Yes and No, in any case, get the Yes and No buttons, as on Windows and Linux.
    var isYesNo: Bool { options.map { $0.lowercased() } == IslandProtocol.yesNo }

    /// The project's name, as the sessions in that folder show it.
    var projectName: String? { project.map(AgentLogParser.projectName) }

    /// The group it joins when the list is grouped by project (#233).
    var groupKey: String? { projectName.map { "project::\($0)" } }

    /// What the row leads with: the title, the source, or "Notice from CI"
    /// when the text is kept back.
    func heading(_ text: NotchClaudeSessionStrings) -> String {
        guard self.text != nil else { return isQuestion ? text.questionFrom(source) : text.noticeFrom(source) }
        return title ?? source
    }

    /// The source beside a title that isn't the source itself.
    var byline: String? {
        guard text != nil, let title, title.caseInsensitiveCompare(source) != .orderedSame else { return nil }
        return source
    }

    /// Whether this is the same notice again (a loop sending one line twice).
    func repeats(_ other: IslandNotice) -> Bool {
        !isQuestion && !other.isQuestion && kind == other.kind && source.lowercased() == other.source.lowercased()
            && title == other.title && text == other.text && project == other.project
    }
}

/// The notices and questions shown now, and the rules for adding and
/// letting them go. Pure, so the tests drive it with their own clock.
struct IslandNoticeBoard: Equatable {
    private(set) var items: [IslandNotice] = []

    var questions: [IslandNotice] { items.filter(\.isQuestion) }
    var notices: [IslandNotice] { items.filter { !$0.isQuestion } }

    enum Added: Equatable {
        case added
        /// The same notice was still shown; this one took its place.
        case replaced(String)
        /// Too many questions wait already.
        case busy
    }

    /// Adds a notice or a question; the oldest notices beyond the limit go.
    mutating func add(_ notice: IslandNotice) -> Added {
        if notice.isQuestion {
            guard questions.count < IslandProtocol.maximumQuestions else { return .busy }
            items.append(notice)
            return .added
        }
        var result = Added.added
        if let at = items.firstIndex(where: { $0.repeats(notice) }) {
            result = .replaced(items[at].id)
            items.remove(at: at)
        }
        items.append(notice)
        let extra = notices.count - IslandProtocol.maximumNotices
        if extra > 0 {
            let old = Set(notices.sorted { $0.date < $1.date }.prefix(extra).map(\.id))
            items.removeAll { old.contains($0.id) }
        }
        return result
    }

    @discardableResult
    mutating func remove(_ id: String) -> IslandNotice? {
        guard let at = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: at)
    }

    /// Notices past their time, and questions past their deadline, taken off.
    mutating func expire(now: Date) -> (notices: [IslandNotice], questions: [IslandNotice]) {
        let notices = items.filter { !$0.isQuestion && now.timeIntervalSince($0.date) >= IslandProtocol.noticeLifetime }
        let questions = items.filter { $0.deadline.map { now >= $0 } ?? false }
        let gone = Set((notices + questions).map(\.id))
        items.removeAll { gone.contains($0.id) }
        return (notices, questions)
    }

    mutating func removeAll() { items.removeAll() }

    /// One second's upkeep: notices past their time go; questions past their
    /// deadline (`timedOut`), in a folder hidden since (`hidden`) or whose
    /// asker went away (`gone`) are taken off for their answers. A folder
    /// muted or unmuted since marks its rows, and previews turned off forget
    /// the words.
    mutating func sweep(now: Date, gone: (String) -> Bool, folderMode: (String) -> SessionQuiet.Mode?, previews: Bool)
        -> (timedOut: [IslandNotice], hidden: [IslandNotice], gone: [IslandNotice]) {
        let timedOut = expire(now: now).questions
        var hidden: [IslandNotice] = []
        var left: [IslandNotice] = []
        for notice in items {
            if notice.isQuestion, gone(notice.id) {
                left.append(notice)
                remove(notice.id)
                continue
            }
            let mode = notice.project.flatMap(folderMode)
            if mode == .hide {
                remove(notice.id)
                if notice.isQuestion { hidden.append(notice) }
            } else if (mode == .mute) != notice.muted {
                update(notice.id) { $0.muted = mode == .mute }
            }
        }
        if !previews { forgetText() }
        return (timedOut, hidden, left)
    }

    mutating func update(_ id: String, _ change: (inout IslandNotice) -> Void) {
        guard let at = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[at])
    }

    /// Show previews turned off: the words go, "Notice from CI" stays.
    mutating func forgetText() {
        for index in items.indices where items[index].text != nil || items[index].title != nil {
            items[index].text = nil
            items[index].title = nil
        }
    }

    /// The order the list shows them in: questions first, the oldest on
    /// top as it waited longest; then notices, the newest on top.
    var ordered: [IslandNotice] {
        questions.sorted { $0.date < $1.date } + notices.sorted { $0.date > $1.date }
    }

    /// Rows for the top of the list, and rows for each project group shown.
    static func placement(_ ordered: [IslandNotice], groups: Set<String>?) -> (top: [IslandNotice], grouped: [String: [IslandNotice]]) {
        guard let groups else { return (ordered, [:]) }
        var top: [IslandNotice] = []
        var grouped: [String: [IslandNotice]] = [:]
        for notice in ordered {
            if let key = notice.groupKey, groups.contains(key) {
                grouped[key, default: []].append(notice)
            } else {
                top.append(notice)
            }
        }
        return (top, grouped)
    }
}

extension IslandNoticeBoard {
    enum Admission: Equatable {
        case refused(Data)
        case shown(IslandNotice)
    }

    /// What becomes of a request: refused with its answer, or on the board.
    /// A hidden folder's notice is let go as taken, and its question answered
    /// `hidden` at once, like a hidden session's permission (#310).
    static func admit(_ request: IslandProtocol.Request, now: Date, id: String = UUID().uuidString,
                      limiter: inout IslandProtocol.RateLimiter, board: inout IslandNoticeBoard,
                      folderMode: (String) -> SessionQuiet.Mode?, previews: Bool) -> Admission {
        guard limiter.allows(request.source, at: now) else {
            return .refused(IslandProtocol.refusal(request.hook, .rateLimited))
        }
        let mode = request.project.flatMap(folderMode)
        if mode == .hide {
            return .refused(request.hook == .ask ? IslandProtocol.answerReply(nil, reason: .hidden) : IslandProtocol.notifyReply())
        }
        let kind: IslandNotice.Kind = request.hook == .ask
            ? .question(options: request.options, deadline: now.addingTimeInterval(TimeInterval(request.timeout)))
            : .notice(request.level)
        let notice = IslandNotice(id: id, kind: kind, source: request.source, title: previews ? request.title : nil,
                                  text: previews ? request.text : nil, project: request.project, date: now,
                                  muted: mode == .mute)
        if board.add(notice) == .busy { return .refused(IslandProtocol.answerReply(nil, reason: .busy)) }
        return .shown(notice)
    }
}

/// How a notice or question's age and remaining time read on its row.
enum IslandNoticeFormat {
    /// "now", "4m", "2h".
    static func age(since date: Date, now: Date, text: NotchClaudeSessionStrings) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return text.noticeNow }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        return "\(Int(seconds / 3600))h"
    }

    /// "4:59", or "1:02:03" past an hour.
    static func remaining(until deadline: Date, now: Date) -> String {
        let seconds = max(0, Int(deadline.timeIntervalSince(now).rounded(.up)))
        let hours = seconds / 3600, minutes = seconds % 3600 / 60, rest = seconds % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}
