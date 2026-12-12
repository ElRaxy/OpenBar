// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// A Claude Code agent team under its lead (#311): which teammates show
/// first, their colors, and the words for their states. Mirrors
/// windows/src/sessions/team/team.ts.
enum NotchClaudeTeam {
    /// The session's team, when it has at least one teammate.
    static func team(_ session: ClaudeSession) -> ClaudeTeam? {
        session.team.flatMap { $0.members.isEmpty ? nil : $0 }
    }

    /// Waiting on the person first, then failed, working, resting, gone.
    static func ordered(_ team: ClaudeTeam) -> [ClaudeTeammate] {
        func rank(_ state: ClaudeTeammate.State) -> Int {
            switch state {
            case .waiting: 0
            case .failed: 1
            case .working: 2
            case .idle: 3
            case .shutDown: 4
            }
        }
        return team.members.sorted {
            rank($0.state) != rank($1.state) ? rank($0.state) < rank($1.state)
                : $0.since != $1.since ? $0.since < $1.since : $0.name < $1.name
        }
    }



    /// Whether a state's mark wears the teammate's own color. Working does, like
    /// the name beside it, so a blue teammate never reads "Working" in Claude's
    /// orange; waiting and failed keep theirs, resting and gone stay gray.
    static func markWearsOwnColor(_ state: ClaudeTeammate.State) -> Bool { state == .working }

    static func label(_ state: ClaudeTeammate.State, text: NotchClaudeSessionStrings) -> String {
        switch state {
        case .working: text.teamWorking
        case .idle: text.teamIdle
        case .waiting: text.teamWaiting
        case .failed: text.teamFailed
        case .shutDown: text.teamShutDown
        }
    }

    /// The general-purpose agent says nothing a name doesn't; any other type is worth its chip.
    static func shownType(_ mate: ClaudeTeammate) -> String? {
        mate.agentType.isEmpty || mate.agentType == "general-purpose" ? nil : mate.agentType
    }

    /// "Team · 3 of 7 tasks", or "Team · 3 teammates" when the team keeps no list.
    static func line(_ session: ClaudeSession, team: ClaudeTeam, text: NotchClaudeSessionStrings) -> String {
        if let tasks = session.tasks, tasks.total > 0 { return text.teamTasks(tasks.done, tasks.total) }
        return text.teamMembers(team.members.filter { $0.state != .shutDown }.count)
    }

    /// What a teammate is on, in a few words: its task, or what it asks.
    static func detail(_ mate: ClaudeTeammate, text: NotchClaudeSessionStrings) -> String {
        switch mate.state {
        case .waiting where mate.asks != nil: return text.teamAsks(mate.asks ?? "")
        case .failed: return mate.task ?? text.teamFailedDetail
        case .shutDown: return text.teamShutDownDetail
        case .idle: return mate.task ?? text.teamFree
        default: return mate.task ?? mate.activity ?? text.teamBusy
        }
    }

    /// One line for VoiceOver: who, what kind, how far, on what.
    static func accessibilityLabel(_ mate: ClaudeTeammate, text: NotchClaudeSessionStrings) -> String {
        [mate.name, shownType(mate), label(mate.state, text: text), detail(mate, text: text)]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// The teammate an ask on the lead comes from: named by the hook, or the
    /// one waiting while the lead's terminal holds a teammate's dialog.
    static func asker(_ session: ClaudeSession) -> ClaudeTeammate? {
        guard let team = team(session) else { return nil }
        if let request = session.permission?.requestID { return team.members.first { $0.requestID == request } }
        guard session.phase == .waitingPermission else { return nil }
        return team.members.first { $0.state == .waiting && $0.requestID == nil }
    }

    /// The lead's second line while it leads a team; nil keeps the usual one.
    static func activity(_ session: ClaudeSession, phaseName: String, text: NotchClaudeSessionStrings) -> String? {
        guard let team = team(session) else { return nil }
        if session.phase == .waitingPermission, let asker = asker(session) {
            let what = session.permission.map { $0.fitsOnALine ? $0.detail : $0.summary ?? $0.tool } ?? asker.asks ?? ""
            return phaseName + " · " + text.teamWantsToRun(asker.name, what)
        }
        switch session.phase {
        case .generating, .runningTool, .background: return line(session, team: team, text: text)
        case .finished, .idle: return phaseName + " · " + line(session, team: team, text: text)
        default: return nil
        }
    }

}
