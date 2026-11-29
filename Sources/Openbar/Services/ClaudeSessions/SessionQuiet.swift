// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

import Foundation

/// Sessions the person muted or hid, one by one or by folder, and quiet hours
/// (#310). A muted session stays listed with its state but makes no sound,
/// opens no island, sends no reminder and isn't counted as waiting; a hidden
/// one leaves the list, and its permission ask goes back to the agent's own
/// prompt. The same as Windows' `sessions/quiet.rs` and `sessions/quiet.ts`.
enum SessionQuiet {
    enum Mode: String, Equatable { case mute, hide }

    /// What holds for one session: its own mark, or its folder's rule.
    struct State: Equatable {
        var mode: Mode
        var byFolder: Bool
    }

    /// A folder rule from Settings.
    struct Rule: Equatable {
        /// The project's path: resolved on this Mac, as written on a host.
        var path: String
        /// The SSH alias of the host the folder is on; nil on this Mac.
        var remote: String?
        var mode: Mode
    }

    // MARK: Folders

    /// The worktree folders that count as their repository, as the grouping has them.
    static let markers = ["/.claude/worktrees/", "/.openbar/worktrees/", "/.gemini/worktrees/"]

    /// The folders as Settings keeps them, each `["path": …, "remote": …, "mode": "mute"|"hide"]`.
    static func storedFolders(_ defaults: UserDefaults = .standard) -> [[String: String]] {
        (defaults.array(forKey: DefaultsKey.notchSessionsQuietFolders) ?? []).compactMap { entry in
            guard let entry = entry as? [String: Any], let path = entry["path"] as? String,
                  !path.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            var folder = ["path": path, "mode": entry["mode"] as? String == "hide" ? "hide" : "mute"]
            if let remote = entry["remote"] as? String, !remote.isEmpty { folder["remote"] = remote }
            return folder
        }
    }

    static func saveFolders(_ folders: [[String: String]], _ defaults: UserDefaults = .standard) {
        defaults.set(folders, forKey: DefaultsKey.notchSessionsQuietFolders)
    }

    /// The rules Settings holds, ready to match.
    static func rules(_ defaults: UserDefaults = .standard) -> [Rule] {
        storedFolders(defaults).map { folder in
            let remote = folder["remote"]
            return Rule(path: normalize(folder["path"] ?? "", remote: remote != nil), remote: remote,
                        mode: folder["mode"] == "hide" ? .hide : .mute)
        }
    }

    /// A path as rules compare it: `~` expanded, links resolved on this Mac,
    /// no trailing slash. A host's path is compared as written.
    static func normalize(_ path: String, remote: Bool) -> String {
        var text = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remote {
            text = (text as NSString).expandingTildeInPath
            text = resolved(text)
        }
        while text.count > 1, text.hasSuffix("/") { text.removeLast() }
        return text
    }

    private static let resolvedLock = NSLock()
    nonisolated(unsafe) private static var resolvedCache: [String: String] = [:]

    private static func resolved(_ path: String) -> String {
        resolvedLock.lock(); defer { resolvedLock.unlock() }
        if let known = resolvedCache[path] { return known }
        let real = path.withCString { source -> String in
            guard let out = realpath(source, nil) else { return path }
            defer { free(out) }
            return String(cString: out)
        }
        if resolvedCache.count > 512 { resolvedCache.removeAll() }
        resolvedCache[path] = real
        return real
    }

    /// The project a folder belongs to: a worktree counts as its repository.
    static func project(of cwd: String, remote: Bool) -> String {
        let flat = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = flat.lowercased()
        for marker in markers {
            if let at = lower.range(of: marker) {
                let offset = lower.distance(from: lower.startIndex, to: at.lowerBound)
                return normalize(String(flat.prefix(offset)), remote: remote)
            }
        }
        return normalize(flat, remote: remote)
    }

    /// The folder the session's menu mutes or hides: its project, unresolved,
    /// so Settings lists it as the person knows it.
    static func folder(of session: ClaudeSession) -> (path: String, remote: String?) {
        let lower = session.cwd.lowercased()
        var path = session.cwd
        for marker in markers {
            if let at = lower.range(of: marker) {
                path = String(session.cwd.prefix(lower.distance(from: lower.startIndex, to: at.lowerBound)))
                break
            }
        }
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return (path, session.host.remoteAlias)
    }

