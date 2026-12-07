// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

import Foundation

/// Mute or hide a session or a folder, and quiet hours (#310).
enum SessionQuietTests {
    static func run(_ suite: TestSuite) {
        suite.run("folder rules cover subfolders, worktrees and links") { folders(suite) }
        suite.run("a remote folder is that host's only") { remote(suite) }
        suite.run("own marks, folder rules, and hide wins") { states(suite) }
        suite.run("hide is mute where nothing can be handed back") { handBack(suite) }
        suite.run("hidden and muted sessions in the counts") { counts(suite) }
        suite.run("quiet hours across midnight and by day") { hours(suite) }
        suite.run("quiet hours let permission asks through") { asks(suite) }
        suite.run("folder rules in the settings") { stored(suite) }
    }

    static func session(_ id: String = "s1", cwd: String = "/x/app", phase: ClaudeSessionPhase = .waitingPermission,
                        host: ClaudeSessionHost = .unknown) -> ClaudeSession {
        ClaudeSession(id: id, pid: 4242, cwd: cwd, project: "app", name: "app", host: host, phase: phase,
                      phaseSince: Date(timeIntervalSinceReferenceDate: 0), turnStarted: nil,
                      timeline: [], subagents: [], tokens: AgentTokens(), cost: 0, hooked: true)
    }

    static func rule(_ path: String, _ mode: SessionQuiet.Mode = .mute, remote: String? = nil) -> SessionQuiet.Rule {
        SessionQuiet.Rule(path: SessionQuiet.normalize(path, remote: remote != nil), remote: remote, mode: mode)
    }

