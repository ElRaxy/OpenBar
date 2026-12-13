// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation
#if canImport(IslandProtocol)
import IslandProtocol
#endif

/// The notices and questions anything on the computer sends the island
/// (#410), over the hooks' own socket: same user only, nothing on the
/// network (`ClaudeHookServer`). A question's connection is held until it is
/// answered, dismissed, timed out, hidden, or its asker goes away.
final class IslandNoticeService: ObservableObject {
    static let shared = IslandNoticeService()

    @Published private(set) var board = IslandNoticeBoard() {
        didSet {
            // The closed island shows a question waiting as it shows a session's.
            let waiting = board.questions.filter { !$0.muted }.count
            if ClaudeSessionService.shared.externalWaiting != waiting { ClaudeSessionService.shared.externalWaiting = waiting }
        }
    }

    private var held: [String: ClaudeHookServer.Connection] = [:]
    private var limiter = IslandProtocol.RateLimiter()
    private var timer: Timer?

    private init() {}

    var items: [IslandNotice] { board.ordered }

    /// A request from the socket, on the hooks' queue. Everything else
    /// happens on the main thread, where the island reads the board.
    func receive(_ payload: Data, from connection: ClaudeHookServer.Connection) {
        let decoded = IslandProtocol.decode(payload)
        let hook = IslandProtocol.hook(of: payload)
        DispatchQueue.main.async { [self] in take(decoded, hook: hook, from: connection, now: Date()) }
    }

    /// Main thread.
    private func take(_ decoded: IslandProtocol.Decoded, hook: IslandProtocol.Hook?,
                      from connection: ClaudeHookServer.Connection, now: Date) {
        // Sessions turned off meanwhile: as if no island had listened.
        guard NotchClaudeSessionsSupport.isEnabled() else { return connection.finish() }
        let request: IslandProtocol.Request
        switch decoded {
        case .refused(let reason, let detail):
            return connection.finish(IslandProtocol.refusal(hook, reason, detail: detail))
        case .request(let taken):
            request = taken
        }
        let outcome = IslandNoticeBoard.admit(request, now: now, limiter: &limiter, board: &board,
                                 folderMode: { SessionQuiet.folderMode(SessionQuiet.rules(), cwd: $0, remote: nil) },
                                 previews: NotchClaudeSessionsSupport.policy().previews)
        switch outcome {
        case .refused(let reply):
            connection.finish(reply)
        case .shown(let notice):
            if notice.isQuestion {
                held[notice.id] = connection
            } else {
                connection.finish(IslandProtocol.notifyReply())
            }
            DiagnosticsLog.info("island-notices", "\(notice.isQuestion ? "question" : "notice") from \(notice.source)")
            keepTicking()
            interrupt(notice, now: now)
        }
    }

    /// A request one of the person's approval rules denied (#513): a short
    /// notice naming the session and the rule, as Windows and Linux show it.
    /// A muted or hidden session brings none. Main thread.
    func ruleDenied(session: ClaudeSession, rule: String, now: Date = Date()) {
        guard NotchClaudeSessionsSupport.isEnabled(), session.quiet == nil else { return }
        let text = FeatureStrings.notchClaudeSessions(L10n.shared.language)
        let notice = IslandNotice(id: UUID().uuidString, kind: .notice(.error), source: "Openbar", title: session.name,
                                  text: text.deniedByRule(rule), project: session.cwd.isEmpty ? nil : session.cwd,
                                  date: now)
        _ = board.add(notice)
        keepTicking()
        interrupt(notice, now: now)
    }

    // MARK: Answers

    /// The person picked a choice. Main thread.
    func answer(_ id: String, with option: String) {
        guard let notice = board.items.first(where: { $0.id == id }), notice.options.contains(option) else { return }
        board.remove(id)
        held.removeValue(forKey: id)?.finish(IslandProtocol.answerReply(option))
        settle()
    }

    /// The person closed it: a notice goes, a question is answered `dismissed`.
    func dismiss(_ id: String) {
        guard let notice = board.remove(id) else { return }
        if notice.isQuestion { held.removeValue(forKey: id)?.finish(IslandProtocol.answerReply(nil, reason: .dismissed)) }
        settle()
    }

    /// Sessions turned off: every question goes back unanswered, so its
    /// asker hears the island went away, and the rows go.
    func stop() {
        held.values.forEach { $0.finish() }
        held = [:]
        board.removeAll()
        settle()
    }

    // MARK: Time

    private func keepTicking() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick(now: Date()) }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func settle() {
        guard board.items.isEmpty else { return }
        timer?.invalidate()
        timer = nil
    }

    /// Each second while anything shows: time running out, askers gone,
    /// folders hidden or previews turned off since.
    func tick(now: Date) {
        var next = board
        let swept = next.sweep(now: now, gone: { [held] id in held[id].map { $0.peerIsGone || $0.isClosed } ?? false },
                               folderMode: { [rules = SessionQuiet.rules()] in SessionQuiet.folderMode(rules, cwd: $0, remote: nil) },
                               previews: NotchClaudeSessionsSupport.policy().previews)
        for question in swept.timedOut { held.removeValue(forKey: question.id)?.finish(IslandProtocol.answerReply(nil, reason: .timeout)) }
        for question in swept.hidden { held.removeValue(forKey: question.id)?.finish(IslandProtocol.answerReply(nil, reason: .hidden)) }
        for question in swept.gone {
            // Its script was stopped: nobody is left to read an answer.
            DiagnosticsLog.info("island-notices", "question from \(question.source) dropped: its asker is gone")
            held.removeValue(forKey: question.id)?.finish()
        }
        if next != board { board = next }
        settle()
    }

    // MARK: Interrupting

    /// A sound and the island, as a session's finished turn (a notice) or
    /// question (a question) would get them: not for a muted folder, and
    /// not in quiet hours (#310).
    private func interrupt(_ notice: IslandNotice, now: Date) {
        guard !notice.muted else { return }
        let hours = SessionQuiet.Hours.load()
        guard hours.allows(false, at: now, focusOn: SessionQuiet.FocusReading.shared.current(hours)) else { return }
        let kind: SessionSoundKind = notice.isQuestion ? .question : .finished
        let choice = SessionSoundPreferences.choice(kind)
        if !SessionSoundPreferences.muted(), SessionSoundPreferences.volume() > 0, choice != "none",
           !NotchService.shared.presentationSuspended {
            SessionSoundPlayer.play(choice, volume: SessionSoundPreferences.volume())
        }
        NotchService.shared.presentIslandNotice(notice)
    }
}
