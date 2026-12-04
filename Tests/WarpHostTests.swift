// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

/// Warp on the Mac (#325): which session is Warp's, how its pane is named and
/// told apart, and what the island says when it can't be sure.
enum WarpHostTests {
    static let id = "8d80d8525cbe49e588feea3954b0c156"

    static func environment(_ url: String = "warp://session/\(id)", session: String? = id) -> [String: String] {
        var environment = ["TERM_PROGRAM": "WarpTerminal", "WARP_FOCUS_URL": url]
        environment["WARP_TERMINAL_SESSION_UUID"] = session
        return environment
    }

    static func run(_ suite: TestSuite) {
        let host = ClaudeSessionHosts.classify(bundle: "dev.warp.Warp-Stable", tty: "/dev/ttys033", port: nil,
                                               environment: environment())
        guard case .warp(let pane) = host else {
            suite.expect(false, "a session in a Warp tab is Warp's pane")
            return
        }
        suite.expect(pane.focus.absoluteString == "warp://session/\(id)" && pane.tty == "/dev/ttys033"
                     && pane.bundle == "dev.warp.Warp-Stable", "the pane is named by its focus link and device")
        suite.expect(host.acceptsReplies && ClaudeTyping.takesKeys(host) && host.bundle == "dev.warp.Warp-Stable"
                     && host.displayName == "Warp", "a Warp pane takes replies and keys, and is named after Warp")
        suite.expect(UsageStatsSupport.terminalID(host) == "warp", "counted as Warp")
        suite.expect(ClaudeSessionHosts.hostKeys.isSuperset(of: ["WARP_FOCUS_URL", "WARP_TERMINAL_SESSION_UUID"]),
                     "the pane's variables are read")

        // Warp Preview names its own app and scheme.
        let preview = ClaudeSessionHosts.classify(bundle: "dev.warp.Warp-Preview", tty: "/dev/ttys034", port: nil,
                                                  environment: environment("warppreview://session/\(id)"))
        if case .warp(let pane) = preview {
            suite.expect(pane.bundle == "dev.warp.Warp-Preview" && pane.focus.scheme == "warppreview",
                         "Warp Preview's pane opens in Warp Preview")
        } else {
            suite.expect(false, "Warp Preview's pane opens in Warp Preview")
        }

        // Without the link (a Warp before 2026.05) or a device, Warp is only raised.
        let old = ClaudeSessionHosts.classify(bundle: "dev.warp.Warp-Stable", tty: "/dev/ttys015", port: nil,
                                              environment: ["TERM_PROGRAM": "WarpTerminal"])
        suite.expect(old == .app("dev.warp.Warp-Stable") && !old.acceptsReplies, "an older Warp can only be raised")
        suite.expect(ClaudeSessionHosts.classify(bundle: "dev.warp.Warp-Stable", tty: nil, port: nil, environment: environment())
                     == .app("dev.warp.Warp-Stable"), "without a terminal device Warp is only raised")
        // A multiplexer in Warp stays the inner terminal.
        var tmux = environment()
        tmux["TERM_PROGRAM"] = "tmux"
        tmux["TMUX"] = "/private/tmp/tmux-501/default,4242,0"
        tmux["TMUX_PANE"] = "%3"
        if case .tmux = ClaudeSessionHosts.classify(bundle: "dev.warp.Warp-Stable", tty: "/dev/ttys040", port: nil, environment: tmux) {
            suite.expect(true, "a tmux in Warp is tmux's")
        } else {
            suite.expect(false, "a tmux in Warp is tmux's")
        }

        // Only a plain focus link counts.
        let bad = [
            "http://session/\(id)", "warp://session/\(id)/x", "warp://session/\(id)?x=1", "warp://action/new_tab",
            "warp://session/\(id.uppercased())", "warp://session/\(id.dropLast())", "warp://user@session/\(id)",
            "warp://session/\(id)#x", "javascript://session/\(id)", "",
        ]
        suite.expect(bad.allSatisfy { ClaudeWarp.focusURL($0, session: nil) == nil }, "anything but a plain focus link is refused")
        suite.expect(ClaudeWarp.focusURL("warp://session/\(id)", session: "0" + id.dropFirst()) == nil,
                     "a link naming another pane than the session's id is refused")
        suite.expect(ClaudeWarp.focusURL("warp://session/\(id)", session: id.uppercased()) != nil
                     && ClaudeWarp.focusURL("warpdev://session/\(id)", session: nil) != nil, "Warp's channels are accepted")
        suite.expect(ClaudeWarp.isWarp("dev.warp.Warp-Stable") && ClaudeWarp.isWarp("dev.warp.Warp-Preview")
                     && !ClaudeWarp.isWarp("dev.zed.Zed"), "Warp's app is told by its identifier")

        // The nearest app above the session has to be Warp.
        let parents: [Int32: Int32] = [9: 10, 10: 11, 11: 12, 12: 1, 19: 20, 20: 21, 21: 22, 22: 10]
        let apps: [Int32: (bundle: String, regular: Bool)] = [12: ("dev.warp.Warp-Stable", true), 21: ("com.jetbrains.intellij", true)]
        let above = { (pid: Int32) in ClaudeWarp.app(above: pid, parent: { parents[$0] }, app: { apps[$0] }) }
        suite.expect(above(9) == 12, "a shell in a Warp tab is Warp's")
        suite.expect(above(19) == nil, "an IDE started from a Warp tab keeps Warp's variables but is the nearer app")

        // The window is the focused one bearing the mark, and only when one does.
        let mark = ClaudeAlacritty.newMark()
        suite.expect(ClaudeWarp.match(mark, titles: ["~", mark, "zsh"], focused: 1) == .focused
                     && ClaudeWarp.match(mark, titles: ["~", mark], focused: 0) == .elsewhere
                     && ClaudeWarp.match(mark, titles: ["~", "zsh"], focused: 0) == .none
                     && ClaudeWarp.match(mark, titles: [mark, mark], focused: 0) == .several
                     && ClaudeWarp.match(mark, titles: [mark], focused: nil) == .elsewhere,
                     "the focused window alone bearing the mark counts")
        suite.expect(ClaudeWarp.inForeground(group: 4321, terminalGroup: 4321) == true
                     && ClaudeWarp.inForeground(group: 4321, terminalGroup: 4000) == false
                     && ClaudeWarp.inForeground(group: 0, terminalGroup: 0) == nil
                     && ClaudeWarp.inForeground(group: 4321, terminalGroup: -1) == nil,
                     "a session another program stands in front of in its tab is not typed into")

        // What the island says.
        let text = NotchClaudeSessionStrings.enUS
        suite.expect(text.replyUnavailable(for: .app("dev.warp.Warp-Stable")) == text.replyWarpMultiplexer
                     && text.replyWarpMultiplexer == "Replies reach Warp when the session runs inside tmux or zellij",
                     "an older Warp points to tmux and zellij")
        let several = ClaudeWarp.doubt(.several)
        func says(_ failure: ClaudeReplyFailure) -> String? {
            if case .unsure(let doubt) = failure { return text.unsure(doubt) }
            return nil
        }
        suite.expect(several == .unsure(ClaudeTabDoubt(reason: .several, terminal: "Warp"))
                     && says(several) == "More than one Warp tab looked like this session’s, so nothing was typed"
                     && says(ClaudeWarp.doubt(.taken))?.hasPrefix("Something else runs") == true
                     && says(ClaudeWarp.doubt(.notShown)) == "Couldn’t tell that this session’s Warp tab is in front, so nothing was typed",
                     "a reply that typed nothing says why")
    }
}