    static func folders(_ suite: TestSuite) {
        let rules = [rule("/x/app")]
        suite.expect(SessionQuiet.folderMode(rules, cwd: "/x/app", remote: nil) == .mute, "the folder itself")
        suite.expect(SessionQuiet.folderMode(rules, cwd: "/x/app/", remote: nil) == .mute, "a trailing slash")
        suite.expect(SessionQuiet.folderMode(rules, cwd: "/x/app/web/src", remote: nil) == .mute, "a subfolder")
        suite.expect(SessionQuiet.folderMode(rules, cwd: "/x/app-two", remote: nil) == nil, "a sibling is not covered")
        suite.expect(SessionQuiet.folderMode(rules, cwd: "/x", remote: nil) == nil, "a parent is not covered")
        suite.expect(SessionQuiet.folderMode(rules, cwd: "", remote: nil) == nil, "no folder")
        for marker in SessionQuiet.markers {
            suite.expect(SessionQuiet.folderMode([rule("/x/app")], cwd: "/x/app\(marker)feature", remote: nil) == .mute,
                         "\(marker) counts as its repository")
        }
        // A worktree of another repo inside the muted folder's parent stays out.
        suite.expect(SessionQuiet.folderMode(rules, cwd: "/x/other/.claude/worktrees/app", remote: nil) == nil,
                     "another repository's worktree")
        suite.expect(SessionQuiet.folderMode([rule("/")], cwd: "/anything", remote: nil) == .mute, "the root covers all")

        // A link and the real folder are the same folder.
        let base = FileManager.default.temporaryDirectory.appending(path: "quiet-\(UUID().uuidString)")
        let real = base.appending(path: "real")
        let link = base.appending(path: "link")
        try? FileManager.default.createDirectory(at: real.appending(path: "sub"), withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        defer { try? FileManager.default.removeItem(at: base) }
        suite.expect(SessionQuiet.folderMode([rule(link.path)], cwd: real.appending(path: "sub").path, remote: nil) == .mute,
                     "a rule on a link covers the real folder")
        suite.expect(SessionQuiet.folderMode([rule(real.path)], cwd: link.appending(path: "sub").path, remote: nil) == .mute,
                     "a session in a link is in the real folder")
    }

    static func remote(_ suite: TestSuite) {
        let rules = [rule("/home/me/work", remote: "box")]
        suite.expect(SessionQuiet.folderMode(rules, cwd: "/home/me/work/api", remote: "box") == .mute, "on its host")
        suite.expect(SessionQuiet.folderMode(rules, cwd: "/home/me/work/api", remote: "other") == nil, "another host")
        suite.expect(SessionQuiet.folderMode(rules, cwd: "/home/me/work/api", remote: nil) == nil, "this Mac")
        suite.expect(SessionQuiet.folderMode([rule("/home/me/work")], cwd: "/home/me/work", remote: "box") == nil,
                     "a rule on this Mac leaves hosts alone")
    }

    static func states(_ suite: TestSuite) {
        var marks = SessionQuiet.Marks()
        let plain = session()
        suite.expect(SessionQuiet.state(of: plain, marks: marks, rules: []) == nil, "nothing holds")
        marks.set("s1", .mute)
        suite.expect(SessionQuiet.state(of: plain, marks: marks, rules: []) == .init(mode: .mute, byFolder: false), "own mute")
        suite.expect(SessionQuiet.state(of: plain, marks: marks, rules: [rule("/x", .hide)]) == .init(mode: .hide, byFolder: true),
                     "a hidden folder wins over an own mute")
        marks.set("s1", .hide)
        suite.expect(SessionQuiet.state(of: plain, marks: marks, rules: [rule("/x")]) == .init(mode: .hide, byFolder: false),
                     "an own hide wins over a muted folder")
        marks.set("s1", nil)
        suite.expect(SessionQuiet.state(of: plain, marks: marks, rules: [rule("/x")]) == .init(mode: .mute, byFolder: true),
                     "unmuted, the folder still holds")
        suite.expect(SessionQuiet.state(of: plain, marks: marks, rules: []) == nil, "unmuted and no rule")
        // Marks are kept for so many sessions at most, the oldest dropped first.
        var many = SessionQuiet.Marks()
        for i in 0...SessionQuiet.Marks.kept { many.set("m\(i)", .mute) }
        suite.expect(many.mode(of: "m0") == nil && many.mode(of: "m\(SessionQuiet.Marks.kept)") == .mute, "bounded marks")
        let decorated = SessionQuiet.decorate([plain, session("s2", cwd: "/y")], marks: marks, rules: [rule("/x")])
        suite.expect(decorated.map(\.quiet) == [.init(mode: .mute, byFolder: true), nil], "decorate marks each")
        var asking = session()
        asking.permission = ClaudePermission(requestID: "r1", tool: "Bash", summary: "npm test", offersAlways: false,
                                             since: Date(timeIntervalSinceReferenceDate: 0))
        marks.set("s1", .hide)
        let hidden = SessionQuiet.decorate([asking], marks: marks, rules: [])[0]
        suite.expect(hidden.permission == nil && hidden.phase == .waitingPermission,
                     "a hidden session still waits, with no ask the island could answer")
        marks.set("s1", .mute)
        suite.expect(SessionQuiet.decorate([asking], marks: marks, rules: [])[0].permission != nil, "a muted one keeps its ask")
    }

    static func handBack(_ suite: TestSuite) {
        var marks = SessionQuiet.Marks()
        marks.set("s1", .hide)
        var codex = session()
        codex.provider = .codex
        suite.expect(SessionQuiet.state(of: codex, marks: marks, rules: [])?.mode == .mute, "Codex's server holds its asks")
        codex.via = "codex-2"
        suite.expect(SessionQuiet.state(of: codex, marks: marks, rules: [])?.mode == .hide, "Codex through hooks hands back")
        var served = session()
        served.served = true
        suite.expect(SessionQuiet.state(of: served, marks: marks, rules: [])?.mode == .mute, "a served session")
        var editor = session()
        editor.editor = "VS Code"
        suite.expect(SessionQuiet.state(of: editor, marks: marks, rules: [])?.mode == .mute, "an editor's panel")
    }

    static func counts(_ suite: TestSuite) {
        var muted = session("a")
        muted.quiet = .init(mode: .mute, byFolder: false)
        var hidden = session("b", phase: .generating)
        hidden.quiet = .init(mode: .hide, byFolder: true)
        let counts = ClaudeSessionCounts([muted, hidden, session("c"), session("d", phase: .generating)])
        suite.expect(counts.waiting == 1, "a muted ask isn't counted as waiting: \(counts.waiting)")
        suite.expect(counts.working == 1, "a hidden session isn't counted: \(counts.working)")
    }

    static func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }

