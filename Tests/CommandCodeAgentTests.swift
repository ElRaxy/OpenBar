// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Command Code in the Sessions list (#324): what the island's mod in
/// Command Code sends (fields as Command Code's mod events give them), its
/// approvals and questions held for the island and let go to its dialog, the
/// answers it gets back, the mod Install writes to `~/.commandcode/mods` and
/// Remove takes away, how Command Code is found and started, and its name.
enum CommandCodeAgentTests {
    static func run(_ suite: TestSuite) {
        suite.run("commandcode: mod events") { events(suite) }
        suite.run("commandcode: approvals and questions") { asks(suite) }
        suite.run("commandcode: installer") { installer(suite) }
        suite.run("commandcode: presence and names") { names(suite) }
    }

    typealias T = AgentHookSessionTests
    static var now: Date { T.now }
    static let session = "0812683e-dadb-4e5d-8f07-c156fb42f24c"
    static let id = "commandcode:\(session)"

    static func envelope(_ event: [String: Any]) -> Data {
        var event = event
        event["session"] = session
        event["directory"] = "/Users/someone/code/cc-demo"
        return T.envelope("commandcode", pid: 96905, event)
    }

    static func send(_ tracker: AgentHookSessions, _ event: [String: Any], policy: ClaudeContentPolicy = T.on,
                     at date: Date = now) {
        T.feed(tracker, envelope(event), policy: policy, at: date)
    }

