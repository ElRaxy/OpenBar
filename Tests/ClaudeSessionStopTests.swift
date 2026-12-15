// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Stop and Compact from the island (#309): when each may go.
enum ClaudeSessionStopTests {
    static func run(_ suite: TestSuite) {
        suite.run("stop goes only to a working claude turn") { stop(suite) }
        suite.run("escape alone, never with a return") { escape(suite) }
        suite.run("a prompt put back by a stop is cleared row by row") { restored(suite) }
        suite.run("compact goes only to a session that is not working") { compact(suite) }
        suite.run("compact command and stopped by you") { command(suite) }
    }

    static func session(_ phase: ClaudeSessionPhase, host: ClaudeSessionHost = .tmux(ClaudeTmuxPane(tmux: "/tmp/t,42,0", pane: "%1")!),
                        provider: ClaudeSessionProvider = .claude) -> ClaudeSession {
        var session = ClaudeSession(id: "s1", pid: 4242, cwd: "/x/app", project: "app", name: "app",
                                    host: host, phase: phase,
                                    phaseSince: Date(timeIntervalSinceReferenceDate: 0), turnStarted: nil,
                                    timeline: [], subagents: [], tokens: AgentTokens(), cost: 0, hooked: true)
        session.provider = provider
        return session
    }

    static func stop(_ suite: TestSuite) {
        for phase in [ClaudeSessionPhase.generating, .runningTool] {
            suite.expect(ClaudeSessionStop.refusal(session(phase), asking: false, takesEscape: true) == nil, "\(phase) stops")
        }
        suite.expect(ClaudeSessionStop.refusal(session(.generating), asking: false, takesEscape: false) == .unreachable,
                     "a terminal that takes no Escape: no button")
        for phase in [ClaudeSessionPhase.waitingPermission, .waitingInput] {
            suite.expect(ClaudeSessionStop.refusal(session(phase), asking: false, takesEscape: true) == .waiting,
                         "Escape would answer the dialog, which is Deny's job")
        }
        suite.expect(ClaudeSessionStop.refusal(session(.runningTool), asking: true, takesEscape: true) == .waiting,
                     "a held ask the snapshot has not caught up with yet")
        var waitingFor = session(.generating)
        waitingFor.waitingFor = "a question"
        suite.expect(ClaudeSessionStop.refusal(waitingFor, asking: false, takesEscape: true) == .waiting, "a question waits")
        for phase in [ClaudeSessionPhase.idle, .finished, .limited, .background] {
            suite.expect(ClaudeSessionStop.refusal(session(phase), asking: false, takesEscape: true) == .idle, "\(phase) has no turn")
        }
        suite.expect(ClaudeSessionStop.refusal(session(.generating, provider: .codex), asking: false, takesEscape: true) == .unreachable,
                     "Codex is not stopped by Escape yet")
        var gone = session(.generating)
        gone.pid = 0
        suite.expect(ClaudeSessionStop.refusal(gone, asking: false, takesEscape: true) == .unreachable, "no process")
        suite.expect(ClaudeSessionStop.refusal(session(.generating, host: .remote(alias: "box", tmux: true)), asking: false,
                                               takesEscape: true) == .unreachable, "a host's session")
    }

    static func escape(_ suite: TestSuite) {
        suite.expect(!ClaudeSessionStop.takesEscape(.terminal(tty: "/dev/ttys001")),
                     "Terminal sends a return with every do script: Escape and a return break the line")
        suite.expect(ClaudeSessionStop.takesEscape(.iterm(tty: "/dev/ttys001")), "iTerm2 writes Escape alone")
        suite.expect(ClaudeSessionStop.takesEscape(.tmux(ClaudeTmuxPane(tmux: "/tmp/t,42,0", pane: "%1")!)), "tmux")
        suite.expect(!ClaudeSessionStop.takesEscape(.ghostty(tty: "/dev/ttys001")), "Ghostty takes no keys")
        suite.expect(!ClaudeSessionStop.takesEscape(.unknown), "unknown")
    }

