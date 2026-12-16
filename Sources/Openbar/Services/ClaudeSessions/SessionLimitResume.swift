// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Continue after the limit resets (#511): a session the plan's usage limit
/// stopped is sent a reply, `continue` by default, a minute after the limit
/// lifts, through the normal reply path. Kept in step with
/// `windows/src-tauri/src/sessions/limit_resume.rs`.
///
/// The service calls `step` each time it publishes: it plans a continue for
/// each session stopped with a known reset that takes replies, drops the plan
/// quietly when the session goes on by itself or the person types into it,
/// and hands back the sessions due now. It tries once per reset: a session
/// that hits the limit again right after is left alone.
struct SessionLimitResume {
    /// How long after the reset the reply goes: the limit has surely lifted.
    static let delay: TimeInterval = 60
    /// Past the due time by more than this, the computer was asleep through
    /// it: the page says the session continued late.
    static let lateAfter: TimeInterval = 5 * 60
    /// Sessions of one account due together are sent this far apart.
    static let stagger: TimeInterval = 5
    /// A new limit stop this soon after the reply is the same limit again.
    static let againWithin: TimeInterval = 15 * 60
    /// How long the page says it continued.
    static let shownFor: TimeInterval = 30 * 60
    /// The reply when Settings leaves the text empty.
    static let defaultText = "continue"
    /// The longest reply kept, as on Windows and Linux.
    static let textLimit = 4000

    /// Settings › Sessions › Continue after the limit resets.
    enum Mode: String, CaseIterable {
        case off
        /// The switch on each stopped session starts off.
        case ask
        /// The switch on each stopped session starts on.
        case always

        init(stored: String?) { self = stored.flatMap(Mode.init(rawValue:)) ?? .off }
    }

    /// The mode and reply Settings hold.
    static func settings(_ defaults: UserDefaults = .standard) -> (mode: Mode, text: String) {
        let mode = Mode(stored: defaults.string(forKey: DefaultsKey.notchSessionsContinueAfterLimit))
        return (mode, replyText(defaults.string(forKey: DefaultsKey.notchSessionsContinueAfterLimitText)))
    }

