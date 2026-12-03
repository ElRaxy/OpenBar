// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// DeepSeek Harness in the Sessions list (#321): what the island's plugin in
/// dsh sends (fields as dsh's session log gives them), its approvals and
/// questions held for the island, the answers it gets back, the row Install
/// adds to `$DSH_HOME/cordis.patch.yml` and Remove takes out, how dsh is
/// found, and its name.
enum DeepSeekAgentTests {
    static func run(_ suite: TestSuite) {
        suite.run("deepseek: plugin events") { events(suite) }
        suite.run("deepseek: approvals and questions") { asks(suite) }
        suite.run("deepseek: patch rows") { rows(suite) }
        suite.run("deepseek: installer") { installer(suite) }
        suite.run("deepseek: presence and names") { names(suite) }
    }

    typealias T = AgentHookSessionTests
    static var now: Date { T.now }
    static let session = "session-6b827d3e-a166-4c6b-954d-e60c4a5910cb"

    static func envelope(_ event: [String: Any]) -> Data {
        var event = event
        event["session"] = session
        event["directory"] = "/Users/someone/code/dsh-demo"
        return T.envelope("deepseek", pid: 51210, event)
    }

    static func send(_ tracker: AgentHookSessions, _ event: [String: Any], policy: ClaudeContentPolicy = T.on,
                     at date: Date = now) {
        T.feed(tracker, envelope(event), policy: policy, at: date)
    }