    /// 2026-11-27 is a Friday.
    static func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar().date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    static func hours(_ suite: TestSuite) {
        let cal = calendar()
        var night = SessionQuiet.Hours(on: true, from: 22 * 60, to: 8 * 60, days: [5])  // Fridays
        suite.expect(night.scheduled(at: at(27, 23), calendar: cal), "Friday 23:00")
        suite.expect(night.scheduled(at: at(28, 7, 59), calendar: cal), "Saturday 07:59 runs on from Friday")
        suite.expect(!night.scheduled(at: at(28, 8), calendar: cal), "the end is out")
        suite.expect(!night.scheduled(at: at(27, 7), calendar: cal), "Friday morning belongs to Thursday")
        suite.expect(!night.scheduled(at: at(28, 23), calendar: cal), "Saturday night is off")
        suite.expect(night.scheduled(at: at(27, 22), calendar: cal), "the start is in")
        night.on = false
        suite.expect(!night.scheduled(at: at(27, 23), calendar: cal), "off")
        let day = SessionQuiet.Hours(on: true, from: 9 * 60, to: 17 * 60, days: Set(0...6))
        suite.expect(day.scheduled(at: at(27, 12), calendar: cal) && !day.scheduled(at: at(27, 17), calendar: cal),
                     "a daytime period")
        let empty = SessionQuiet.Hours(on: true, from: 9 * 60, to: 9 * 60, days: Set(0...6))
        suite.expect(!empty.scheduled(at: at(27, 9), calendar: cal), "from equal to to is no period")
        // The night the clocks go back (2026-10-25 in Warsaw) is as long as the clock says.
        let october = cal.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 2, minute: 30))!
        suite.expect(SessionQuiet.Hours(on: true, from: 22 * 60, to: 8 * 60, days: [6]).scheduled(at: october, calendar: cal),
                     "the DST night")
        suite.expect(SessionQuiet.Hours.minutes("22:00") == 1320 && SessionQuiet.Hours.minutes("7:05") == 425,
                     "times read")
        for bad in ["24:00", "12:60", "x", "", "1:2", "12:345"] {
            suite.expect(SessionQuiet.Hours.minutes(bad) == nil, "\(bad) is no time")
        }
        suite.expect(SessionQuiet.Hours.text(425) == "07:05", "times written")
        let focus = SessionQuiet.Hours(on: true, from: 1, to: 2, days: [], focus: true)
        suite.expect(focus.active(at: at(27, 12), focusOn: true, calendar: cal), "Focus counts where asked")
        suite.expect(!focus.active(at: at(27, 12), focusOn: nil, calendar: cal), "an unknown Focus doesn't")
        var noFocus = focus
        noFocus.focus = false
        suite.expect(!noFocus.active(at: at(27, 12), focusOn: true, calendar: cal), "Focus not asked for")
    }

    static func asks(_ suite: TestSuite) {
        let cal = calendar()
        var hours = SessionQuiet.Hours(on: true, from: 22 * 60, to: 8 * 60, days: Set(0...6))
        suite.expect(hours.allows(true, at: at(27, 23), focusOn: nil, calendar: cal), "an ask goes through")
        suite.expect(!hours.allows(false, at: at(27, 23), focusOn: nil, calendar: cal), "a finished turn stays quiet")
        hours.asksThrough = false
        suite.expect(!hours.allows(true, at: at(27, 23), focusOn: nil, calendar: cal), "asks held too")
        suite.expect(hours.allows(false, at: at(27, 12), focusOn: nil, calendar: cal), "outside the hours")
        var muted = session()
        muted.quiet = .init(mode: .mute, byFolder: false)
        suite.expect(!SessionQuiet.mayInterrupt(muted, permission: true, hours: SessionQuiet.Hours()),
                     "a muted session never interrupts")
        suite.expect(SessionQuiet.mayInterrupt(session(), permission: false, hours: SessionQuiet.Hours()),
                     "with nothing quiet, everything may")
    }

    static func stored(_ suite: TestSuite) {
        let defaults = UserDefaults(suiteName: "com.openbar.tests.quiet-\(UUID().uuidString)")!
        var app = session(cwd: "/x/app/.claude/worktrees/feature")
        suite.expect(SessionQuiet.folder(of: app).path == "/x/app", "a worktree's folder is its repository")
        SessionQuiet.setFolderRule(of: app, .mute, defaults)
        suite.expect(SessionQuiet.folderRule(of: app, defaults) == .mute, "muted")
        SessionQuiet.setFolderRule(of: app, .hide, defaults)
        suite.expect(SessionQuiet.storedFolders(defaults).count == 1, "changed in place, not added twice")
        suite.expect(SessionQuiet.rules(defaults).first?.mode == .hide, "hidden")
        app = session(cwd: "/x/app", host: .remote(alias: "box", tmux: false))
        suite.expect(SessionQuiet.folderRule(of: app, defaults) == nil, "the same path on a host is another folder")
        SessionQuiet.setFolderRule(of: app, .mute, defaults)
        suite.expect(SessionQuiet.storedFolders(defaults).count == 2 && SessionQuiet.rules(defaults).last?.remote == "box",
                     "the host's folder kept apart")
        SessionQuiet.setFolderRule(of: session(cwd: "/x/app/"), nil, defaults)
        suite.expect(SessionQuiet.storedFolders(defaults).count == 1, "removed, trailing slash or not")
        defaults.set([["path": "  "], ["mode": "hide"], "junk", ["path": "/ok", "mode": "weird"]],
                     forKey: DefaultsKey.notchSessionsQuietFolders)
        suite.expect(SessionQuiet.rules(defaults) == [SessionQuiet.Rule(path: SessionQuiet.normalize("/ok", remote: false),
                                                                       remote: nil, mode: .mute)],
                     "junk is skipped, an unknown mode mutes")
    }
}