    /// Two folder entries name the same folder: the same host, and the same
    /// path give or take a trailing slash.
    static func sameFolder(_ entry: [String: String], path: String, remote: String?) -> Bool {
        func flat(_ text: String) -> String {
            var text = text
            while text.count > 1, text.hasSuffix("/") { text.removeLast() }
            return text
        }
        return entry["remote"] == remote && flat(entry["path"] ?? "") == flat(path)
    }

    /// The rule Settings holds on exactly this session's folder, if any.
    static func folderRule(of session: ClaudeSession, _ defaults: UserDefaults = .standard) -> Mode? {
        let target = folder(of: session)
        return storedFolders(defaults).first { sameFolder($0, path: target.path, remote: target.remote) }
            .map { $0["mode"] == "hide" ? .hide : .mute }
    }

    /// Sets the rule on a session's folder, or with nil takes it away.
    static func setFolderRule(of session: ClaudeSession, _ mode: Mode?, _ defaults: UserDefaults = .standard) {
        let target = folder(of: session)
        setFolder(path: target.path, remote: target.remote, mode, defaults)
    }

    static func setFolder(path: String, remote: String?, _ mode: Mode?, _ defaults: UserDefaults = .standard) {
        var folders = storedFolders(defaults)
        let at = folders.firstIndex { sameFolder($0, path: path, remote: remote) }
        switch (at, mode) {
        case (let at?, let mode?): folders[at]["mode"] = mode.rawValue
        case (let at?, nil): folders.remove(at: at)
        case (nil, let mode?):
            var entry = ["path": path, "mode": mode.rawValue]
            if let remote { entry["remote"] = remote }
            folders.append(entry)
        case (nil, nil): return
        }
        saveFolders(folders, defaults)
    }

    private static func contains(_ rule: String, _ project: String) -> Bool {
        project == rule || (rule == "/" && project.hasPrefix("/"))
            || (project.hasPrefix(rule) && project.dropFirst(rule.count).first == "/")
    }

    /// The mode the folder rules give a session in `cwd`; hide wins over mute.
    static func folderMode(_ rules: [Rule], cwd: String, remote: String?) -> Mode? {
        guard !cwd.isEmpty, !rules.isEmpty else { return nil }
        let project = project(of: cwd, remote: remote != nil)
        var found: Mode?
        for rule in rules where rule.remote == remote && contains(rule.path, project) {
            if rule.mode == .hide { return .hide }
            found = .mute
        }
        return found
    }

    // MARK: One session

    /// The sessions the person muted or hid one by one, for as long as the
    /// app runs, by id: a resumed session keeps it.
    struct Marks {
        static let kept = 500
        private(set) var modes: [String: Mode] = [:]
        private var order: [String] = []

        mutating func set(_ id: String, _ mode: Mode?) {
            order.removeAll { $0 == id }
            guard let mode else { modes[id] = nil; return }
            modes[id] = mode
            order.append(id)
            if order.count > Self.kept { modes[order.removeFirst()] = nil }
        }

        func mode(of id: String) -> Mode? { modes[id] }
    }

    /// Hide hands an ask back to the agent's own prompt; Codex's server, an
    /// agent whose server takes the island's answers and an editor's own
    /// panel hold it, so for them hide is mute.
    static func canHandBack(_ session: ClaudeSession) -> Bool {
        !session.codexServer && !session.served && session.editor == nil
    }

    static func state(of session: ClaudeSession, marks: Marks, rules: [Rule]) -> State? {
        let own = marks.mode(of: session.id)
        let folder = folderMode(rules, cwd: session.cwd, remote: session.host.remoteAlias)
        var state: State
        switch (own, folder) {
        case (.hide, _): state = State(mode: .hide, byFolder: false)
        case (_, .hide): state = State(mode: .hide, byFolder: true)
        case (.mute, _): state = State(mode: .mute, byFolder: false)
        case (nil, .mute): state = State(mode: .mute, byFolder: true)
        case (nil, nil): return nil
        }
        if state.mode == .hide, !canHandBack(session) { state.mode = .mute }
        return state
    }

    static func decorate(_ sessions: [ClaudeSession], marks: Marks, rules: [Rule]) -> [ClaudeSession] {
        sessions.map { session in
            var session = session
            session.quiet = state(of: session, marks: marks, rules: rules)
            // A hidden session's asks went back to its terminal: the island
            // offers no answer it couldn't give, even with it shown.
            if session.isHidden {
                session.permission = nil
                session.laterAsks = []
            }
            return session
        }
    }

    // MARK: Quiet hours

