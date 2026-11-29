// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

/// Alacritty on the Mac (#326): which session is Alacritty's, how its window
/// is told apart, and what a reply types.
enum AlacrittyHostTests {
    final class Fake: ClaudeAlacrittyTypist {
        var log: [String] = []
        /// The step after which the window loses the keyboard.
        var loseAfter: Int?

        func paste(_ text: String) -> Bool { log.append("paste \(text)"); return true }
        func press(_ key: ClaudeAlacritty.Key) -> Bool { log.append("press \(key)"); return true }
        func wait(_ seconds: Double) { log.append("wait \(seconds)") }
        func inFront() -> Bool { loseAfter.map { log.count < $0 } ?? true }
    }

    static func run(_ suite: TestSuite) {
        let host = ClaudeSessionHosts.classify(bundle: "org.alacritty", tty: "/dev/ttys021", port: nil,
                                               environment: ["TERM": "alacritty"])
        suite.expect(host == .alacritty(tty: "/dev/ttys021") && host.acceptsReplies && host.bundle == "org.alacritty"
                     && ClaudeTyping.takesKeys(host) && host.displayName == "Alacritty",
                     "a session in Alacritty takes replies and keys, and is named after it")
        suite.expect(ClaudeSessionHosts.classify(bundle: "org.alacritty", tty: nil, port: nil, environment: ["TERM": "alacritty"])
                     == .app("org.alacritty"), "without a terminal device Alacritty is only raised")
        suite.expect(ClaudeSessionHosts.hostKeys.contains("ALACRITTY_WINDOW_ID"), "the window variable is read")
        suite.expect(UsageStatsSupport.terminalID(host) == "alacritty", "counted as Alacritty")

        // The nearest app above the session decides.
        let names: [Int32: String] = [10: "zsh", 11: "alacritty", 20: "zsh", 21: "Code Helper", 22: "Electron", 23: "zsh", 24: "alacritty"]
        let parents: [Int32: Int32] = [9: 10, 10: 11, 11: 1, 19: 20, 20: 21, 21: 22, 22: 23, 23: 24, 24: 1]
        let app = { (pid: Int32) in
            ClaudeAlacritty.app(above: pid, parent: { parents[$0] }, name: { names[$0] }, isApp: { $0 == 22 })
        }
        suite.expect(app(9) == 11, "a shell in Alacritty is Alacritty's")
        suite.expect(app(19) == nil, "an editor started from Alacritty keeps its variable but is the nearer app")
        suite.expect(ClaudeAlacritty.isAlacritty("Alacritty") && !ClaudeAlacritty.isAlacritty("alacritty-msg")
                     && !ClaudeAlacritty.isAlacritty(nil), "the process is told by its name")

        // The window is the one bearing the mark, and only when one does.
        let mark = ClaudeAlacritty.newMark()
        suite.expect(mark.hasPrefix("openbar-") && mark != ClaudeAlacritty.newMark(), "each look uses a new mark")
        suite.expect(ClaudeAlacritty.window(marked: mark, titles: ["zsh", mark, "~/code"]) == 1
                     && ClaudeAlacritty.window(marked: mark, titles: ["zsh", "~/code"]) == nil
                     && ClaudeAlacritty.window(marked: mark, titles: [mark, mark]) == nil,
                     "one window bearing the mark, else none")
        suite.expect(ClaudeAlacritty.markSequence("m") == "\u{1B}[22t\u{1B}]2;m\u{07}" && ClaudeAlacritty.restoreSequence == "\u{1B}[23t",
                     "the title is saved on Alacritty's stack, then given back")

        // A reply pastes, then presses Return, and stops when the window loses the keyboard.
        let fake = Fake()
        suite.expect(ClaudeAlacritty.play(ClaudeTyping.steps("run the tests"), typist: fake)
                     && fake.log == ["paste run the tests", "wait 0.08", "press enter"], "a reply pastes then presses Return")
        let lost = Fake()
        lost.loseAfter = 1
        suite.expect(!ClaudeAlacritty.play(ClaudeTyping.steps("run the tests"), typist: lost) && lost.log == ["paste run the tests"],
                     "the Return never goes to another window")
        let images = Fake()
        suite.expect(ClaudeAlacritty.play(ClaudeTyping.steps("look", images: ["/tmp/a.png"]), typist: images)
                     && images.log.first == "paste /tmp/a.png" && images.log.last == "press enter",
                     "an image is pasted as its path before the text")
        let keys = Fake()
        suite.expect(ClaudeAlacritty.play([.keys([.down, .digit(2), .letter("n"), .escape]), .interrupt], typist: keys)
                     && keys.log == ["press down", "press text(\"2\")", "press text(\"n\")", "press escape", "press interrupt"],
                     "keys are pressed one by one")
    }
}
