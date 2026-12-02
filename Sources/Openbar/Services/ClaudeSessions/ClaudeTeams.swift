// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Claude Code agent teams (#311). Every session with teams on has one team,
/// `session-<first 8 characters of its id>`, kept in
/// `<config>/teams/<team>/config.json` while the lead runs and removed when
/// it exits; the team's task list is `<config>/tasks/<team>/<id>.json`.
/// Teammates run inside the lead (its subagents, named by `agent_type`) or
/// each in a tmux or iTerm2 pane of its own, as a separate `claude` started
/// with `--agent-name`, `--team-name` and `--parent-session-id` that keeps
/// no registry record. See docs/claude-sessions-spike.md, "Agent teams".
/// Mirrors windows/src-tauri/src/sessions/teams.rs.
enum ClaudeTeams {
    /// The lead's own entry in a team's members.
    static let leadType = "team-lead"
    /// The lead's notice when a pane teammate's ask waits in its terminal.
    static let workerAsk = "worker_permission_prompt"
    /// How long a teammate's ask outlasts the lead's registry not yet saying it waits.
    static let askSlack: TimeInterval = 10

    /// The team a session leads, named as Claude Code names it.
    static func teamName(_ sessionID: String) -> String {
        String(("session-" + sessionID.prefix(8)).map { $0.isASCII && ($0.isLetter || $0.isNumber) ? Character($0.lowercased()) : "-" })
    }

    static func configURL(claude: URL, sessionID: String) -> URL {
        claude.appending(path: "teams").appending(path: teamName(sessionID)).appending(path: "config.json")
    }

    static func tasksFolder(claude: URL, sessionID: String) -> URL {
        claude.appending(path: "tasks").appending(path: teamName(sessionID))
    }

    /// A teammate as the team's config names it.
    struct Member: Equatable {
        var name: String
        var agentType: String
        var color: String?
        var pane: ClaudeTeammate.Pane?
        /// Pane teammates only: false once one rests or fails.
        var active: Bool?
    }

    struct Config: Equatable {
        var name: String
        /// The teammates, the lead left out.
        var members: [Member]
    }

    /// The team the session leads, from its config file, when the file names
    /// that session as its lead.
    static func config(_ data: Data, sessionID: String) -> Config? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              json["leadSessionId"] as? String == sessionID else { return nil }
        func text(_ m: [String: Any], _ key: String) -> String? {
            (m[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        let members = (json["members"] as? [[String: Any]] ?? [])
            .filter { text($0, "agentType") != leadType }
            .compactMap { m -> Member? in
                guard let name = text(m, "name") else { return nil }
                let pane: ClaudeTeammate.Pane? = switch text(m, "backendType") {
                case "tmux": .tmux
                case "iterm2": .iterm2
                default: nil
                }
                return Member(name: name, agentType: text(m, "agentType") ?? "general-purpose",
                              color: text(m, "color"), pane: pane, active: m["isActive"] as? Bool)
            }
            .prefix(64)
        return Config(name: text(json, "name") ?? teamName(sessionID), members: Array(members))
    }

    /// "researcher needs permission for Bash": the lead's notice when a pane
    /// teammate's ask waits in the lead's terminal.
    static func workerAsk(_ message: String) -> (name: String, tool: String)? {
        guard let range = message.range(of: " needs permission for ") else { return nil }
        let name = message[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        var tool = message[range.upperBound...].trimmingCharacters(in: .whitespaces)
        while tool.hasSuffix(".") { tool.removeLast() }
        return name.isEmpty || tool.isEmpty ? nil : (name, tool)
    }

    /// A pane teammate's process, from its command line.
    struct PaneArgs: Equatable {
        var name: String
        var team: String
        var leadSession: String
    }

    static func paneArgs(_ args: [String]) -> PaneArgs? {
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count, !args[i + 1].isEmpty else { return nil }
            return args[i + 1]
        }
        guard let lead = value("--parent-session-id") else { return nil }
        let agentID = value("--agent-id")
        let split = agentID?.split(separator: "@", maxSplits: 1).map(String.init)
        guard let name = value("--agent-name") ?? split?.first,
              let team = value("--team-name") ?? (split?.count == 2 ? split?[1] : nil) else { return nil }
        return PaneArgs(name: name, team: team, leadSession: lead)
    }

    /// Whether a subagent of the lead is the in-process teammate `name`: its
    /// hooks name the teammate as their agent type, and its id starts with it.
    static func isTeammate(_ agent: ClaudeSubagent, name: String) -> Bool {
        agent.type == name || agent.id.hasPrefix("a\(name)-")
    }

    /// Whether a pane teammate's transcript ends on an API error: its last
    /// message is the error, with nothing asked of it since.
    static func endsOnError(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 65_536 ? size - 65_536 : 0)
        return lastTurnFailed((try? handle.readToEnd()) ?? Data())
    }

    static func lastTurnFailed(_ tail: Data) -> Bool {
        for line in tail.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let json = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
            switch json["type"] as? String {
            case "assistant": return json["isApiErrorMessage"] as? Bool == true
            case "user": return false
            default: continue
            }
        }
        return false
    }