    /// The reply as typed in Settings: trimmed, `continue` when blank.
    static func replyText(_ stored: String?) -> String {
        let text = (stored ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? defaultText : String(text.prefix(textLimit))
    }

    /// A session to send the reply to now.
    struct Due: Equatable {
        let session: String
        let late: Bool
    }

    /// A continue waiting for its reset.
    private struct Plan: Equatable {
        let stopAt: Date
        var resetsAt: Date
        let account: String
        /// Set by the page's switch; otherwise the mode decides.
        var on: Bool?
    }

    /// A continue that went, or tried to.
    private struct Attempt: Equatable {
        /// The stop it answered; once it gave up, the stop that came right after.
        var stopAt: Date
        var resetsAt: Date
        let sentAt: Date
        let late: Bool
        var state: SessionAutoContinue.State
        var reason: String?
    }

    private var plans: [String: Plan] = [:]
    private var attempts: [String: Attempt] = [:]
    /// When each account last had a reply sent, for the stagger.
    private var lastSent: [String: Date] = [:]

    /// The stop a session shows while the limit holds, with its reset.
    private static func stop(of session: ClaudeSession) -> (at: Date, resetsAt: Date)? {
        guard session.phase == .limited, let stop = session.limitStop, let resets = stop.resetsAt else { return nil }
        return (stop.at, resets)
    }

    /// A turn began since the stop, or the session works or waits again: the
    /// person typed into it, or it went on by itself. A command the stopped
    /// turn left running (`.background`, a dev server) is not a new turn.
    private static func wentOn(_ session: ClaudeSession, since stopAt: Date) -> Bool {
        session.phase.isWorking || session.phase.isWaiting
            || (session.turnStarted.map { $0.timeIntervalSince(stopAt) > 0.5 } ?? false)
    }

    /// Whether a reply could reach the session: the option is hidden otherwise.
    static func takesReplies(_ session: ClaudeSession) -> Bool {
        NotchClaudeSessionsSupport.repliesReach(session) && session.background?.ended != true
    }

    /// The page's switch. False when the session has no continue planned.
    @discardableResult
    mutating func setOn(_ session: String, _ on: Bool) -> Bool {
        guard plans[session] != nil else { return false }
        plans[session]?.on = on
        return true
    }

    /// Plans, cancels and decorates; returns the sessions due now.
    mutating func step(_ sessions: inout [ClaudeSession], mode: Mode, now: Date,
                       takesReplies: (ClaudeSession) -> Bool = SessionLimitResume.takesReplies) -> [Due] {
        let listed = Set(sessions.map(\.id))
        plans = plans.filter { listed.contains($0.key) }
        attempts = attempts.filter { listed.contains($0.key) }
        if mode == .off { plans = [:] }
        for session in sessions {
            let id = session.id
            if let (stopAt, resetsAt) = Self.stop(of: session) {
                // The same limit again, right after the reply: stop trying.
                if var attempt = attempts[id], attempt.state == .sending || attempt.state == .continued,
                   stopAt > attempt.stopAt, stopAt.timeIntervalSince(attempt.sentAt) >= -1,
                   stopAt.timeIntervalSince(attempt.sentAt) <= Self.againWithin {
                    attempt.state = .gaveUp
                    attempt.stopAt = stopAt
                    attempt.resetsAt = resetsAt
                    attempts[id] = attempt
                    plans[id] = nil
                }
                if let attempt = attempts[id], attempt.state == .gaveUp, attempt.stopAt == stopAt { continue }
                // A later stop leaves what happened at an earlier one behind.
                if let attempt = attempts[id], attempt.stopAt < stopAt { attempts[id] = nil }
                if mode == .off || !takesReplies(session) {
                    plans[id] = nil
                    continue
                }
                if let plan = plans[id], plan.stopAt == stopAt {
                    plans[id]?.resetsAt = resetsAt
                } else if attempts[id]?.stopAt != stopAt {
                    plans[id] = Plan(stopAt: stopAt, resetsAt: resetsAt, account: session.account ?? "", on: nil)
                }
            } else if let plan = plans[id], Self.wentOn(session, since: plan.stopAt) {
                // Cancelled quietly: it goes on without Openbar.
                plans[id] = nil
            }
        }
        // A gave-up note lasts while that stop does; any other note a while.
        attempts = attempts.filter { id, attempt in
            switch attempt.state {
            case .gaveUp:
                return sessions.first { $0.id == id }.flatMap(Self.stop(of:))?.at == attempt.stopAt
            case .sending:
                return true
            default:
                return now.timeIntervalSince(attempt.sentAt) <= Self.shownFor
            }
        }
        let due = self.due(sessions, mode: mode, now: now, takesReplies: takesReplies)
        // A switch left off past its time: nothing more to offer.
        plans = plans.filter { _, plan in
            (plan.on ?? (mode == .always)) || now < plan.resetsAt.addingTimeInterval(Self.delay)
        }
        for index in sessions.indices {
            sessions[index].autoContinue = shown(sessions[index].id, mode: mode)
        }
        return due
    }

    private mutating func due(_ sessions: [ClaudeSession], mode: Mode, now: Date,
                              takesReplies: (ClaudeSession) -> Bool) -> [Due] {
        let ready = plans.filter { id, plan in
            guard plan.on ?? (mode == .always), now >= plan.resetsAt.addingTimeInterval(Self.delay),
                  let session = sessions.first(where: { $0.id == id }) else { return false }
            // Still stopped by a limit that has not lifted: wait.
            let lifted = Self.stop(of: session).map { now >= $0.resetsAt.addingTimeInterval(Self.delay) } ?? true
            return takesReplies(session) && !Self.wentOn(session, since: plan.stopAt) && lifted
        }
        .sorted { $0.value.resetsAt != $1.value.resetsAt ? $0.value.resetsAt < $1.value.resetsAt : $0.key < $1.key }
        var due: [Due] = []
        for (id, plan) in ready {
            // A clock set back leaves `last` ahead of now: the gap has passed.
            if let last = lastSent[plan.account], now >= last, now.timeIntervalSince(last) < Self.stagger { continue }
            let late = now.timeIntervalSince(plan.resetsAt.addingTimeInterval(Self.delay)) > Self.lateAfter
            lastSent[plan.account] = now
            plans[id] = nil
            attempts[id] = Attempt(stopAt: plan.stopAt, resetsAt: plan.resetsAt, sentAt: now, late: late,
                                   state: .sending, reason: nil)
            due.append(Due(session: id, late: late))
        }
        return due
    }

    /// The reply path answered: nil when it was sent, else why not.
    mutating func finished(_ session: String, refusal: String?) {
        guard var attempt = attempts[session], attempt.state == .sending else { return }
        if let refusal {
            attempt.state = .failed
            attempt.reason = refusal
        } else {
            attempt.state = .continued
        }
        attempts[session] = attempt
    }

    private func shown(_ session: String, mode: Mode) -> SessionAutoContinue? {
        if let plan = plans[session] {
            return SessionAutoContinue(state: .scheduled, resetsAt: plan.resetsAt,
                                       dueAt: plan.resetsAt.addingTimeInterval(Self.delay),
                                       on: plan.on ?? (mode == .always))
        }
        return attempts[session].map {
            SessionAutoContinue(state: $0.state, resetsAt: $0.resetsAt, dueAt: $0.resetsAt.addingTimeInterval(Self.delay),
                                on: true, sentAt: $0.sentAt, late: $0.late, reason: $0.reason)
        }
    }

    /// Time left as a clock: 4:05, or 1:02:09 past an hour.
    static func countdown(_ seconds: TimeInterval) -> String {
        let s = seconds.isFinite ? max(0, Int(seconds.rounded(.up))) : 0
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// Time left in whole minutes, rounded up: «16 min», «1 h, 5 min». Under the card's «Continue at 15:55» a clock
    /// like 16:00 read as another time (VanguardIA fork, 16-12).
    static func minutesLeft(_ seconds: TimeInterval, locale: Locale) -> String {
        let minutes = seconds.isFinite ? max(1, Int((seconds / 60).rounded(.up))) : 1
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .short
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        return formatter.string(from: TimeInterval(minutes * 60)) ?? "\(minutes) min"
    }

    /// What the reply path's refusal is called, as on Windows and Linux.
    static func reason(_ failure: ClaudeReplyFailure) -> String {
        switch failure {
        case .waiting: return "waiting"
        case .askedFirst: return "asked"
        case .notReturned: return "notReturned"
        case .unreachable: return "unreachable"
        case .unsure: return "unsure"
        }
    }
}

/// What a session shows of its continue after the limit (#511): the card on
/// its page and the mark on its row (`autoContinue` on Windows and Linux).
struct SessionAutoContinue: Equatable {
    enum State: String, Equatable {
        /// Waiting for the reset; sent then if `on`.
        case scheduled
        /// Being typed into the session.
        case sending
        /// Sent.
        case continued
        /// It hit the limit again right after: no more tries for this reset.
        case gaveUp
        /// The reply could not reach the session.
        case failed
    }

    var state: State
    /// When the limit lifts.
    var resetsAt: Date
    /// When the reply goes: a minute after.
    var dueAt: Date
    /// The page's switch.
    var on: Bool
    var sentAt: Date? = nil
    /// Sent well after its time, the computer having slept through it.
    var late = false
    /// Why it failed, as the reply path says (`unreachable`, `waiting`, …).
    var reason: String? = nil

    /// Openbar sent the reply: the key an away notice is told under, once.
    var continuedKey: String? {
        guard state == .continued, let sentAt else { return nil }
        return String(sentAt.timeIntervalSince1970)
    }
}