    static func events(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, ["kind": "created"])
        send(tracker, ["kind": "client", "client": "web http://127.0.0.1:3080/"])
        send(tracker, ["kind": "status", "status": "busy"])
        send(tracker, ["kind": "prompt", "text": "run the tests"])
        send(tracker, ["kind": "model", "model": "deepseek-flash"])
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed.count == 1 && listed[0].id == "deepseek:\(session)" && listed[0].provider == .deepseek
                     && listed[0].project == "dsh-demo" && listed[0].pid == 51210 && listed[0].model == "deepseek-flash"
                     && listed[0].chat.map(\.text) == ["run the tests"] && listed[0].phase.isActive,
                     "a turn lists the session in its folder with its prompt and model: \(listed)")
        suite.expect(AgentDeepSeek.page(client: tracker.entry("deepseek:\(session)")?.client)?.absoluteString
                     == "http://127.0.0.1:3080/" && listed[0].page?.absoluteString == "http://127.0.0.1:3080/",
                     "the Web UI's page is kept for Open")
        send(tracker, ["kind": "tool", "call": "call_1", "tool": "bash", "status": "running", "input": ["command": "npm test"]])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .runningTool && listed[0].currentTool?.name == "Bash"
                     && listed[0].currentTool?.summary == "npm test",
                     "its shell runs as Bash with its command: \(String(describing: listed[0].currentTool))")
        send(tracker, ["kind": "tool", "call": "call_1", "tool": "bash", "status": "completed"])
        send(tracker, ["kind": "tool", "call": "call_2", "tool": "apply_patch", "status": "running", "input": ["path": "/x/a.ts"]])
        suite.expect(T.snapshot(tracker).sessions[0].currentTool?.name == "Edit", "apply_patch reads as Edit")
        send(tracker, ["kind": "tool", "call": "call_2", "tool": "apply_patch", "status": "error"])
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
        suite.expect(T.snapshot(tracker).sessions.isEmpty, "dsh quitting, or the session closing, takes the row away")
        let listen = T.envelope("deepseek", pid: 51210, ["kind": "listen"])
        suite.expect(AgentHookMessage.waits(listen) && AgentHookMessage.decode(listen, now: now, policy: T.on)?.listens == true,
                     "the plugin's listening connection is held for replies")
    }

    static func asks(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, ["kind": "created"])
        send(tracker, ["kind": "status", "status": "busy"])
        let ask = envelope(["kind": "permission", "id": "dsh-1", "permission": "bash", "permissionContentComplete": true,
                            "patterns": [], "always": [],
                            "metadata": ["command": "rm -rf build", "commandComplete": true, "commandLength": 12,
                                         "reason": "escalate sandbox to danger-full-access"]])
        suite.expect(AgentHookMessage.waits(ask), "an approval is held for the island's answer")
        let decoded = AgentHookMessage.decode(ask, now: now, policy: T.off)
        suite.expect(decoded?.permission?.session == session && decoded?.permission?.request == "dsh-1",
                     "it names its session and request")
        T.feed(tracker, ask, policy: T.off, at: now)
        var waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.phase == .waitingPermission && waiting.permission?.tool == "Bash"
                     && waiting.permission?.content?.full == "rm -rf build" && waiting.permission?.offersAlways == false
                     && waiting.waitingFor == nil,
                     "the card shows the command and answers here, with no Always: \(String(describing: waiting.permission))")
        send(tracker, ["kind": "permissionReplied", "id": "dsh-1"])
        suite.expect(T.snapshot(tracker).sessions[0].permission == nil, "answered in the Web UI first, the card goes")
        let question = envelope(["kind": "ask", "id": "dsh-2", "questions": [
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
            AgentDeepSeek.reply(decision, questions: questions).map { String(decoding: $0, as: UTF8.self) }
        }
        let asked = waiting.permission?.questions ?? []
        suite.expect(reply(.allow) == #"{"reply":"once"}"# && reply(.allowAlways) == #"{"reply":"once"}"#
                     && reply(.deny) == #"{"reply":"reject"}"#
                     && reply(.answer(["Which color?": ["Blue"]]), asked) == #"{"answers":{"Which color?":["Blue"]}}"#
                     && reply(.answer(["Something else?": ["Blue"]]), asked) == nil,
                     "dsh gets once, reject, or the picked labels by question")
        suite.expect(ClaudeSessionProvider.deepseek.answersPermissions && ClaudeSessionProvider.deepseek.pluginWaitsForAnswers
                     && ClaudeSessionProvider.deepseek.reportsThroughPlugin && ClaudeSessionProvider.deepseek.takesRepliesDirectly,
                     "answered and replied to through its plugin")
        let other = T.envelope("deepseek", pid: 1, ["kind": "client", "client": "desktop", "session": "s2"])
        suite.expect(!AgentHookMessage.waits(other), "only what waits for an answer is held")
        suite.expect(AgentDeepSeek.page(client: "desktop") == nil && AgentDeepSeek.page(client: "headless") == nil
                     && AgentDeepSeek.page(client: "web file:///etc/passwd") == nil,
                     "only a web page opens in the browser")
    }

    static func rows(_ suite: TestSuite) {
        let bundle = "com.openbar.test"
        let plugin = URL(fileURLWithPath: "/Users/someone/.dsh/openbar-com.openbar.test.mjs")
        let alone = AgentDeepSeek.installing(nil, plugin: plugin, bundle: bundle) ?? ""
        suite.expect(alone.hasPrefix(AgentDeepSeek.start(bundle: bundle)) && alone.hasSuffix(AgentDeepSeek.end(bundle: bundle) + "\n")
                     && alone.contains("- insert:\n    - id: openbar-com.openbar.test\n      name: '/Users/someone/.dsh/openbar-com.openbar.test.mjs'"),
                     "a missing file takes the row alone: \(alone)")
        suite.expect(AgentDeepSeek.installing("[]\n", plugin: plugin, bundle: bundle) == alone,
                     "dsh's own empty list gives way to the row")
        suite.expect(AgentDeepSeek.removing(alone, bundle: bundle) == "", "the row out, nothing is left")
        let own = "# mine\n- id: hmr\n  disabled: true\n"
        let with = AgentDeepSeek.installing(own, plugin: plugin, bundle: bundle) ?? ""
        suite.expect(with.hasPrefix(own) && AgentDeepSeek.installing(with, plugin: plugin, bundle: bundle) == with
                     && AgentDeepSeek.removing(with, bundle: bundle) == own,
                     "the person's entries stay first, a second Install changes nothing, Remove gives them back")
        let commented = AgentDeepSeek.installing("# a note\n[]\n", plugin: plugin, bundle: bundle) ?? ""
        suite.expect(AgentDeepSeek.removing(commented, bundle: bundle) == "# a note\n[]\n",
                     "comments alone keep a list dsh accepts")
        suite.expect(AgentDeepSeek.installing("[{id: hmr, disabled: true}]\n", plugin: plugin, bundle: bundle) == nil,
                     "a flow list with entries is left to the person")
        suite.expect(AgentDeepSeek.block(plugin: URL(fileURLWithPath: "/h/o'brien/p.mjs"), bundle: bundle).contains("'/h/o''brien/p.mjs'"),
                     "a quote in the path is doubled for YAML")
    }

    static func installer(_ suite: TestSuite) {
        let root = FileManager.default.temporaryDirectory.appending(path: "ob-dsh-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appending(path: "home")
        let bundle = "com.openbar.test", socket = "/tmp/ob.sock"
        let folder = AgentDeepSeek.folder(home: home, environment: [:])
        suite.expect(folder.path.hasSuffix("home/.dsh") && AgentDeepSeek.folder(home: home, environment: ["DSH_HOME": "/x/dsh"]).path == "/x/dsh",
                     "dsh's home is DSH_HOME or ~/.dsh")
        let patch = AgentDeepSeek.patch(folder: folder), plugin = AgentDeepSeek.plugin(folder: folder, bundle: bundle)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let mine = "- id: hmr\n  disabled: true\n"
        try? Data(mine.utf8).write(to: patch)
        func state() -> AgentHookInstaller.State {
            AgentHookInstaller.state(.deepseek, home: home, socket: socket, bundle: bundle)
        }
        suite.expect(state() == .missing, "nothing before Install")
        do { try AgentHookInstaller.install(.deepseek, home: home, socket: socket, bundle: bundle) } catch {
            suite.expect(false, "install failed: \(error)")
        }
        suite.expect(state() == .installed, "installed after Install")
        let code = (try? String(contentsOf: plugin, encoding: .utf8)) ?? ""
        suite.expect(code.contains(#"const SOCKET = "/tmp/ob.sock""#) && code.contains(AgentHookInstaller.marker(bundle: bundle))
                     && !code.contains("__OPENBAR") && code.contains("export function apply(ctx)")
                     && code.contains("\"approval/request\"") && code.contains("\"user-questions/request\"")
                     && code.contains("followup") && !code.contains("console."),
                     "the plugin carries the socket and the island's marker, and never prints")
        let text = (try? String(contentsOf: patch, encoding: .utf8)) ?? ""
        suite.expect(text.hasPrefix(mine) && text.contains("      name: '\(plugin.path)'"), "the row follows the person's own: \(text)")
        suite.expect(AgentHookInstaller.state(.deepseek, home: home, socket: "/tmp/other.sock", bundle: bundle) == .outdated,
                     "another socket makes it outdated")
        do { try AgentHookInstaller.remove(.deepseek, home: home, bundle: bundle) } catch {
            suite.expect(false, "remove failed: \(error)")
        }
        suite.expect(state() == .missing && !FileManager.default.fileExists(atPath: plugin.path)
                     && (try? String(contentsOf: patch, encoding: .utf8)) == mine,
                     "Remove takes the plugin and the row out; the person's patch is as it was")
        try? FileManager.default.removeItem(at: patch)
        try? AgentHookInstaller.install(.deepseek, home: home, socket: socket, bundle: bundle)
        try? AgentHookInstaller.remove(.deepseek, home: home, bundle: bundle)
        suite.expect(!FileManager.default.fileExists(atPath: patch.path), "a patch the island made alone goes with its row")
        try? Data("[{id: hmr, disabled: true}]\n".utf8).write(to: patch)
        suite.expect(state() == .unreadable
                     && (try? AgentHookInstaller.install(.deepseek, home: home, socket: socket, bundle: bundle)) == nil
                     && !FileManager.default.fileExists(atPath: plugin.path),
                     "a flow list is left to the person, and nothing is written")
        try? FileManager.default.removeItem(at: patch)
        try? Data("export function apply() {}\n".utf8).write(to: plugin)
        suite.expect((try? AgentHookInstaller.install(.deepseek, home: home, socket: socket, bundle: bundle)) == nil
                     && (try? String(contentsOf: plugin, encoding: .utf8)) == "export function apply() {}\n",
                     "a file of that name that isn't the island's is left alone")
        suite.expect(AgentHookInstaller.hookFile(.deepseek, home: home, bundle: bundle)?.wholeFile == true,
                     "the Hooks page shows the plugin as a file of the island's own")
    }

    static func names(_ suite: TestSuite) {
        let home = URL(fileURLWithPath: "/Users/someone")
        suite.expect(AgentHookInstaller.isPresent(.deepseek, home: home, path: nil, isExecutable: { _ in false },
                                                  exists: { $0 == "/Users/someone/.dsh" })
                     && AgentHookInstaller.isPresent(.deepseek, home: home, path: nil,
                                                     isExecutable: { $0 == "/opt/homebrew/bin/dsh" }, exists: { _ in false })
                     && !AgentHookInstaller.isPresent(.deepseek, home: home, path: nil, isExecutable: { _ in false },
                                                      exists: { _ in false }),
                     "found by its command or by the home every dsh makes")
        suite.expect(ClaudeSessionProvider.deepseek.displayName == "DeepSeek Harness"
                     && ClaudeSessionProvider.deepseek.shortName == "DeepSeek"
                     && ClaudeSessionProvider.hookAgents.last == .deepseek
                     && ClaudeSessionProvider.installedAgents.contains(.deepseek)
                     && AgentCLI.command(.deepseek) == "dsh" && !AgentCLI.startsWithPrompt(.deepseek)
                     && AgentCLI.startArguments(.deepseek, prompt: "go").isEmpty
                     && ClaudeSessionProvider.deepseek.character == .deepseek && ClaudeSessionProvider.deepseek.agent == nil
                     && AgentHookTools.name(.deepseek, "bash") == "Bash" && AgentHookTools.name(.deepseek, "pwsh") == "PowerShell"
                     && AgentHookTools.name(.deepseek, "write") == "Write" && AgentHookTools.name(.deepseek, "subagent") == "Task"
                     && AgentHookTools.name(.deepseek, "web_fetch") == "WebFetch",
                     "named, listed last, not started from New session, drawn as itself, its tools named as Claude Code's")
        suite.expect(NotchClaudeSessionsSupport.agentKey(.deepseek) == DefaultsKey.notchSessionsAgentDeepSeek,
                     "it has its own switch")
        let text = FeatureStrings.notchClaudeSessions(.enUS)
        suite.expect(text.agentHint(.deepseek).contains("cordis.patch.yml")
                     && text.answerIn(.deepseek) == "Answer this one in DeepSeek Harness.",
                     "Settings says where its row goes, and a card names it")
    }
}