    struct Hours: Equatable {
        var on = false
        /// Minutes after midnight.
        var from = 22 * 60
        var to = 8 * 60
        /// The days the period starts, 0 is Sunday.
        var days: Set<Int> = Set(0...6)
        /// A permission ask still plays its sound and opens the island.
        var asksThrough = true
        /// Focus or Do Not Disturb counts as quiet hours too.
        var focus = false

        static func load(_ defaults: UserDefaults = .standard) -> Hours {
            Hours(on: defaults.bool(forKey: DefaultsKey.notchSessionsQuietHours),
                  from: minutes(defaults.string(forKey: DefaultsKey.notchSessionsQuietFrom)) ?? 22 * 60,
                  to: minutes(defaults.string(forKey: DefaultsKey.notchSessionsQuietTo)) ?? 8 * 60,
                  days: Set((defaults.array(forKey: DefaultsKey.notchSessionsQuietDays) as? [Int] ?? Array(0...6))
                    .filter { (0...6).contains($0) }),
                  asksThrough: defaults.object(forKey: DefaultsKey.notchSessionsQuietAsksThrough) as? Bool ?? true,
                  focus: defaults.bool(forKey: DefaultsKey.notchSessionsQuietFocus))
        }

        /// Minutes after midnight of "HH:MM", or nil for anything else.
        static func minutes(_ text: String?) -> Int? {
            let parts = (text ?? "").trimmingCharacters(in: .whitespaces).split(separator: ":")
            guard parts.count == 2, parts[1].count == 2, (1...2).contains(parts[0].count),
                  let hours = Int(parts[0]), let minutes = Int(parts[1]),
                  (0..<24).contains(hours), (0..<60).contains(minutes) else { return nil }
            return hours * 60 + minutes
        }

        static func text(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

        /// Inside the schedule: from–to on the chosen days, across midnight
        /// when `to` is earlier. A day names the day the period starts, and
        /// the wall clock counts, so the night clocks change is as long as it says.
        func scheduled(at now: Date, calendar: Calendar = .current) -> Bool {
            guard on, from != to else { return false }
            let parts = calendar.dateComponents([.hour, .minute, .weekday], from: now)
            let at = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            let today = (parts.weekday ?? 1) - 1
            let yesterday = (today + 6) % 7
            if from < to { return days.contains(today) && at >= from && at < to }
            return (at >= from && days.contains(today)) || (at < to && days.contains(yesterday))
        }

        /// In force now: the schedule says so, or Focus does where asked.
        func active(at now: Date, focusOn: Bool?, calendar: Calendar = .current) -> Bool {
            guard on else { return false }
            return scheduled(at: now, calendar: calendar) || (focus && focusOn == true)
        }

        /// Whether something may make a sound or open the island by itself.
        func allows(_ permission: Bool, at now: Date, focusOn: Bool?, calendar: Calendar = .current) -> Bool {
            guard active(at: now, focusOn: focusOn, calendar: calendar) else { return true }
            return permission && asksThrough
        }
    }

    /// Focus as last read, while quiet hours ask for it. Read off the main
    /// thread now and then: Control Center answers through Accessibility.
    final class FocusReading: @unchecked Sendable {
        static let shared = FocusReading()
        private let lock = NSLock()
        private var value: Bool?
        private var readAt = Date.distantPast
        private var reading = false
        private let queue = DispatchQueue(label: "com.openbar.quiet-focus", qos: .utility)

        /// The last reading, starting a new one when it is older than half a minute.
        func current(_ hours: Hours) -> Bool? {
            guard hours.on, hours.focus else { return nil }
            lock.lock(); defer { lock.unlock() }
            if !reading, Date().timeIntervalSince(readAt) > 30 {
                reading = true
                queue.async { [self] in
                    let on = NotchFocusStatus.isOn()
                    lock.lock(); value = on; readAt = Date(); reading = false; lock.unlock()
                }
            }
            return value
        }
    }

    /// Whether this session may make a sound or open the island by itself now.
    static func mayInterrupt(_ session: ClaudeSession, permission: Bool, now: Date = Date(),
                             hours: Hours = .load()) -> Bool {
        guard session.quiet == nil else { return false }
        return hours.allows(permission, at: now, focusOn: FocusReading.shared.current(hours))
    }

    /// Quiet hours hold reminders back until they end.
    static func holdsReminders(now: Date = Date(), hours: Hours = .load()) -> Bool {
        hours.active(at: now, focusOn: FocusReading.shared.current(hours))
    }
}