    static func events(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, ["kind": "created"])
        send(tracker, ["kind": "model", "model": "mock/mock-model"])
        send(tracker, ["kind": "prompt", "text": "run the tests"])
        send(tracker, ["kind": "status", "status": "busy"])
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed.count == 1 && listed[0].id == id && listed[0].provider == .commandcode
                     && listed[0].project == "cc-demo" && listed[0].pid == 96905 && listed[0].model == "mock/mock-model"
                     && listed[0].chat.map(\.text) == ["run the tests"] && listed[0].phase.isActive,
                     "a turn lists the session in its folder with its prompt and model: \(listed)")
        send(tracker, ["kind": "tool", "call": "call_1", "tool": "shell_command", "status": "running",
                       "input": ["command": "npm test"]])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .runningTool && listed[0].currentTool?.name == "Bash"
                     && listed[0].currentTool?.summary == "npm test",
                     "its shell runs as Bash with its command: \(String(describing: listed[0].currentTool))")
        send(tracker, ["kind": "tool", "call": "call_1", "tool": "shell_command", "status": "completed"])
        send(tracker, ["kind": "tool", "call": "call_2", "tool": "edit_file", "status": "running",
                       "input": ["file_path": "/x/a.ts"]])
        suite.expect(T.snapshot(tracker).sessions[0].currentTool?.name == "Edit", "edit_file reads as Edit")
        send(tracker, ["kind": "tool", "call": "call_2", "tool": "edit_file", "status": "error"])
        send(tracker, ["kind": "reply", "text": "All 12 tests pass."])
        send(tracker, ["kind": "title", "title": "Run the tests"])
        send(tracker, ["kind": "status", "status": "idle"])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .finished && listed[0].lastText == "All 12 tests pass." && listed[0].title == "Run the tests",
                     "the run's end finishes it with its reply and title: \(listed[0].phase)")
        let hidden = AgentHookSessions()
        send(hidden, ["kind": "created"], policy: T.off)
        send(hidden, ["kind": "prompt", "text": "secret plan"], policy: T.off)
        send(hidden, ["kind": "reply", "text": "secret answer"], policy: T.off)
        send(hidden, ["kind": "title", "title": "Secret title"], policy: T.off)
        let quiet = T.snapshot(hidden, previews: false).sessions.first
        suite.expect(quiet?.chat.isEmpty == true && quiet?.lastText == nil && quiet?.title != "Secret title",
                     "without previews neither the prompt, the reply nor the title is kept")
        send(tracker, ["kind": "error"])
        suite.expect(!T.snapshot(tracker).sessions[0].phase.isActive, "a failed run ends it")
        send(tracker, ["kind": "deleted"])
        suite.expect(T.snapshot(tracker).sessions.isEmpty, "Command Code quitting takes the row away")
        let listen = T.envelope("commandcode", pid: 96905, ["kind": "listen"])
        suite.expect(AgentHookMessage.waits(listen) && AgentHookMessage.decode(listen, now: now, policy: T.on)?.listens == true,
                     "the mod's listening connection is held for replies")
    }

    static func asks(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, ["kind": "created"])
        send(tracker, ["kind": "status", "status": "busy"])
        let ask = envelope(["kind": "permission", "id": "cc-1", "permission": "shell_command", "permissionContentComplete": true,
                            "patterns": [], "always": [],
                            "metadata": ["command": "rm -rf build", "commandComplete": true, "commandLength": 12, "reason": ""]])
        suite.expect(AgentHookMessage.waits(ask), "an approval is held for the island's answer")
        let decoded = AgentHookMessage.decode(ask, now: now, policy: T.off)
        suite.expect(decoded?.permission?.session == session && decoded?.permission?.request == "cc-1",
                     "it names its session and request")
        T.feed(tracker, ask, policy: T.off, at: now)
        var waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.phase == .waitingPermission && waiting.permission?.tool == "Bash"
                     && waiting.permission?.content?.full == "rm -rf build" && waiting.permission?.content?.complete == true
                     && waiting.permission?.offersAlways == false
                     && waiting.waitingFor == nil,
                     "the card shows the command and answers here, with no Always: \(String(describing: waiting.permission))")
        // Let go by Open: Command Code asks in its own dialog, which the card points to.
        tracker.moveToDialog(id, request: "cc-1")
        waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.permission == nil && waiting.waitingFor == CodexSessionState.answerInTerminal
                     && waiting.phase == .waitingPermission,
                     "a request let go is answered in Command Code: \(String(describing: waiting.waitingFor))")
        send(tracker, ["kind": "permissionReplied", "id": "cc-1"])
        suite.expect(T.snapshot(tracker).sessions[0].waitingFor == nil, "answered there, the wait goes")

        let write = envelope(["kind": "permission", "id": "cc-2", "permission": "write_file", "permissionContentComplete": true,
                              "permissionDetailLength": 9, "patterns": ["notes.txt"], "metadata": [:], "always": [],
                              "input": ["file_path": "notes.txt", "content": "hello from the mock\n"]])
        T.feed(tracker, write, policy: T.off, at: now)
        waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.permission?.tool == "Write" && waiting.permission?.content?.full == "notes.txt"
                     && waiting.permission?.diffs.first?.path == "notes.txt"
                     && waiting.permission?.diffs.first?.change == .add,
                     "a new file's write shows its path and the file it adds: \(String(describing: waiting.permission?.diffs))")
        send(tracker, ["kind": "permissionReplied", "id": "cc-2"])
        let edit = envelope(["kind": "permission", "id": "cc-3", "permission": "edit_file", "permissionContentComplete": true,
                             "permissionDetailLength": 9, "patterns": ["/nowhere/a.ts"], "metadata": [:], "always": [],
                             "input": ["file_path": "/nowhere/a.ts", "old_string": "let a = 1", "new_string": "let a = 2"]])
        T.feed(tracker, edit, policy: T.off, at: now)
        suite.expect(T.snapshot(tracker).sessions[0].permission?.diffs.isEmpty == false,
                     "an edit shows its change")
        send(tracker, ["kind": "permissionReplied", "id": "cc-3"])

        let question = envelope(["kind": "ask", "id": "cc-4", "questions": [
            ["question": "Which color?", "header": "Color", "multiSelect": false,
             "options": [["label": "Red", "description": "warm"], ["label": "Blue", "description": "cool"]]],
        ]])
        suite.expect(AgentHookMessage.waits(question), "a question is held too")
        T.feed(tracker, question, policy: T.off, at: now)
        waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.permission?.asksQuestions == true && waiting.permission?.questions.first?.question == "Which color?"
                     && waiting.permission?.questions.first?.options.map(\.label) == ["Red", "Blue"],
                     "its question shows with its options: \(String(describing: waiting.permission?.questions))")
        func reply(_ decision: ClaudeHookMessage.Decision, _ questions: [ClaudeQuestion] = []) -> String? {
            AgentCommandCode.reply(decision, questions: questions).map { String(decoding: $0, as: UTF8.self) }
        }
        let asked = waiting.permission?.questions ?? []
        suite.expect(reply(.allow) == #"{"reply":"once"}"# && reply(.allowAlways) == #"{"reply":"once"}"#
                     && reply(.deny) == #"{"reply":"reject"}"#
                     && reply(.answer(["Which color?": ["Blue"]]), asked) == #"{"answers":{"Which color?":["Blue"]}}"#
                     && reply(.answer(["Something else?": ["Blue"]]), asked) == nil,
                     "the mod gets once, reject, or the picked labels by question")
        send(tracker, ["kind": "permissionReplied", "id": "cc-4"])

        // A plan, or a safety check: only Command Code's dialog answers them.
        send(tracker, ["kind": "tool", "call": "call_9", "tool": "exit_plan_mode", "status": "running"])
        send(tracker, ["kind": "question", "id": "cc-5"])
        waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.waitingFor == CodexSessionState.answerInTerminal && waiting.permission == nil,
                     "a plan waits on Command Code: \(String(describing: waiting.waitingFor))")
        send(tracker, ["kind": "permissionReplied", "id": "cc-5"])
        send(tracker, ["kind": "tool", "call": "call_9", "tool": "exit_plan_mode", "status": "completed"])
        suite.expect(T.snapshot(tracker).sessions[0].waitingFor == nil, "approved there, the wait goes")
        suite.expect(ClaudeSessionProvider.commandcode.answersPermissions && ClaudeSessionProvider.commandcode.pluginWaitsForAnswers
                     && ClaudeSessionProvider.commandcode.reportsThroughPlugin && ClaudeSessionProvider.commandcode.takesRepliesDirectly,
                     "answered and replied to through its mod")
        let other = T.envelope("commandcode", pid: 1, ["kind": "status", "status": "busy", "session": "s2"])
        suite.expect(!AgentHookMessage.waits(other), "only what waits for an answer is held")
    }

    static func installer(_ suite: TestSuite) {
        let root = FileManager.default.temporaryDirectory.appending(path: "ob-cc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appending(path: "home")
        let bundle = "com.openbar.test", socket = "/tmp/ob.sock"
        let mod = AgentCommandCode.mod(home: home, bundle: bundle)
        suite.expect(mod.path.hasSuffix("home/.commandcode/mods/openbar-com.openbar.test.ts"),
                     "the mod goes in Command Code's personal mods folder: \(mod.path)")
        let mine = AgentCommandCode.folder(home: home).appending(path: "mods/mine.ts")
        try? FileManager.default.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("export default function (cmd) {}\n".utf8).write(to: mine)
        func state() -> AgentHookInstaller.State {
            AgentHookInstaller.state(.commandcode, home: home, socket: socket, bundle: bundle)
        }
        suite.expect(state() == .missing, "nothing before Install")
        do { try AgentHookInstaller.install(.commandcode, home: home, socket: socket, bundle: bundle) } catch {
            suite.expect(false, "install failed: \(error)")
        }
        suite.expect(state() == .installed, "installed after Install")
        let code = (try? String(contentsOf: mod, encoding: .utf8)) ?? ""
        suite.expect(code.contains(#"const SOCKET = "/tmp/ob.sock""#) && code.contains(AgentHookInstaller.marker(bundle: bundle))
                     && !code.contains("__OPENBAR") && code.contains("export default function openbarIsland(cmd)")
                     && code.contains("onPermissionRequest") && code.contains("beforeToolCall")
                     && code.contains("cmd.prompt.submit") && !code.contains("console."),
                     "the mod carries the socket and the island's marker, and never prints")
        suite.expect(AgentHookInstaller.state(.commandcode, home: home, socket: "/tmp/other.sock", bundle: bundle) == .outdated,
                     "another socket makes it outdated")
        do { try AgentHookInstaller.remove(.commandcode, home: home, bundle: bundle) } catch {
            suite.expect(false, "remove failed: \(error)")
        }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: mod.deletingLastPathComponent().path)) ?? []
        suite.expect(state() == .missing && !FileManager.default.fileExists(atPath: mod.path)
                     && (try? String(contentsOf: mine, encoding: .utf8)) == "export default function (cmd) {}\n"
                     && left.contains { $0.hasPrefix("openbar-com.openbar.test.ts.openbar-") && $0.hasSuffix(".bak") }
                     && !left.contains { $0.hasSuffix(".ts") && $0 != "mine.ts" },
                     "Remove takes the mod away, a copy kept that Command Code won't load, the person's own untouched: \(left)")
        try? Data("export default function (cmd) {}\n".utf8).write(to: mod)
        suite.expect((try? AgentHookInstaller.install(.commandcode, home: home, socket: socket, bundle: bundle)) == nil
                     && (try? String(contentsOf: mod, encoding: .utf8)) == "export default function (cmd) {}\n",
                     "a file of that name that isn't the island's is left alone")
        suite.expect(AgentHookInstaller.hookFile(.commandcode, home: home, bundle: bundle)?.wholeFile == true,
                     "the Hooks page shows the mod as a file of the island's own")
    }

    static func names(_ suite: TestSuite) {
        let home = URL(fileURLWithPath: "/Users/someone")
        suite.expect(AgentHookInstaller.isPresent(.commandcode, home: home, path: nil, isExecutable: { _ in false },
                                                  exists: { $0 == "/Users/someone/.commandcode" })
                     && AgentHookInstaller.isPresent(.commandcode, home: home, path: nil,
                                                     isExecutable: { $0 == "/opt/homebrew/bin/commandcode" }, exists: { _ in false })
                     && !AgentHookInstaller.isPresent(.commandcode, home: home, path: nil, isExecutable: { _ in false },
                                                      exists: { _ in false }),
                     "found by its command or by the folder it makes")
        suite.expect(ClaudeSessionProvider.commandcode.displayName == "Command Code"
                     && ClaudeSessionProvider.commandcode.shortName == "Command Code"
                     && ClaudeSessionProvider.hookAgents.contains(.commandcode)
                     && ClaudeSessionProvider.installedAgents.contains(.commandcode)
                     && AgentCLI.command(.commandcode) == "commandcode" && AgentCLI.startsWithPrompt(.commandcode)
                     && AgentCLI.startArguments(.commandcode, prompt: "update") == [" update "]
                     && AgentCLI.startArguments(.commandcode, prompt: nil).isEmpty
                     && ClaudeSessionProvider.commandcode.character == .commandcode && ClaudeSessionProvider.commandcode.agent == nil
                     && AgentHookTools.name(.commandcode, "shell_command") == "Bash"
                     && AgentHookTools.name(.commandcode, "powershell") == "PowerShell"
                     && AgentHookTools.name(.commandcode, "write_file") == "Write"
                     && AgentHookTools.name(.commandcode, "read_file") == "Read"
                     && AgentHookTools.name(.commandcode, "ask_user_question") == "AskUserQuestion",
                     "named, listed, started from New session with a prompt that can't read as a command, drawn as itself")
        suite.expect(NotchClaudeSessionsSupport.agentKey(.commandcode) == DefaultsKey.notchSessionsAgentCommandCode,
                     "it has its own switch")
        let text = FeatureStrings.notchClaudeSessions(.enUS)
        suite.expect(text.agentHint(.commandcode).contains("~/.commandcode/mods")
                     && text.answerIn(.commandcode) == "Answer this one in Command Code.",
                     "Settings says where its mod goes, and a card names it")
    }
}
