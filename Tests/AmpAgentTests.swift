// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Amp in the Sessions list (#312): what the island's plugin in Amp sends
/// (fields as Amp's plugin API gives them), the wait Amp's own approvals
/// show as, the plugin file Install writes and Remove takes out, how Amp is
/// found, and its name.
enum AmpAgentTests {
    static func run(_ suite: TestSuite) {
        suite.run("amp: plugin events") { events(suite) }
        suite.run("amp: waiting in Amp") { waiting(suite) }
        suite.run("amp: installer") { installer(suite) }
        suite.run("amp: presence and names") { names(suite) }
    }

    typealias T = AgentHookSessionTests
    static var now: Date { T.now }
    static let thread = "T-019a7c1e-5b0d-7d3a-9f1e-2c4b8a6d0e11"

    static func envelope(_ event: [String: Any]) -> Data {
        var event = event
        event["session"] = thread
        event["directory"] = "/Users/someone/code/amp-demo"
        return T.envelope("amp", pid: 48210, event)
    }

    static func send(_ tracker: AgentHookSessions, _ event: [String: Any], policy: ClaudeContentPolicy = T.on,
                     at date: Date = now) {
        T.feed(tracker, envelope(event), policy: policy, at: date)
    }

    static func events(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, ["kind": "created"])
        send(tracker, ["kind": "prompt", "text": "list the files here"])
        send(tracker, ["kind": "status", "status": "busy"])
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed.count == 1 && listed[0].id == "amp:\(thread)" && listed[0].provider == .amp
                     && listed[0].project == "amp-demo" && listed[0].pid == 48210
                     && listed[0].chat.map(\.text) == ["list the files here"] && listed[0].phase.isActive,
                     "a turn lists the thread in its folder with its prompt: \(listed)")
        send(tracker, ["kind": "tool", "call": "toolu_1", "tool": "Bash", "status": "running", "input": ["command": "ls -la"]])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .runningTool && listed[0].currentTool?.name == "Bash"
                     && listed[0].currentTool?.summary == "ls -la",
                     "its shell runs as Bash with its command: \(String(describing: listed[0].currentTool))")
        send(tracker, ["kind": "tool", "call": "toolu_1", "tool": "Bash", "status": "completed"])
        send(tracker, ["kind": "tool", "call": "toolu_2", "tool": "edit_file", "status": "running", "input": ["path": "/x/README.md"]])
        suite.expect(T.snapshot(tracker).sessions[0].currentTool?.name == "Edit", "edit_file reads as Edit")
        send(tracker, ["kind": "tool", "call": "toolu_2", "tool": "edit_file", "status": "error"])
        send(tracker, ["kind": "message", "id": "\(thread):3", "model": "claude-opus-5-5",
                       "tokens": ["input": 1200, "output": 80, "cache": ["read": 900, "write": 300]]])
        send(tracker, ["kind": "reply", "text": "README.md and src/."])
        send(tracker, ["kind": "status", "status": "idle"])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .finished && listed[0].lastText == "README.md and src/."
                     && listed[0].model == "claude-opus-5-5",
                     "the turn's end finishes it with its reply and model: \(listed[0].phase)")
        send(tracker, ["kind": "title", "title": "List the files"])
        suite.expect(T.snapshot(tracker).sessions[0].title == "List the files", "Amp's title names the thread")
        let hidden = AgentHookSessions()
        send(hidden, ["kind": "created"], policy: T.off)
        send(hidden, ["kind": "prompt", "text": "secret plan"], policy: T.off)
        send(hidden, ["kind": "reply", "text": "secret answer"], policy: T.off)
        send(hidden, ["kind": "title", "title": "Secret title"], policy: T.off)
        let quiet = T.snapshot(hidden, previews: false).sessions.first
        suite.expect(quiet?.chat.isEmpty == true && quiet?.lastText == nil && quiet?.title != "Secret title",
                     "without previews neither the prompt, the reply nor the title is kept")
        send(tracker, ["kind": "error"])
        suite.expect(!T.snapshot(tracker).sessions[0].phase.isActive, "a failed turn ends it")
        send(tracker, ["kind": "deleted"])
        suite.expect(T.snapshot(tracker).sessions.isEmpty, "Amp quitting, or the thread left behind, takes the row away")
        let listen = T.envelope("amp", pid: 48210, ["kind": "listen"])
        suite.expect(AgentHookMessage.waits(listen)
                     && AgentHookMessage.decode(listen, now: now, policy: T.on)?.listens == true,
                     "the plugin's listening connection is held for replies")
        suite.expect(AgentHookMessage.opencodePrompt(session: thread, text: "and the tests?")
                     == Data(#"{"prompt":{"session":"\#(thread)","text":"and the tests?"}}"#.utf8),
                     "a reply goes to the plugin with its thread")
    }

    static func waiting(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, ["kind": "created"])
        send(tracker, ["kind": "status", "status": "busy"])
        send(tracker, ["kind": "question"])
        let waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.phase.isWaiting && waiting.permission == nil,
                     "an approval Amp asks for shows as a wait, with no card to answer: \(waiting.phase)")
        send(tracker, ["kind": "permissionReplied"])
        send(tracker, ["kind": "status", "status": "busy"])
        suite.expect(!T.snapshot(tracker).sessions[0].phase.isWaiting, "answered in Amp, the wait goes")
        let ask = envelope(["kind": "permission", "id": "x", "permission": "Bash", "metadata": ["command": "rm -rf build"]])
        suite.expect(!AgentHookMessage.waits(ask), "the plugin never holds a tool for the island")
        suite.expect(!ClaudeSessionProvider.amp.answersPermissions && !ClaudeSessionProvider.amp.pluginWaitsForAnswers
                     && ClaudeSessionProvider.amp.reportsThroughPlugin && ClaudeSessionProvider.amp.takesRepliesDirectly,
                     "Amp's approvals are answered in Amp; replies go through its plugin")
    }

    static func installer(_ suite: TestSuite) {
        let root = FileManager.default.temporaryDirectory.appending(path: "ob-amp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appending(path: "home")
        let bundle = "com.openbar.test", socket = "/tmp/ob.sock"
        let plugin = AgentAmp.plugin(home: home, bundle: bundle, environment: [:])
        suite.expect(plugin.path.hasSuffix("home/.config/amp/plugins/openbar-com.openbar.test.js")
                     && AgentAmp.folder(home: home, environment: ["XDG_CONFIG_HOME": "/x"]).path == "/x/amp"
                     && AgentAmp.folder(home: home, environment: ["XDG_CONFIG_HOME": ""]).path.hasSuffix("home/.config/amp"),
                     "its plugin goes where Amp loads system plugins: \(plugin.path)")
        let mine = AgentAmp.folder(home: home, environment: [:]).appending(path: "plugins/mine.ts")
        try? FileManager.default.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("export default function (amp) {}\n".utf8).write(to: mine)
        let settings = AgentAmp.folder(home: home, environment: [:]).appending(path: "settings.json")
        try? Data(#"{"amp.permissions":[{"tool":"Bash","matches":{"cmd":"*rm*"},"action":"ask"}]}"#.utf8).write(to: settings)
        func state() -> AgentHookInstaller.State {
            AgentHookInstaller.state(.amp, home: home, socket: socket, bundle: bundle)
        }
        suite.expect(state() == .missing, "nothing before Install")
        do { try AgentHookInstaller.install(.amp, home: home, socket: socket, bundle: bundle) } catch {
            suite.expect(false, "install failed: \(error)")
        }
        suite.expect(state() == .installed, "installed after Install")
        let code = (try? String(contentsOf: plugin, encoding: .utf8)) ?? ""
        suite.expect(code.contains(#"const SOCKET = "/tmp/ob.sock""#) && code.contains(AgentHookInstaller.marker(bundle: bundle))
                     && !code.contains("__OPENBAR") && code.contains("export default function openbarIsland(amp)")
                     && code.contains("appendUserMessage") && !code.contains("console.")
                     && code.contains("amp.configuration") && code.contains("rule.action === \"ask\""),
                     "the plugin carries the socket and the island's marker, and never prints")
        suite.expect(AgentHookInstaller.state(.amp, home: home, socket: "/tmp/other.sock", bundle: bundle) == .outdated,
                     "another socket makes it outdated")
        do { try AgentHookInstaller.remove(.amp, home: home, bundle: bundle) } catch {
            suite.expect(false, "remove failed: \(error)")
        }
        suite.expect(state() == .missing && !FileManager.default.fileExists(atPath: plugin.path)
                     && FileManager.default.fileExists(atPath: mine.path)
                     && (try? String(contentsOf: settings, encoding: .utf8))?.contains("amp.permissions") == true,
                     "Remove takes the island's plugin out; the person's plugins and settings stay")
        try? Data("export default function (amp) {}\n".utf8).write(to: plugin)
        suite.expect((try? AgentHookInstaller.install(.amp, home: home, socket: socket, bundle: bundle)) == nil
                     && (try? String(contentsOf: plugin, encoding: .utf8)) == "export default function (amp) {}\n",
                     "a file of that name that isn't the island's is left alone")
        suite.expect(AgentHookInstaller.hookFile(.amp, home: home, bundle: bundle)?.wholeFile == true,
                     "the Hooks page shows the plugin as a file of the island's own")
    }

    static func names(_ suite: TestSuite) {
        let home = URL(fileURLWithPath: "/Users/someone")
        let installed: (String) -> Bool = { $0 == "/Users/someone/.amp/bin/amp" }
        suite.expect(AgentHookInstaller.isPresent(.amp, home: home, path: nil, isExecutable: installed,
                                                  exists: { $0 == "/Users/someone/.cache/amp" })
                     && !AgentHookInstaller.isPresent(.amp, home: home, path: nil, isExecutable: installed, exists: { _ in false })
                     && !AgentHookInstaller.isPresent(.amp, home: home, path: nil, isExecutable: { _ in false },
                                                      exists: { _ in true }),
                     "found by its command where its installer puts it, once Amp ran")
        suite.expect(ClaudeSessionProvider.amp.displayName == "Amp" && ClaudeSessionProvider.hookAgents.last == .amp
                     && ClaudeSessionProvider.installedAgents.contains(.amp)
                     && AgentCLI.command(.amp) == "amp" && !AgentCLI.startsWithPrompt(.amp)
                     && AgentCLI.startArguments(.amp, prompt: "go").isEmpty
                     && ClaudeSessionProvider.amp.character == .amp && ClaudeSessionProvider.amp.agent == nil
                     && AgentHookTools.name(.amp, "shell_command") == "Bash" && AgentHookTools.name(.amp, "Bash") == "Bash"
                     && AgentHookTools.name(.amp, "create_file") == "Write" && AgentHookTools.name(.amp, "apply_patch") == "Edit"
                     && AgentHookTools.name(.amp, "Read") == "Read" && AgentHookTools.name(.amp, "read_web_page") == "WebFetch",
                     "named, listed last, started in its terminal UI, drawn as itself, its tools named as Claude Code's")
        suite.expect(NotchClaudeSessionsSupport.agentKey(.amp) == DefaultsKey.notchSessionsAgentAmp,
                     "it has its own switch")
        let text = FeatureStrings.notchClaudeSessions(.enUS)
        suite.expect(text.agentHint(.amp).contains("~/.config/amp/plugins"), "Settings says where its plugin goes")
    }
}
