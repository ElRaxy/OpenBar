// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Oh My Pi in the Sessions list (#323): what the island's extension in Oh
/// My Pi sends (fields as Oh My Pi's extension events give them), its
/// approvals, plan reviews and questions held for the island while Oh My Pi
/// asks too, the answers it gets back, the extension Install writes to
/// `~/.omp/agent/extensions` and Remove takes away, how Oh My Pi is found and
/// started, and its name.
enum OhMyPiAgentTests {
    static func run(_ suite: TestSuite) {
        suite.run("ohmypi: extension events") { events(suite) }
        suite.run("ohmypi: approvals, plans and questions") { asks(suite) }
        suite.run("ohmypi: installer") { installer(suite) }
        suite.run("ohmypi: presence and names") { names(suite) }
    }

    typealias T = AgentHookSessionTests
    static var now: Date { T.now }
    static let session = "01a2426c-55b2-77fb-9ccc-1e159b911c2b"
    static let id = "ohmypi:\(session)"

    static func envelope(_ event: [String: Any], session: String = session) -> Data {
        var event = event
        event["session"] = session
        event["directory"] = "/Users/someone/code/omp-demo"
        return T.envelope("ohmypi", pid: 81533, event)
    }

    static func send(_ tracker: AgentHookSessions, _ event: [String: Any], policy: ClaudeContentPolicy = T.on,
                     at date: Date = now, session: String = session) {
        T.feed(tracker, envelope(event, session: session), policy: policy, at: date)
    }

