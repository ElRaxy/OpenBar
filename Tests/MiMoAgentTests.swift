// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// MiMo Code and the Xiaomi MiMo app in the Sessions list (#322): what the
/// island's plugin in MiMo sends (OpenCode's events, as MiMo Code is a fork
/// of it), its permissions and questions held for the island, the answers it
/// gets back, the file Install writes into MiMo's plugins folder and Remove
/// takes away, how MiMo is found, and its name.
enum MiMoAgentTests {
    static func run(_ suite: TestSuite) {
        suite.run("mimo: plugin events") { events(suite) }
        suite.run("mimo: permissions and questions") { asks(suite) }
        suite.run("mimo: installer") { installer(suite) }
        suite.run("mimo: presence and names") { names(suite) }
    }

    typealias T = AgentHookSessionTests
    static var now: Date { T.now }
    static let session = "ses_1f0c2a9e4ffeQm3pXr2L7bH1vD"

    static func envelope(_ event: [String: Any]) -> Data {
        var event = event
        event["session"] = session
        event["directory"] = "/Users/someone/code/mimo-demo"
        return T.envelope("mimo", pid: 61322, event)
    }

    static func send(_ tracker: AgentHookSessions, _ event: [String: Any], policy: ClaudeContentPolicy = T.on,
                     at date: Date = now) {
        T.feed(tracker, envelope(event), policy: policy, at: date)
    }