    static func restored(_ suite: TestSuite) {
        let rows = { (prompt: String) in ClaudeSessionStop.clearRestored(prompt).count }
        suite.expect(ClaudeSessionStop.clearRestored("Run the tests").allSatisfy { $0 == .clearRow }, "Ctrl-U alone")
        suite.expect(rows("Run the tests") == 3, "a short prompt: its row and two to spare")
        suite.expect(rows("Run the whole suite\nthen the linter\nand the build") == 7,
                     "a row a line, and a press for each line break")
        suite.expect(rows("fix a\nfix b\nfix c\nfix d") == 9, "four lines: four rows, three breaks, two to spare")
        suite.expect(rows(String(repeating: "a", count: 41)) == 5, "a long line counts its rows 20 wide")
        suite.expect(rows("one\n\ntwo") == 7, "an empty line is a row too")
        suite.expect(rows("") == 40, "words not read: 40 rows")
        suite.expect(rows(String(repeating: "word ", count: 2000)) == 400, "never more than 400 presses")
        suite.expect(ClaudeKey.clearRow.bytes == "\u{15}" && ClaudeKey.clearRow.multiplexerName == "C-u"
                     && ClaudeKey.clearRow.zellijName == "Ctrl u" && ClaudeKey.clearRow.kittyName == "ctrl+u"
                     && ClaudeKey.clearRow.appleScript == "(character id 21)", "Ctrl-U in each terminal's words")
        suite.expect(ClaudeAlacritty.key(.clearRow) == .clearRow, "Alacritty and Warp press Ctrl-U with Control held")

        let rests = ClaudeSessionStop.rests
        suite.expect(rests(true, true, .idle) == true && rests(true, true, .shell) == true, "at rest: the input is free")
        suite.expect(rests(true, true, .busy) == nil, "still busy: wait")
        suite.expect(rests(false, false, nil) == nil, "a record not read, as one caught mid-rewrite: wait")
        suite.expect(rests(true, true, .waiting) == false, "a dialog opened: never into it")
        suite.expect(rests(true, false, .idle) == false, "another session in its place: nothing")
        suite.expect(rests(true, true, nil) == false, "a status not known: nothing")
        suite.expect(ClaudeSessionStop.interrupted("{\"type\":\"user\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"[Request interrupted by user]\"}]}}"),
                     "an interrupt line after the stop: the prompt didn't go back")
        suite.expect(!ClaudeSessionStop.interrupted("{\"type\":\"last-prompt\"}"), "nothing written of it: it did")
    }

    static func compact(_ suite: TestSuite) {
        for phase in [ClaudeSessionPhase.idle, .finished] {
            suite.expect(ClaudeSessionStop.compactRefusal(session(phase), asking: false) == nil, "\(phase) compacts")
        }
        suite.expect(ClaudeSessionStop.compactRefusal(session(.generating), asking: false) == .working, "working")
        suite.expect(ClaudeSessionStop.compactRefusal(session(.background), asking: false) == .working,
                     "work goes on behind the turn")
        suite.expect(ClaudeSessionStop.compactRefusal(session(.waitingInput), asking: false) == .unreachable,
                     "a session that waits takes no typed reply")
        suite.expect(ClaudeSessionStop.compactRefusal(session(.idle), asking: true) == .waiting, "a held ask")
        suite.expect(ClaudeSessionStop.compactRefusal(session(.idle, host: .unknown), asking: false) == .unreachable,
                     "nowhere to type it")
        suite.expect(ClaudeSessionStop.compactRefusal(session(.idle, host: .terminal(tty: "/dev/ttys001")), asking: false) == nil,
                     "Terminal takes a typed reply, so Compact too")
        suite.expect(ClaudeSessionStop.compactRefusal(session(.idle, provider: .codex), asking: false) == .unreachable, "Codex")
    }

    static func command(_ suite: TestSuite) {
        suite.expect(ClaudeSessionStop.command("") == "/compact", "no note")
        suite.expect(ClaudeSessionStop.command("  keep\n the   API notes ") == "/compact keep the API notes", "one line")
        suite.expect(ClaudeSessionStop.command(String(repeating: "a", count: 1200)).count == "/compact ".count + 1000, "capped")
        let at = Date(timeIntervalSinceReferenceDate: 100)
        var idle = session(.idle)
        idle.turnStarted = at.addingTimeInterval(-30)
        suite.expect(ClaudeSessionStop.stillStopped(["s1": at], in: [idle]) == ["s1": at], "kept until the next turn")
        idle.turnStarted = at.addingTimeInterval(20)
        suite.expect(ClaudeSessionStop.stillStopped(["s1": at], in: [idle]).isEmpty, "a new turn clears it")
        suite.expect(ClaudeSessionStop.stillStopped(["s1": at], in: []).isEmpty, "a session that left")
    }
}