    static func events(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, ["kind": "created"])
        send(tracker, ["kind": "model", "model": "mock-model"])
        send(tracker, ["kind": "prompt", "text": "run the tests"])
        send(tracker, ["kind": "status", "status": "busy"])
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed.count == 1 && listed[0].id == id && listed[0].provider == .ohmypi
                     && listed[0].project == "omp-demo" && listed[0].pid == 81533 && listed[0].model == "mock-model"
                     && listed[0].chat.map(\.text) == ["run the tests"] && listed[0].phase.isActive,
                     "a turn lists the session in its folder with its prompt and model: \(listed)")
        send(tracker, ["kind": "tool", "call": "call_1", "tool": "bash", "status": "running", "input": ["command": "npm test"]])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .runningTool && listed[0].currentTool?.name == "Bash"
                     && listed[0].currentTool?.summary == "npm test",
                     "its shell runs as Bash with its command: \(String(describing: listed[0].currentTool))")
        send(tracker, ["kind": "tool", "call": "call_1", "tool": "bash", "status": "completed"])
        send(tracker, ["kind": "tool", "call": "call_2", "tool": "edit", "status": "running", "input": ["path": "/x/a.ts"]])
        suite.expect(T.snapshot(tracker).sessions[0].currentTool?.name == "Edit", "edit reads as Edit")
        send(tracker, ["kind": "tool", "call": "call_2", "tool": "edit", "status": "error"])
        send(tracker, ["kind": "message", "id": "\(session):1:1", "model": "mock-model", "cost": 0.25,
                       "tokens": ["input": 1200, "output": 40, "reasoning": 0, "cache": ["read": 0, "write": 0]]])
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
        // A plan approved into a fresh session: the extension moves the row to it.
        send(tracker, ["kind": "deleted"])
        send(tracker, ["kind": "created"], session: "01a2426d-3bb6-746e-9c01-234a7d6aee66")
        listed = T.snapshot(tracker).sessions
        suite.expect(listed.count == 1 && listed[0].id == "ohmypi:01a2426d-3bb6-746e-9c01-234a7d6aee66",
                     "a new session takes the old one's place: \(listed.map(\.id))")
        send(tracker, ["kind": "deleted"], session: "01a2426d-3bb6-746e-9c01-234a7d6aee66")
        suite.expect(T.snapshot(tracker).sessions.isEmpty, "Oh My Pi quitting takes the row away")
        let listen = T.envelope("ohmypi", pid: 81533, ["kind": "listen"])
        suite.expect(AgentHookMessage.waits(listen) && AgentHookMessage.decode(listen, now: now, policy: T.on)?.listens == true,
                     "the extension's listening connection is held for replies")
    }

    static func asks(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, ["kind": "created"])
        send(tracker, ["kind": "status", "status": "busy"])
        let ask = envelope(["kind": "permission", "id": "c5bd0334", "permission": "bash", "permissionContentComplete": true,
                            "patterns": [], "always": ["Approve bash for this session"],
                            "metadata": ["command": "rm -rf build", "commandComplete": true, "commandLength": 12]])
        suite.expect(AgentHookMessage.waits(ask), "an approval is held for the island's answer")
        let decoded = AgentHookMessage.decode(ask, now: now, policy: T.off)
        suite.expect(decoded?.permission?.session == session && decoded?.permission?.request == "c5bd0334",
                     "it names its session and request")
        T.feed(tracker, ask, policy: T.off, at: now)
        var waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.phase == .waitingPermission && waiting.permission?.tool == "Bash"
                     && waiting.permission?.content?.full == "rm -rf build" && waiting.permission?.content?.complete == true
                     && waiting.permission?.offersAlways == true && waiting.waitingFor == nil,
                     "the card shows the command, answers here, and offers Oh My Pi's for-this-session: \(String(describing: waiting.permission))")
        // Answered in Oh My Pi's own dialog first: the extension takes the card back.
        send(tracker, ["kind": "permissionReplied", "id": "c5bd0334"])
        waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.permission == nil && waiting.waitingFor == nil, "answered there, the card goes")

        let write = envelope(["kind": "permission", "id": "w-1", "permission": "write", "permissionContentComplete": true,
                              "permissionDetailLength": 15, "patterns": ["Path: notes.txt"], "metadata": [:], "always": [],
                              "input": ["file_path": "notes.txt", "content": "hello from the mock\n"]])
        T.feed(tracker, write, policy: T.off, at: now)
        waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.permission?.tool == "Write" && waiting.permission?.content?.full == "Path: notes.txt"
                     && waiting.permission?.diffs.first?.path == "notes.txt" && waiting.permission?.diffs.first?.change == .add
                     && waiting.permission?.offersAlways == false,
                     "a new file's write shows Oh My Pi's lines and the file it adds: \(String(describing: waiting.permission?.diffs))")
        send(tracker, ["kind": "permissionReplied", "id": "w-1"])

        let plan = envelope(["kind": "permission", "id": "aec8fc56", "permission": "plan", "permissionContentComplete": true,
                             "permissionDetailLength": 56, "metadata": [:], "always": [],
                             "patterns": ["# Add the button\n\n1. Add the button to the toolbar\n2. Test it\n"]])
        T.feed(tracker, plan, policy: T.off, at: now)
        waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.permission?.tool == ClaudeToolSummary.planTool && waiting.permission?.summary == "Add the button"
                     && waiting.permission?.content?.full.contains("2. Test it") == true && waiting.permission?.planModes.isEmpty == true,
                     "a plan review shows as a plan, titled by its heading: \(String(describing: waiting.permission))")
        send(tracker, ["kind": "permissionReplied", "id": "aec8fc56"])

        let question = envelope(["kind": "ask", "id": "omp-call_45", "questions": [
            ["question": "Which color should the button be?", "multiSelect": false, "options": [["label": "Blue"], ["label": "Green"]]],
        ]])
        suite.expect(AgentHookMessage.waits(question), "a question is held too")
        T.feed(tracker, question, policy: T.off, at: now)
        waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.permission?.asksQuestions == true
                     && waiting.permission?.questions.first?.question == "Which color should the button be?"
                     && waiting.permission?.questions.first?.options.map(\.label) == ["Blue", "Green"],
                     "its question shows with its options: \(String(describing: waiting.permission?.questions))")
        func reply(_ decision: ClaudeHookMessage.Decision, _ questions: [ClaudeQuestion] = []) -> String? {
            AgentOhMyPi.reply(decision, questions: questions).map { String(decoding: $0, as: UTF8.self) }
        }
        let asked = waiting.permission?.questions ?? []
        suite.expect(reply(.allow) == #"{"reply":"once"}"# && reply(.allowAlways) == #"{"reply":"always"}"#
                     && reply(.deny) == #"{"reply":"reject"}"# && reply(.approvePlan(.manual)) == #"{"reply":"once"}"#
                     && reply(.answer(["Which color should the button be?": ["Green"]]), asked)
                        == #"{"answers":{"Which color should the button be?":["Green"]}}"#
                     && reply(.answer(["Something else?": ["Blue"]]), asked) == nil,
                     "the extension gets once, always, reject, or the picked labels by question")
        send(tracker, ["kind": "permissionReplied", "id": "omp-call_45"])

        // A form the island can't show whole, a safety check or a restricted folder: answered in Oh My Pi,
        // whose tool call starts before it asks and ends once answered there.
        send(tracker, ["kind": "tool", "call": "call_46", "tool": "ask", "status": "running"])
        send(tracker, ["kind": "question", "id": "omp-call_46"])
        waiting = T.snapshot(tracker).sessions[0]
        suite.expect(waiting.waitingFor == CodexSessionState.answerInTerminal && waiting.permission == nil,
                     "it waits on Oh My Pi: \(String(describing: waiting.waitingFor))")
        send(tracker, ["kind": "permissionReplied", "id": "omp-call_46"])
        send(tracker, ["kind": "tool", "call": "call_46", "tool": "ask", "status": "completed"])
        suite.expect(T.snapshot(tracker).sessions[0].waitingFor == nil, "answered there, the wait goes")
        let provider = ClaudeSessionProvider.ohmypi
        suite.expect(provider.answersPermissions && provider.pluginWaitsForAnswers && provider.reportsThroughPlugin
                     && provider.takesRepliesDirectly,
                     "answered and replied to through its extension")
        let other = T.envelope("ohmypi", pid: 1, ["kind": "status", "status": "busy", "session": "s2"])
        suite.expect(!AgentHookMessage.waits(other), "only what waits for an answer is held")
    }

    static func installer(_ suite: TestSuite) {
        let root = FileManager.default.temporaryDirectory.appending(path: "ob-omp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appending(path: "home")
        let bundle = "com.openbar.test", socket = "/tmp/ob.sock"
        let file = AgentOhMyPi.extensionFile(home: home, bundle: bundle, environment: [:])
        suite.expect(file.path.hasSuffix("home/.omp/agent/extensions/openbar-com.openbar.test.js"),
                     "the extension goes in Oh My Pi's extensions folder: \(file.path)")
        suite.expect(AgentOhMyPi.folder(home: home, environment: ["PI_CONFIG_DIR": ".omp-work"]).path.hasSuffix("home/.omp-work/agent"),
                     "PI_CONFIG_DIR names Oh My Pi's folder in its place")
        let mine = AgentOhMyPi.folder(home: home, environment: [:]).appending(path: "extensions/mine.ts")
        try? FileManager.default.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("export default function (pi) {}\n".utf8).write(to: mine)
        func state() -> AgentHookInstaller.State {
            AgentHookInstaller.state(.ohmypi, home: home, socket: socket, bundle: bundle)
        }
        suite.expect(state() == .missing, "nothing before Install")
        do { try AgentHookInstaller.install(.ohmypi, home: home, socket: socket, bundle: bundle) } catch {
            suite.expect(false, "install failed: \(error)")
        }
        suite.expect(state() == .installed, "installed after Install")
        let code = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        suite.expect(code.contains(#"const SOCKET = "/tmp/ob.sock""#) && code.contains(AgentHookInstaller.marker(bundle: bundle))
                     && !code.contains("__OPENBAR") && code.contains("export default function openbarIsland(pi)")
                     && code.contains("resolveToolApproval") && code.contains("resolvePlanReview")
                     && code.contains("pi.sendUserMessage") && !code.contains("console."),
                     "the extension carries the socket and the island's marker, and never prints")
        suite.expect(AgentHookInstaller.state(.ohmypi, home: home, socket: "/tmp/other.sock", bundle: bundle) == .outdated,
                     "another socket makes it outdated")
        do { try AgentHookInstaller.remove(.ohmypi, home: home, bundle: bundle) } catch {
            suite.expect(false, "remove failed: \(error)")
        }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)) ?? []
        suite.expect(state() == .missing && !FileManager.default.fileExists(atPath: file.path)
                     && (try? String(contentsOf: mine, encoding: .utf8)) == "export default function (pi) {}\n"
                     && !left.contains { ($0.hasSuffix(".js") || $0.hasSuffix(".ts")) && $0 != "mine.ts" },
                     "Remove takes the extension away, leaving nothing Oh My Pi would load and the person's own untouched: \(left)")
        try? Data("export default function (pi) {}\n".utf8).write(to: file)
        suite.expect((try? AgentHookInstaller.install(.ohmypi, home: home, socket: socket, bundle: bundle)) == nil
                     && (try? String(contentsOf: file, encoding: .utf8)) == "export default function (pi) {}\n",
                     "a file of that name that isn't the island's is left alone")
        suite.expect(AgentHookInstaller.hookFile(.ohmypi, home: home, bundle: bundle)?.wholeFile == true,
                     "the Hooks page shows the extension as a file of the island's own")
    }

    static func names(_ suite: TestSuite) {
        let home = URL(fileURLWithPath: "/Users/someone")
        suite.expect(AgentHookInstaller.isPresent(.ohmypi, home: home, path: nil, isExecutable: { _ in false },
                                                  exists: { $0 == "/Users/someone/.omp/agent" })
                     && AgentHookInstaller.isPresent(.ohmypi, home: home, path: nil,
                                                     isExecutable: { $0 == "/Users/someone/.bun/bin/omp" }, exists: { _ in false })
                     && !AgentHookInstaller.isPresent(.ohmypi, home: home, path: nil, isExecutable: { _ in false },
                                                      exists: { $0 == "/Users/someone/.pi/agent" }),
                     "found by its command or by the folder it makes, never by Pi's")
        let provider = ClaudeSessionProvider.ohmypi
        suite.expect(provider.displayName == "Oh My Pi" && provider.shortName == "Oh My Pi"
                     && ClaudeSessionProvider.hookAgents.contains(.ohmypi) && ClaudeSessionProvider.installedAgents.contains(.ohmypi)
                     && AgentCLI.command(.ohmypi) == "omp" && AgentCLI.startsWithPrompt(.ohmypi)
                     && AgentCLI.startArguments(.ohmypi, prompt: "models") == ["launch", "--", "models"]
                     && AgentCLI.startArguments(.ohmypi, prompt: nil).isEmpty
                     && provider.character == .ohmypi && provider.agent == nil
                     && AgentHookTools.name(.ohmypi, "bash") == "Bash" && AgentHookTools.name(.ohmypi, "write") == "Write"
                     && AgentHookTools.name(.ohmypi, "read") == "Read" && AgentHookTools.name(.ohmypi, "ask") == "AskUserQuestion"
                     && AgentHookTools.name(.ohmypi, "plan") == ClaudeToolSummary.planTool,
                     "named, listed, started from New session with a prompt that can't read as a command, drawn as itself")
        suite.expect(NotchClaudeSessionsSupport.agentKey(.ohmypi) == DefaultsKey.notchSessionsAgentOhMyPi,
                     "it has its own switch")
        let text = FeatureStrings.notchClaudeSessions(.enUS)
        suite.expect(text.agentHint(.ohmypi).contains("~/.omp/agent/extensions")
                     && text.answerIn(.ohmypi) == "Answer this one in Oh My Pi.",
                     "Settings says where its extension goes, and a card names it")
    }
}