    static func events(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, ["kind": "created"])
        send(tracker, ["kind": "status", "status": "busy"])
        send(tracker, ["kind": "prompt", "text": "run the tests"])
        send(tracker, ["kind": "message", "id": "msg_1", "model": "mimo-v2.6-pro",
                       "tokens": ["input": 1200, "output": 40, "reasoning": 0, "cache": ["read": 0, "write": 0]]])
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed.count == 1 && listed[0].id == "mimo:\(session)" && listed[0].provider == .mimo
                     && listed[0].project == "mimo-demo" && listed[0].pid == 61322 && listed[0].model == "mimo-v2.6-pro"
                     && listed[0].chat.map(\.text) == ["run the tests"] && listed[0].phase.isActive,
                     "a turn lists the session in its folder with its prompt and model: \(listed)")
        send(tracker, ["kind": "tool", "call": "call_1", "tool": "bash", "status": "running", "input": ["command": "npm test"]])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .runningTool && listed[0].currentTool?.name == "Bash"
                     && listed[0].currentTool?.summary == "npm test",
                     "its shell runs as Bash with its command: \(String(describing: listed[0].currentTool))")
        send(tracker, ["kind": "tool", "call": "call_1", "tool": "bash", "status": "completed"])
        send(tracker, ["kind": "tool", "call": "call_2", "tool": "multiedit", "status": "running", "input": ["filePath": "/x/a.ts"]])
        suite.expect(T.snapshot(tracker).sessions[0].currentTool?.name == "Edit", "multiedit reads as Edit")
        send(tracker, ["kind": "tool", "call": "call_2", "tool": "multiedit", "status": "error"])
        send(tracker, ["kind": "reply", "text": "All 12 tests pass."])
        send(tracker, ["kind": "title", "title": "Run the tests"])
        send(tracker, ["kind": "status", "status": "idle"])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .finished && listed[0].lastText == "All 12 tests pass." && listed[0].title == "Run the tests",
                     "the turn's end finishes it with its reply and title: \(listed[0].phase)")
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
        suite.expect(T.snapshot(tracker).sessions.isEmpty, "the session closing takes the row away")
        let listen = T.envelope("mimo", pid: 61322, ["kind": "listen"])
        suite.expect(AgentHookMessage.waits(listen) && AgentHookMessage.decode(listen, now: now, policy: T.on)?.listens == true,
                     "the plugin's listening connection is held for replies")
    }

    static func asks(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, ["kind": "created"])
        send(tracker, ["kind": "status", "status": "busy"])
        let ask = envelope(["kind": "permission", "id": "per_1", "permission": "bash", "permissionContentComplete": true,
                            "patterns": ["rm -rf build"], "always": ["rm *"],
                            "metadata": ["command": "rm -rf build", "commandComplete": true, "commandLength": 12]])
        suite.expect(AgentHookMessage.waits(ask), "a permission is held for the island's answer")
        let decoded = AgentHookMessage.decode(ask, now: now, policy: T.off)
        suite.expect(decoded?.permission?.session == session && decoded?.permission?.request == "per_1",
                     "it names its session and request")
        T.feed(tracker, ask, policy: T.off, at: now)
        var waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.phase == .waitingPermission && waiting.permission?.tool == "Bash"
                     && waiting.permission?.content?.full == "rm -rf build" && waiting.permission?.offersAlways == true
                     && waiting.waitingFor == nil,
                     "the card shows the command and answers here, Always included: \(String(describing: waiting.permission))")
        send(tracker, ["kind": "permissionReplied", "id": "per_1"])
        suite.expect(T.snapshot(tracker).sessions[0].permission == nil, "answered in MiMo first, the card goes")
        let question = envelope(["kind": "ask", "id": "que_1", "questions": [
            ["question": "Which color?", "header": "Color", "multiSelect": false,
             "options": [["label": "Red", "description": "warm"], ["label": "Blue", "description": "cool"]]],
        ]])
        suite.expect(AgentHookMessage.waits(question), "a question is held too")
        T.feed(tracker, question, policy: T.off, at: now)
        waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.permission?.asksQuestions == true && waiting.permission?.questions.first?.question == "Which color?"
                     && waiting.permission?.questions.first?.options.map(\.label) == ["Red", "Blue"]
                     && waiting.permission?.questions.first?.header == "Color",
                     "its question shows with its options: \(String(describing: waiting.permission?.questions))")
        func reply(_ decision: ClaudeHookMessage.Decision, _ questions: [ClaudeQuestion] = []) -> String? {
            AgentMiMo.reply(decision, questions: questions).map { String(decoding: $0, as: UTF8.self) }
        }
        let asked = waiting.permission?.questions ?? []
        suite.expect(reply(.allow) == #"{"reply":"once"}"# && reply(.allowAlways) == #"{"reply":"always"}"#
                     && reply(.deny) == #"{"reply":"reject"}"#,
                     "a permission gets once, always or reject, as OpenCode's")
        suite.expect(reply(.answer(["Which color?": ["Blue"]]), asked) == #"{"answers":{"Which color?":["Blue"]}}"#
                     && reply(.answer(["Something else?": ["Blue"]]), asked) == nil
                     && reply(.deny, asked) == #"{"reply":"reject"}"# && reply(.allow, asked) == nil,
                     "a question gets the picked labels by question, or reject; never an allow")
        send(tracker, ["kind": "permissionReplied", "id": "que_1"])
        suite.expect(T.snapshot(tracker).sessions[0].permission == nil, "a question answered in MiMo first goes too")
        suite.expect(ClaudeSessionProvider.mimo.answersPermissions && ClaudeSessionProvider.mimo.pluginWaitsForAnswers
                     && ClaudeSessionProvider.mimo.pluginAsksQuestions
                     && ClaudeSessionProvider.mimo.reportsThroughPlugin && ClaudeSessionProvider.mimo.takesRepliesDirectly,
                     "answered and replied to through its plugin")
        let other = T.envelope("mimo", pid: 1, ["kind": "status", "status": "busy", "session": "s2"])
        suite.expect(!AgentHookMessage.waits(other), "only what waits for an answer is held")
        let opencode = T.envelope("opencode", pid: 1, ["kind": "ask", "id": "q", "session": "s3",
                                                      "questions": [["question": "Q?", "options": [["label": "A"]]]]])
        suite.expect(!AgentHookMessage.waits(opencode), "OpenCode's plugin holds no question")
    }

    static func installer(_ suite: TestSuite) {
        let root = FileManager.default.temporaryDirectory.appending(path: "ob-mimo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appending(path: "home")
        let bundle = "com.openbar.test", socket = "/tmp/ob.sock"
        suite.expect(AgentMiMo.folder(home: home, environment: [:]).path.hasSuffix("home/.config/mimocode")
                     && AgentMiMo.folder(home: home, environment: ["XDG_CONFIG_HOME": "/x/cfg"]).path == "/x/cfg/mimocode"
                     && AgentMiMo.folder(home: home, environment: ["MIMOCODE_HOME": "/x/mimo", "XDG_CONFIG_HOME": "/x/cfg"]).path
                        == "/x/mimo/config"
                     && AgentMiMo.folder(home: home, environment: ["MIMOCODE_HOME": "relative"]).path.hasSuffix("home/.config/mimocode"),
                     "MiMo's config is $MIMOCODE_HOME/config, else $XDG_CONFIG_HOME/mimocode, else ~/.config/mimocode")
        let env = ["MIMOCODE_HOME": root.appending(path: "mh").path]
        let folder = AgentMiMo.folder(home: home, environment: env)
        let plugin = AgentMiMo.plugin(folder: folder, bundle: bundle)
        suite.expect(plugin.path == folder.path + "/plugins/\(AgentHookInstaller.ownName(bundle)).js",
                     "the plugin is a file of the island's own in its plugins folder")
        func state() -> AgentHookInstaller.State {
            AgentHookInstaller.state(.mimo, home: home, socket: socket, bundle: bundle, folder: folder)
        }
        suite.expect(state() == .missing, "nothing before Install")
        let mine = folder.appending(path: "plugins/mine.js")
        try? FileManager.default.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("export const Mine = async () => ({})\n".utf8).write(to: mine)
        do { try AgentHookInstaller.install(.mimo, home: home, socket: socket, bundle: bundle, folder: folder) } catch {
            suite.expect(false, "install failed: \(error)")
        }
        suite.expect(state() == .installed, "installed after Install")
        let code = (try? String(contentsOf: plugin, encoding: .utf8)) ?? ""
        suite.expect(code.contains(#"const SOCKET = "/tmp/ob.sock""#) && code.contains(AgentHookInstaller.marker(bundle: bundle))
                     && !code.contains("__OPENBAR") && code.contains(#"openbar: "mimo""#) && !code.contains(#"openbar: "opencode""#)
                     && code.contains("\"question.asked\"") && code.contains("/question/{requestID}/reply")
                     && code.contains("promptAsync") && !code.contains("console."),
                     "the plugin carries the socket, the island's marker and MiMo's name, and never prints")
        suite.expect(AgentHookInstaller.state(.mimo, home: home, socket: "/tmp/other.sock", bundle: bundle, folder: folder) == .outdated,
                     "another socket makes it outdated")
        do { try AgentHookInstaller.remove(.mimo, home: home, bundle: bundle, folder: folder) } catch {
            suite.expect(false, "remove failed: \(error)")
        }
        suite.expect(state() == .missing && !FileManager.default.fileExists(atPath: plugin.path)
                     && FileManager.default.fileExists(atPath: mine.path),
                     "Remove takes the plugin away and leaves the person's own")
        try? Data("export const X = 1\n".utf8).write(to: plugin)
        suite.expect((try? AgentHookInstaller.install(.mimo, home: home, socket: socket, bundle: bundle, folder: folder)) == nil
                     && (try? String(contentsOf: plugin, encoding: .utf8)) == "export const X = 1\n",
                     "a file of that name that isn't the island's is left alone")
        suite.expect(AgentHookInstaller.hookFile(.mimo, home: home, bundle: bundle)?.wholeFile == true
                     && AgentHookInstaller.foldersByHand.contains(.mimo),
                     "the Hooks page shows the plugin as a file of the island's own, and takes another config folder")
        suite.expect(AgentMiMo.file(socket: socket, bundle: bundle) != AgentHookInstaller.opencodeFile(socket: socket, bundle: bundle),
                     "MiMo's plugin is its own, not OpenCode's")
    }

    static func names(_ suite: TestSuite) {
        let home = URL(fileURLWithPath: "/Users/someone")
        let own = "/Users/someone/.mimocode/bin/mimo"
        suite.expect(AgentHookInstaller.isPresent(.mimo, home: home, path: nil, isExecutable: { $0 == own }, exists: { _ in false })
                     && AgentHookInstaller.isPresent(.mimo, home: home, path: nil, isExecutable: { _ in false },
                                                     exists: { $0 == "/Applications/Xiaomi MiMo AI.app" })
                     && AgentHookInstaller.isPresent(.mimo, home: home, path: nil, isExecutable: { _ in false },
                                                     exists: { $0 == "/Users/someone/Applications/Xiaomi MiMo.app" })
                     && !AgentHookInstaller.isPresent(.mimo, home: home, path: "/usr/bin",
                                                      isExecutable: { $0 == "/usr/bin/mimo" }, exists: { _ in false })
                     && AgentHookInstaller.isPresent(.mimo, home: home, path: "/usr/bin",
                                                     isExecutable: { $0 == "/usr/bin/mimo" },
                                                     exists: { $0 == "/Users/someone/.config/mimocode" })
                     && !AgentHookInstaller.isPresent(.mimo, home: home, path: nil, isExecutable: { _ in false }, exists: { _ in false }),
                     "found by MiMo's own mimo, by the Xiaomi MiMo app, or by a mimo beside MiMo's config; another mimo is not it")
        suite.expect(AgentCLI.locate(.mimo, path: "/usr/bin", home: home,
                                     isExecutable: { $0 == "/usr/bin/mimo" || $0 == own }) == own,
                     "MiMo's own mimo is started before another of that name")
        suite.expect(AgentMiMo.isMiMo("/opt/homebrew/Cellar/mimo-code/0.1.18/bin/mimo", home: home)
                     && AgentMiMo.isMiMo("/usr/local/lib/node_modules/@mimo-ai/cli/bin/mimo", home: home)
                     && !AgentMiMo.isMiMo("/usr/local/lib/node_modules/mimo/bin/mimo", home: home),
                     "Homebrew's and npm's MiMo Code are known by where they live")
        suite.expect(ClaudeSessionProvider.mimo.displayName == "MiMo Code" && ClaudeSessionProvider.mimo.shortName == "MiMo"
                     && ClaudeSessionProvider.hookAgents.contains(.mimo)
                     && ClaudeSessionProvider.installedAgents.contains(.mimo)
                     && AgentCLI.command(.mimo) == "mimo" && AgentCLI.startsWithPrompt(.mimo)
                     && AgentCLI.startArguments(.mimo, prompt: "go") == ["--prompt", "go"]
                     && ClaudeSessionProvider.mimo.character == .mimo && ClaudeSessionProvider.mimo.agent == nil
                     && AgentHookTools.name(.mimo, "bash") == "Bash" && AgentHookTools.name(.mimo, "apply_patch") == "Edit"
                     && AgentHookTools.name(.mimo, "question") == "AskUserQuestion"
                     && AgentHookTools.name(.mimo, "plan_exit") == "ExitPlanMode",
                     "named, listed, started from New session with its prompt, drawn as itself, its tools named as Claude Code's")
        suite.expect(NotchClaudeSessionsSupport.agentKey(.mimo) == DefaultsKey.notchSessionsAgentMiMo,
                     "it has its own switch")
        let text = FeatureStrings.notchClaudeSessions(.enUS)
        suite.expect(text.agentHint(.mimo).contains("~/.config/mimocode/plugins") && text.agentHint(.mimo).contains("restart")
                     && text.answerIn(.mimo) == "Answer this one in MiMo Code.",
                     "Settings says where its plugin goes and that MiMo needs a restart, and a card names it")
        suite.expect(NotchHookAgentMarkPaths.mark(.mimo) != nil, "it has its mark")
    }
}
