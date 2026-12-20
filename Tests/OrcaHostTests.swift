// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

/// Orca on the Mac (#570): which session is Orca's, how its terminal is
/// named, what Orca's file and answers say.
enum OrcaHostTests {
    static let handle = "term_9f3c2b1a-77d4-4c1e-9a55-0123456789ab"
    static let data = "/Users/x/Library/Application Support/orca"

    static func run(_ suite: TestSuite) {
        let environment = ["TERM_PROGRAM": "Orca", "ORCA_TERMINAL_HANDLE": handle, "TERM": "xterm-256color"]
        let host = ClaudeSessionHosts.classify(bundle: nil, tty: "/dev/ttys040", port: nil, environment: environment)
        guard case .orca(let target) = host else {
            suite.expect(false, "a session in an Orca terminal is Orca's")
            return
        }
        suite.expect(target.handle == handle && target.userData.hasSuffix("/Library/Application Support/orca"),
                     "the terminal is named by its handle, in Orca's default data folder")
        suite.expect(host.acceptsReplies && ClaudeTyping.takesKeys(host) && ClaudeTyping.typesSteps(host)
                     && host.bundle == ClaudeOrca.bundle && host.multiplexer == "Orca",
                     "an Orca terminal takes replies and keys, and its row says Orca")
        suite.expect(UsageStatsSupport.terminalID(host) == "orca" && UsageStatsSupport.appIDs[ClaudeOrca.bundle] == "orca",
                     "counted as Orca")
        suite.expect(ClaudeSessionHosts.hostKeys.isSuperset(of: ["ORCA_TERMINAL_HANDLE", "ORCA_USER_DATA_PATH"]),
                     "the terminal's variables are read")
        suite.expect(FeatureStrings.notchClaudeSessions(.enUS).inMultiplexer("Orca") == "In an Orca pane"
                     && FeatureStrings.notchClaudeSessions(.enUS).inMultiplexer("tmux") == "In a tmux pane", "an Orca pane, a tmux pane")

        var named = environment
        named["ORCA_USER_DATA_PATH"] = "/Users/x/Library/Application Support/orca-dev"
        suite.expect(ClaudeOrcaTerminal(environment: named)?.userData == "/Users/x/Library/Application Support/orca-dev",
                     "a data folder of its own")
        named["ORCA_USER_DATA_PATH"] = "relative"
        suite.expect(ClaudeOrcaTerminal(environment: named, defaultUserData: { data })?.userData == data,
                     "a relative folder is no folder of Orca's")

        // A terminal started from an Orca tab sets its own TERM_PROGRAM.
        var wezterm = environment
        wezterm["TERM_PROGRAM"] = "WezTerm"
        wezterm["WEZTERM_PANE"] = "3"
        if case .orca = ClaudeSessionHosts.classify(bundle: nil, tty: "/dev/ttys041", port: nil, environment: wezterm) {
            suite.expect(false, "WezTerm started from an Orca tab is WezTerm's")
        }
        // A tmux started in an Orca terminal is the inner one.
        var tmux = environment
        tmux["TERM_PROGRAM"] = "tmux"
        tmux["TMUX"] = "/private/tmp/tmux-501/default,4242,0"
        tmux["TMUX_PANE"] = "%3"
        if case .tmux = ClaudeSessionHosts.classify(bundle: nil, tty: "/dev/ttys042", port: nil, environment: tmux) {} else {
            suite.expect(false, "tmux in an Orca terminal is tmux's pane")
        }
        // Orca without a handle is Orca, by its TERM_PROGRAM.
        suite.expect(ClaudeSessionHosts.classify(bundle: nil, tty: "/dev/ttys043", port: nil,
                                                 environment: ["TERM_PROGRAM": "Orca"]) == .app(ClaudeOrca.bundle),
                     "Orca without a handle still opens Orca")
        for bad in ["", "term_", "ab12", "term_a b", "term_a\nb", "term_a;rm"] {
            var environment = environment
            environment["ORCA_TERMINAL_HANDLE"] = bad
            suite.expect(ClaudeOrcaTerminal(environment: environment) == nil, "\(bad.debugDescription) is no handle")
        }

        // Nothing but Orca above the session: its daemon's shell, on one device.
        let parents: [Int32: Int32] = [500: 400, 400: 300, 300: 1, 600: 550, 550: 300, 700: 650, 650: 400]
        let devices: [Int32: Int32] = [500: 7, 400: 7, 600: 7, 550: 7, 700: 9, 650: 9]
        let apps: [Int32: (String, Bool)] = [550: ("com.microsoft.VSCode", true)]
        func holds(_ pid: Int32) -> Bool {
            ClaudeOrca.holds(pid: pid, parent: { parents[$0] }, app: { apps[$0].map { ($0.0, $0.1) } },
                             isServer: { _ in false }, device: { devices[$0] })
        }
        suite.expect(holds(500), "a session in Orca's terminal is Orca's")
        suite.expect(!holds(600), "an editor started from an Orca tab holds its own sessions")
        suite.expect(!holds(700), "a session on another device (GNU screen) is not the tab's")
        suite.expect(!ClaudeOrca.holds(pid: 500, parent: { parents[$0] }, app: { _ in nil },
                                       isServer: { $0 == 400 }, device: { devices[$0] }),
                     "a multiplexer's server between holds the session")

        // Orca's file: its unix socket, token and app.
        let file = """
        {"runtimeId":"r1","pid":4242,"transports":[{"kind":"websocket","endpoint":"ws://127.0.0.1:1"},
        {"kind":"unix","endpoint":"/Users/x/Library/Application Support/orca/o.sock"}],"authToken":"abc","startedAt":1}
        """
        suite.expect(ClaudeOrca.runtime(json: Data(file.utf8))
                     == ClaudeOrca.Runtime(socket: "/Users/x/Library/Application Support/orca/o.sock", token: "abc", pid: 4242),
                     "Orca's file names its socket, token and app")
        suite.expect(ClaudeOrca.runtime(json: Data(#"{"pid":7,"authToken":null,"transports":[{"kind":"unix","endpoint":"/s"}]}"#.utf8)) == nil,
                     "no token, nothing to talk to")
        suite.expect(ClaudeOrca.runtime(json: Data(#"{"pid":7,"authToken":"t","transport":{"kind":"unix","endpoint":"/s"}}"#.utf8))?.socket == "/s",
                     "an older Orca's single transport")

        // Answer lines.
        suite.expect(ClaudeOrca.line(Data(#"{"_keepalive":true}"#.utf8), id: "a") == .keepAlive, "a keep-alive line")
        suite.expect(ClaudeOrca.line(Data(#"{"id":"a","ok":true,"result":{"x":1}}"#.utf8), id: "a") == .done(["x": 1]), "an answer")
        suite.expect(ClaudeOrca.line(Data(#"{"id":"a","ok":false,"error":{"code":"terminal_exited"}}"#.utf8), id: "a") == .refused,
                     "a refusal")
        suite.expect(ClaudeOrca.line(Data(#"{"id":"b","ok":true,"result":{}}"#.utf8), id: "a") == .refused, "another request's answer")
        let runtime = ClaudeOrca.Runtime(socket: "/s", token: "secret", pid: 2)
        if let line = ClaudeOrca.requestLine(runtime, id: "i", method: "terminal.send", params: ["terminal": handle, "text": "hi"]),
           let sent = try? JSONSerialization.jsonObject(with: line.dropLast()) as? [String: Any] {
            suite.expect(line.last == 0x0A && sent["authToken"] as? String == "secret" && sent["method"] as? String == "terminal.send",
                         "a request carries the token, one line")
        } else {
            suite.expect(false, "a request carries the token, one line")
        }
        suite.expect(ClaudeOrca.bracketed("one\ntwo") == "\u{1B}[200~one\ntwo\u{1B}[201~", "a reply is a bracketed paste")

        // Which pane Orca's focused window shows (#210).
        let windows: [String: Any] = ["windows": [
            ["windowKey": "main", "focused": false, "live": true, "view": ["activeWorkspace": ["workspaceKey": "repo::/w/two"]]],
            ["windowKey": "w2", "focused": true, "live": true, "view": ["activeWorkspace": ["workspaceKey": "repo::/w/one"]]],
        ]]
        suite.expect(ClaudeOrca.focusedWorktree(windows) == "repo::/w/one", "the focused window's worktree")
        suite.expect(ClaudeOrca.focusedWorktree(["windows": [[String: Any]]()]) == "", "no window focused")
        func layout(tab: String, leaf: String) -> [String: Any] {
            func terminal(_ handle: String, _ leafID: String, _ tab: String, active: Bool) -> [String: Any] {
                ["type": "terminal", "handle": handle, "tabId": tab, "leafId": leafID, "active": active]
            }
            let tabs: [[String: Any]] = [
                ["tabId": "t1", "activeLeafId": leaf, "panes": ["type": "pane-split", "first": terminal("term_a", "l1", "t1", active: leaf == "l1"),
                                                                "second": terminal("term_b", "l2", "t1", active: leaf == "l2")]],
                ["tabId": "t2", "activeLeafId": "l3", "panes": terminal("term_c", "l3", "t2", active: true)],
            ]
            return ["visualLayouts": [["worktreeId": "repo::/w/one",
                                       "root": ["type": "split", "first": ["type": "group", "activeTabId": tab, "tabs": tabs],
                                                "second": ["type": "group", "tabs": [[String: Any]]()]]]]]
        }
        let listed = layout(tab: "t1", leaf: "l2")
        suite.expect(ClaudeOrca.selected(listed, worktree: "repo::/w/one", handle: "term_b") == true, "the selected pane of the selected tab")
        suite.expect(ClaudeOrca.selected(listed, worktree: "repo::/w/one", handle: "term_a") == false, "the tab's other pane")
        suite.expect(ClaudeOrca.selected(listed, worktree: "repo::/w/one", handle: "term_c") == false, "a tab not selected")
        suite.expect(ClaudeOrca.selected(listed, worktree: "repo::/w/two", handle: "term_b") == nil, "no layout, Orca can't say")
    }
}
