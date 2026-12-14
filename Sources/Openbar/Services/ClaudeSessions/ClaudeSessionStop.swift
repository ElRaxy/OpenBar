// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Stop a Claude Code turn, and compact a conversation, from the island
/// (#309): the rules for when each may go, shared by the service and tests.
enum ClaudeSessionStop {
    /// Why Stop can't go to a session, nil when it can. Escape interrupts a
    /// Claude Code turn, so it goes only to one that is working, never while
    /// a dialog waits (there it would answer the dialog, which is Deny's job),
    /// and only where the island can press Escape on its own.
    static func refusal(_ session: ClaudeSession, asking: Bool, takesEscape: Bool) -> Refusal? {
        if session.provider != .claude || session.host.remoteAlias != nil || session.background != nil
            || session.origin != nil || session.pid <= 1 {
            return .unreachable
        }
        if session.phase.isWaiting || session.waitingFor != nil || session.permission != nil || asking {
            return .waiting
        }
        if !session.phase.isWorking { return .idle }
        return takesEscape ? nil : .unreachable
    }

    /// Why `/compact` can't be typed into a session, nil when it can: the
    /// ways a reply reaches it, while it isn't working.
    static func compactRefusal(_ session: ClaudeSession, asking: Bool) -> Refusal? {
        if session.provider != .claude || session.host.remoteAlias != nil || session.origin != nil {
            return .unreachable
        }
        if session.phase.isActive { return .working }
        if !NotchClaudeSessionsSupport.canReply(session) { return .unreachable }
        return asking || session.permission != nil ? .waiting : nil
    }

    /// Why the phone can't type a command (`/compact`, `/model`, `/plan`)
    /// into a session now (#497): Compact's rules, but a session waiting on
    /// the person says so, where the island would just grey the button.
    static func phoneRefusal(_ session: ClaudeSession, asking: Bool) -> Refusal? {
        let refusal = compactRefusal(session, asking: asking)
        guard refusal == .unreachable, session.provider == .claude, session.host.remoteAlias == nil, session.origin == nil,
              session.phase.isWaiting || session.waitingFor != nil || session.permission != nil || asking else { return refusal }
        return .waiting
    }

    enum Refusal: Equatable {
        case unreachable, waiting, idle, working
    }

    /// Whether the island can press Escape alone in the session's terminal.
    /// Terminal's `do script` always sends a return after the text, and
    /// Escape with a return in one write reads as Option-Return to Claude
    /// Code, which breaks the line instead of stopping the turn.
    static func takesEscape(_ host: ClaudeSessionHost) -> Bool {
        if case .terminal = host { return false }
        return ClaudeTyping.takesKeys(host)
    }

    /// What Compact types: `/compact`, and the person's note on one line.
    static func command(_ note: String) -> String {
        let note = String(note.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(1000))
        return note.isEmpty ? "/compact" : "/compact \(note)"
    }

    /// The sessions still stopped by the person: a turn that began after the
    /// stop, or a session that left, clears it.
    static func stillStopped(_ stopped: [String: Date], in sessions: [ClaudeSession]) -> [String: Date] {
        stopped.filter { id, at in
            guard let session = sessions.first(where: { $0.id == id }) else { return false }
            return session.turnStarted.map { $0 <= at.addingTimeInterval(1) } ?? true
        }
    }
}