    /// The subject of the task `name` owns and is on, from the team's list.
    static func task(of tasks: ClaudeTaskProgress?, name: String) -> String? {
        tasks?.items.first { $0.state == .current && $0.owner == name }?.title
    }
}

/// A teammate as the island shows it.
struct ClaudeTeammate: Equatable, Identifiable {
    enum State: Equatable { case working, idle, waiting, failed, shutDown }
    enum Pane: String, Equatable { case tmux, iterm2 }

    var id: String { name }
    var name: String
    /// The agent it was spawned as: general-purpose, or a custom one.
    var agentType: String
    var color: String?
    /// A pane of its own, or none: inside the lead.
    var pane: Pane?
    var state: State
    /// Since when it has been in that state.
    var since: Date
    /// The subject of the task it owns and is on.
    var task: String?
    /// The tool it asks the person about, while waiting.
    var asks: String?
    /// What its last tool call was, for a teammate on a team without tasks.
    var activity: String?
    /// The held ask it waits on, when the island can answer it.
    var requestID: String?
}

/// A Claude Code agent team a session leads.
struct ClaudeTeam: Equatable {
    var name: String
    var members: [ClaudeTeammate]
}

/// A pane teammate as its own hooks tell it.
struct ClaudePaneMate: Equatable {
    var working = false
    var activity: String?
    var ended = false
    var failed = false
}

/// What the engine keeps of a session's team between snapshots.
struct ClaudeTeamState {
    var config: ClaudeTeams.Config?
    /// Teammates that left the config while the team lives: shut down.
    var gone: [String: (member: ClaudeTeams.Member, at: Date)] = [:]
    var panes: [String: ClaudePaneMate] = [:]
    /// A pane teammate's ask waiting in the lead's terminal.
    var workerAsk: (name: String, tool: String, at: Date)?
    /// Which subagent each held ask came from.
    var asks: [String: String] = [:]
    /// When each teammate's shown state began.
    var states: [String: (state: ClaudeTeammate.State, since: Date)] = [:]

    /// A new reading of the config: members that left it are kept as gone.
    mutating func read(_ config: ClaudeTeams.Config, now: Date) {
        for member in self.config?.members ?? [] where !config.members.contains(where: { $0.name == member.name }) {
            if gone[member.name] == nil { gone[member.name] = (member, now) }
        }
        for member in config.members { gone[member.name] = nil }
        self.config = config
    }

    var hasMembers: Bool { !(config?.members.isEmpty ?? true) || !gone.isEmpty }

    /// Whether a subagent of the lead is one of its in-process teammates.
    func isMate(_ agent: ClaudeSubagent) -> Bool {
        ((config?.members ?? []) + gone.values.map(\.member))
            .contains { $0.pane == nil && ClaudeTeams.isTeammate(agent, name: $0.name) }
    }

    /// A pane teammate on a turn, for the lead's phase.
    var paneWorking: Bool {
        (config?.members ?? []).contains { member in
            guard member.pane != nil else { return false }
            guard let pane = panes[member.name] else { return member.active == true }
            return pane.working && !pane.ended
        }
    }
}
