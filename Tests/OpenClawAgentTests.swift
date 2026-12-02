// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// OpenClaw in the Sessions list (#316): what the island's plugin in its
/// gateway sends (fields as OpenClaw 2026.11.13 gave them), the approval it
/// holds open for the island, the plugin folder and config entry Install
/// writes and Remove takes out, how its terminal UI is found, and its name.
enum OpenClawAgentTests {
    static func run(_ suite: TestSuite) {
        suite.run("openclaw: plugin events") { events(suite) }
        suite.run("openclaw: approvals") { approvals(suite) }
        suite.run("openclaw: installer") { installer(suite) }
        suite.run("openclaw: terminal and names") { names(suite) }
    }

    typealias T = AgentHookSessionTests
    static var now: Date { T.now }
    static let session = "agent:main:tuitest"

    static func envelope(_ event: [String: Any]) -> Data {
        var event = event
        event["session"] = session
        event["directory"] = "/Users/someone/.openclaw/workspace"
        return T.envelope("openclaw", pid: 91962, event)
    }

    static func send(_ tracker: AgentHookSessions, _ event: [String: Any], policy: ClaudeContentPolicy = T.on,
                     at date: Date = now) {
        T.feed(tracker, envelope(event), policy: policy, at: date)
    }

    static func events(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, ["kind": "created"])
        send(tracker, ["kind": "model", "model": "mock-coder"])
        send(tracker, ["kind": "status", "status": "busy"])
        send(tracker, ["kind": "prompt", "text": "tool touch hello.txt"])
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed.count == 1 && listed[0].id == "openclaw:\(session)" && listed[0].provider == .openclaw
                     && listed[0].project == "workspace" && listed[0].model == "mock-coder"
                     && listed[0].chat.map(\.text) == ["tool touch hello.txt"],
                     "a turn lists the session in its workspace with its model and prompt: \(listed)")
        send(tracker, ["kind": "tool", "call": "c1", "tool": "exec", "status": "running", "input": ["command": "touch hello.txt"]])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .runningTool && listed[0].currentTool?.name == "Bash",
                     "its exec tool reads as Bash")
        send(tracker, ["kind": "tool", "call": "c1", "tool": "exec", "status": "completed"])
        send(tracker, ["kind": "reply", "text": "Done."])
        send(tracker, ["kind": "status", "status": "idle"])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .finished && listed[0].lastText == "Done.", "the turn's end finishes it with its reply")
        let hidden = AgentHookSessions()
        send(hidden, ["kind": "created"], policy: T.off)
        send(hidden, ["kind": "prompt", "text": "secret plan"], policy: T.off)
        send(hidden, ["kind": "reply", "text": "secret answer"], policy: T.off)
        suite.expect(T.snapshot(hidden, previews: false).sessions.first?.chat.isEmpty == true,
                     "without previews neither the prompt nor the reply is kept")
        send(tracker, ["kind": "error"])
        suite.expect(!T.snapshot(tracker).sessions[0].phase.isActive,
                     "a failed turn ends it")
        send(tracker, ["kind": "deleted"])
        suite.expect(T.snapshot(tracker).sessions.isEmpty, "the session's end or the gateway's stop takes the row away")
        let listen = T.envelope("openclaw", pid: 91962, ["kind": "listen"])
        suite.expect(AgentHookMessage.waits(listen)
                     && AgentHookMessage.decode(listen, now: now, policy: T.on)?.listens == true,
                     "the plugin's listening connection is held for replies")
    }

    static func approvals(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, ["kind": "created"])
        send(tracker, ["kind": "status", "status": "busy"])
        let ask = envelope(["kind": "permission", "id": "97dfc74a", "permission": "exec", "permissionContentComplete": true,
                            "patterns": [String](),
                            "metadata": ["command": "touch /tmp/approved.txt", "commandComplete": true, "commandLength": 23],
                            "always": ["*"]])
        suite.expect(AgentHookMessage.waits(ask), "an approval waits for the island's answer")
        let decoded = AgentHookMessage.decode(ask, now: now, policy: T.off)
        suite.expect(decoded?.permission?.session == session && decoded?.permission?.request == "97dfc74a",
                     "it names its session and approval id")
        T.feed(tracker, ask, policy: T.off)
        let asked = T.snapshot(tracker, previews: false).sessions[0]
        suite.expect(asked.phase == .waitingPermission && asked.permission?.tool == "Bash"
                     && asked.permission?.detail == "touch /tmp/approved.txt" && asked.permission?.offersAlways == true
                     && asked.permission?.content?.complete == true,
                     "the island shows the whole command with Always: \(String(describing: asked.permission))")
        suite.expect(AgentHookMessage.opencodeReply(.allow) == Data(#"{"reply":"once"}"#.utf8)
                     && AgentHookMessage.opencodeReply(.allowAlways) == Data(#"{"reply":"always"}"#.utf8)
                     && AgentHookMessage.opencodeReply(.deny) == Data(#"{"reply":"reject"}"#.utf8),
                     "the plugin takes once, always and reject, as OpenCode's")
        send(tracker, ["kind": "permissionReplied", "id": "97dfc74a"])
        suite.expect(T.snapshot(tracker).sessions[0].permission == nil, "answered elsewhere, the card goes")
        let plugin = envelope(["kind": "permission", "id": "plugin:1", "permission": "browser", "permissionContentComplete": true,
                               "permissionDetailLength": 11, "patterns": ["Open a page"], "metadata": [String: Any](),
                               "always": [String]()])
        T.feed(tracker, plugin, policy: T.off)
        let other = T.snapshot(tracker, previews: false).sessions[0].permission
        suite.expect(other?.offersAlways == false && other?.detail == "Open a page",
                     "a plugin's approval that allows no Always offers none")
        suite.expect(ClaudeSessionProvider.openclaw.answersPermissions && ClaudeSessionProvider.openclaw.pluginWaitsForAnswers
                     && ClaudeSessionProvider.openclaw.reportsThroughPlugin && ClaudeSessionProvider.openclaw.takesRepliesDirectly,
                     "answered and replied to through its plugin")
    }

    static func installer(_ suite: TestSuite) {
        let root = FileManager.default.temporaryDirectory.appending(path: "ob-openclaw-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appending(path: "home")
        let folder = AgentOpenClaw.folder(home: home, environment: [:])
        let config = AgentOpenClaw.config(home: home, environment: [:])
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let mine = #"{"gateway":{"port":18789},"plugins":{"entries":{"codex":{"config":{"x":1}}}}}"#
        try? Data(mine.utf8).write(to: config)
        let bundle = "com.openbar.test", socket = "/tmp/ob.sock"
        suite.expect(folder.path.hasSuffix("home/.openclaw") && config.lastPathComponent == "openclaw.json"
                     && AgentOpenClaw.folder(home: home, environment: ["OPENCLAW_STATE_DIR": "/s"]).path == "/s"
                     && AgentOpenClaw.folder(home: home, environment: ["OPENCLAW_HOME": "/h"]).path == "/h/.openclaw"
                     && AgentOpenClaw.folder(home: home, environment: ["OPENCLAW_PROFILE": "work"]).path.hasSuffix(".openclaw-work")
                     && AgentOpenClaw.config(home: home, environment: ["OPENCLAW_CONFIG_PATH": "/c.json"]).path == "/c.json",
                     "its folders, as OpenClaw finds them")
        func state() -> AgentHookInstaller.State? {
            try? AgentOpenClaw.state(folder: folder, config: config, socket: socket, bundle: bundle)
        }
        suite.expect(state() == .missing, "nothing before Install")
        do { try AgentOpenClaw.install(folder: folder, config: config, socket: socket, bundle: bundle) } catch {
            suite.expect(false, "install failed: \(error)")
        }
        suite.expect(state() == .installed, "installed after Install")
        let code = (try? String(contentsOf: AgentOpenClaw.entry(folder: folder, bundle: bundle), encoding: .utf8)) ?? ""
        suite.expect(code.contains(#"const SOCKET = "/tmp/ob.sock""#) && code.contains("id: \"openbar-com.openbar.test\"")
                     && code.contains(AgentHookInstaller.marker(bundle: bundle)) && !code.contains("__OPENBAR"),
                     "the plugin carries the socket, its id and the island's marker")
        let settings = (try? ClaudeHookInstaller.read(config)) ?? [:]
        let entries = (settings["plugins"] as? [String: Any])?["entries"] as? [String: Any] ?? [:]
        suite.expect(AgentOpenClaw.configHolds(settings, bundle: bundle) && entries["codex"] != nil
                     && (settings["gateway"] as? [String: Any])?["port"] as? Int == 18789,
                     "the config gets the entry next to the person's own")
        let backups = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        suite.expect(backups.contains { $0.hasPrefix("openclaw.json.openbar-") }, "a copy of the config is kept first: \(backups)")
        suite.expect((try? AgentOpenClaw.state(folder: folder, config: config, socket: "/tmp/other.sock", bundle: bundle)) == .outdated,
                     "another socket makes it outdated")
        do { try AgentOpenClaw.remove(folder: folder, config: config, bundle: bundle) } catch {
            suite.expect(false, "remove failed: \(error)")
        }
        let after = (try? ClaudeHookInstaller.read(config)) ?? [:]
        let left = (after["plugins"] as? [String: Any])?["entries"] as? [String: Any] ?? [:]
        suite.expect(state() == .missing && !FileManager.default.fileExists(atPath: AgentOpenClaw.plugin(folder: folder, bundle: bundle).path)
                     && left.keys.sorted() == ["codex"],
                     "Remove takes the folder and the entry out, the person's entries stay")
        let allowed = AgentOpenClaw.configInstalling(["plugins": ["allow": ["memory-core"]]], bundle: bundle)
        suite.expect(((allowed["plugins"] as? [String: Any])?["allow"] as? [String]) == ["memory-core", "openbar-com.openbar.test"]
                     && ((AgentOpenClaw.configRemoving(allowed, bundle: bundle)["plugins"] as? [String: Any])?["allow"] as? [String]) == ["memory-core"],
                     "a plugins.allow list the person keeps takes the plugin's id, and gives it back")
        try? Data("// mine\n{}".utf8).write(to: config)
        suite.expect((try? AgentOpenClaw.install(folder: folder, config: config, socket: socket, bundle: bundle)) == nil,
                     "a config with comments is left to the person")
    }

    static func names(_ suite: TestSuite) {
        var bytes = [UInt8](repeating: 0, count: 4)
        bytes[0] = 3
        bytes += Array("/usr/local/bin/node".utf8) + [0, 0, 0] + Array("openclaw   ".utf8) + [0, 0, 0, 0]
        suite.expect(AgentOpenClaw.firstArgument(bytes) == "openclaw", "the title Node wrote over its arguments is read")
        suite.expect(AgentOpenClaw.terminal(among: [42]) == 42 && AgentOpenClaw.terminal(among: [42, 43]) == nil
                     && AgentOpenClaw.terminal(among: []) == nil,
                     "the only terminal UI shows the gateway's sessions; with several none is guessed")
        let parents: [Int32: Int32] = [8508: 2660, 8296: 8508, 2660: 196]
        suite.expect(AgentOpenClaw.firstOfChains([8296, 2660, 8508], parent: { parents[$0] }) == [2660],
                     "a terminal UI that started itself again counts once")
        let home = URL(fileURLWithPath: "/Users/someone")
        suite.expect(AgentHookInstaller.isPresent(.openclaw, home: home, path: nil, isExecutable: { _ in false },
                                                  exists: { $0.hasSuffix(".openclaw/openclaw.json") })
                     && !AgentHookInstaller.isPresent(.openclaw, home: home, path: nil, isExecutable: { _ in false }, exists: { _ in false }),
                     "found by its command or the config its setup makes")
        suite.expect(ClaudeSessionProvider.openclaw.displayName == "OpenClaw" && ClaudeSessionProvider.installedAgents.last == .openclaw
                     && ClaudeSessionProvider.installedAgents.contains(.openclaw)
                     && AgentCLI.command(.openclaw) == "openclaw" && AgentCLI.startArguments(.openclaw, prompt: nil) == ["tui"]
                     && AgentCLI.startArguments(.openclaw, prompt: "go") == ["tui", "--message", "go"]
                     && ClaudeSessionProvider.openclaw.character == .openclaw
                     && AgentHookTools.name(.openclaw, "exec") == "Bash",
                     "named, listed last, started in its terminal UI, drawn as itself")
        let text = FeatureStrings.notchClaudeSessions(.enUS)
        suite.expect(text.agentHint(.openclaw).contains("~/.openclaw/extensions"), "Settings says where its plugin goes")
    }
}
