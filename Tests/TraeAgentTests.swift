// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// TRAE in the Sessions list (#317): what the TRAE IDE's hooks send (payloads
/// copied from TRAE 3.6.24 runs, its editor panel, SOLO and Agent window
/// alike), shown as waiting in Trae; what TRAE CLI 2.0's send (0.219.0), its
/// request held for the island and its questions answered in its terminal;
/// the island's entries in both files, TRAE CLI's trust, and how each is
/// found and named.
enum TraeAgentTests {
    static func run(_ suite: TestSuite) {
        suite.run("trae: IDE hooks") { ideHooks(suite) }
        suite.run("trae: IDE installer") { ideInstaller(suite) }
        suite.run("trae: CLI hooks") { cliHooks(suite) }
        suite.run("trae: CLI permissions") { cliPermissions(suite) }
        suite.run("trae: CLI questions and plans") { cliQuestions(suite) }
        suite.run("trae: CLI installer and trust") { cliInstaller(suite) }
        suite.run("trae: presence and names") { presence(suite) }
    }

    typealias T = AgentHookSessionTests
    static var now: Date { T.now }

    // MARK: The IDE

    static let ideSession = "6b1335c792abecfba7622fe1"

    /// The fields the IDE's hook input carries for every event.
    static func ide(_ event: String, _ extra: [String: Any] = [:]) -> [String: Any] {
        var json: [String: Any] = [
            "session_id": ideSession, "cwd": "/tmp/ob317/proj", "hook_event_name": event,
            "workspace_roots": ["/tmp/ob317/proj"], "agent_id": "solo_agent", "agent_type": "solo_agent",
        ]
        for (key, value) in extra { json[key] = value }
        return json
    }

    static func ideSend(_ tracker: AgentHookSessions, _ event: String, _ extra: [String: Any] = [:],
                        policy: ClaudeContentPolicy = T.on, at date: Date = now) {
        T.feed(tracker, T.envelope("trae", hook: event, pid: 97456, ide(event, extra)), policy: policy, at: date)
    }

    static let runCommand: [String: Any] = [
        "tool_use_id": "call_f8fJSdR1PcvijSrQi51MI3il", "tool_name": "RunCommand", "llm_tool_name": "RunCommand",
        "tool_input": ["blocking": true, "command": "echo hi > out1.txt", "command_type": "short_running_process",
                       "cwd": "/tmp/ob317/proj", "requires_approval": true, "run_in_background": false],
    ]

    static func ideHooks(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        ideSend(tracker, "SessionStart", ["source": "startup"])
        var listed = T.snapshot(tracker, host: .app(AgentTrae.ide.bundle)).sessions
        suite.expect(listed.count == 1 && listed[0].id == "trae:\(ideSession)" && listed[0].provider == .trae
                     && listed[0].project == "proj" && listed[0].phase == .idle && listed[0].editor == "Trae",
                     "a task's start lists it idle in its folder, in Trae: \(listed)")
        ideSend(tracker, "UserPromptSubmit", ["prompt": "run echo hi > out1.txt"])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .generating && listed[0].chat.map(\.text) == ["run echo hi > out1.txt"],
                     "a prompt opens a turn, its text with previews")
        let hidden = AgentHookSessions()
        ideSend(hidden, "UserPromptSubmit", ["prompt": "secret plan"], policy: T.off)
        suite.expect(T.snapshot(hidden, previews: false).sessions.first?.chat.isEmpty == true, "without previews the prompt isn't kept")
        ideSend(tracker, "PreToolUse", runCommand)
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .runningTool && listed[0].currentTool?.name == "Bash",
                     "Trae's RunCommand runs as a shell command: \(listed[0].phase) \(String(describing: listed[0].currentTool))")
        ideSend(tracker, "PostToolUse", runCommand.merging(["tool_response": ["status": "Exited", "exit_code": 0]]) { a, _ in a })
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .generating && listed[0].timeline.first?.finished != nil, "it ran")
        ideSend(tracker, "Stop", ["stop_hook_active": false, "loop_count": 0, "last_assistant_message": "Done.",
                                  "text_content": "Done.", "loop_context": NSNull()])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .finished && listed[0].lastText == "Done.", "Stop ends the turn with its last words")
        // Trae's idle note after Stop changes nothing.
        ideSend(tracker, "Notification", ["notification_type": "idle_prompt", "message": "Agent has completed the task",
                                          "title": NSNull(), "tool_use_id": NSNull()])
        suite.expect(T.snapshot(tracker).sessions[0].phase == .finished, "the idle note after it changes nothing")

        // A question: no tool hook, only a note; Trae asks in its own window.
        ideSend(tracker, "UserPromptSubmit", ["prompt": "ask"])
        ideSend(tracker, "Notification", ["notification_type": "ask_user_question", "message": "Agent is waiting for your answer",
                                          "tool_use_id": "call_HL7VciWXdeaesqqgtVeMxhCc"])
        listed = T.snapshot(tracker, host: .app(AgentTrae.ide.bundle)).sessions
        suite.expect(listed[0].phase == .waitingInput && listed[0].waitingFor == CodexSessionState.answerInTerminal
                     && listed[0].permission == nil && listed[0].editor == "Trae",
                     "the task waits on the person, in Trae: \(listed[0].phase)")
        ideSend(tracker, "Stop", ["last_assistant_message": "Blue it is."])
        suite.expect(T.snapshot(tracker).sessions[0].phase == .finished, "its answer ends the wait")
        // A request a hook asked Trae to confirm, and its Run in Trae.
        ideSend(tracker, "UserPromptSubmit", ["prompt": "run echo asked"])
        ideSend(tracker, "PreToolUse", runCommand)
        ideSend(tracker, "Notification", ["notification_type": "permission_prompt", "message": "User Hook requires confirmation",
                                          "tool_use_id": "call_f8fJSdR1PcvijSrQi51MI3il"])
        suite.expect(T.snapshot(tracker).sessions[0].phase == .waitingInput, "Trae asking waits on the person")
        ideSend(tracker, "PostToolUse", runCommand)
        suite.expect(T.snapshot(tracker).sessions[0].phase == .generating, "the tool running ends the wait")

        // Nothing is held: no IDE hook waits for the island.
        suite.expect(!AgentHookMessage.waits(T.envelope("trae", hook: "PreToolUse", pid: 1, ide("PreToolUse", runCommand)))
                     && !AgentHookMessage.waits(T.envelope("trae", hook: "Notification", pid: 1, ide("Notification"))),
                     "the IDE's hooks are let go at once")
        // Trae's helper process outlives its tasks: a quiet one leaves.
        let quiet = AgentHookSessions()
        ideSend(quiet, "UserPromptSubmit", ["prompt": "go"])
        ideSend(quiet, "Stop")
        quiet.prune(now: now.addingTimeInterval(AgentHookSessions.quietFor + 1), alive: { _ in true })
        suite.expect(quiet.entries.isEmpty, "a quiet task leaves the list, Trae's helper outliving it")
        // A task with no folder of its own names Trae's workspace root.
        let rootless = AgentHookSessions()
        T.feed(rootless, T.envelope("trae", hook: "SessionStart", pid: 1, [
            "session_id": "6b13374ebd3b34784dd0acfe", "hook_event_name": "SessionStart", "source": "startup",
            "workspace_roots": ["/Users/a/Documents/Trae-CN/temp_20261204_01"],
        ]))
        suite.expect(T.snapshot(rootless).sessions.first?.project == "temp_20261204_01", "no cwd: its workspace root")
        suite.expect(AgentHookTools.name(.trae, "RunCommand") == "Bash" && AgentHookTools.name(.trae, "SearchReplace") == "Edit"
                     && AgentHookTools.name(.trae, "Write") == "Write",
                     "Trae's tools named as Claude Code's where they are the same")
        suite.expect(AgentHookProcess.shells.contains("trae-sandbox"), "the sandbox that runs the IDE's hooks isn't the agent")
        // The chain read when the hook came: nc, its shell and the sandbox are gone by now.
        let names: [Int32: String] = [97456: "Trae Helper", 97240: "Electron"]
        suite.expect(AgentHookProcess.agent(inChain: [64509, 64501, 64493, 97456, 97240], name: { names[$0] }) == 97456
                     && AgentHookProcess.agent(inChain: [10, 11], name: { $0 == 10 ? "nc" : "zsh" }) == nil
                     && AgentHookProcess.agent(inChain: [], name: { _ in "x" }) == nil,
                     "the IDE's agent is Trae's helper, the first process of the chain still running past the shells")
    }

    static func ideInstaller(_ suite: TestSuite) {
        let home = FileManager.default.temporaryDirectory.appending(path: "vs-trae-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let socket = "/tmp/island's.sock"
        let bundle = "com.openbar.app.dev"
        let url = AgentTrae.ideHooks(home: home)
        suite.expect(url.path.hasSuffix("/.trae/hooks.json")
                     && AgentHookInstaller.file(.trae, folder: URL(fileURLWithPath: "/q/.trae-cn"), bundle: bundle)?.path
                        == "/q/.trae-cn/hooks.json"
                     && AgentHookInstaller.hookFile(.trae, home: home, bundle: bundle)?.url == url,
                     "the IDE's hooks, and TRAE CN's in a folder added by hand")
        suite.expect(AgentHookInstaller.state(.trae, home: home, socket: socket, bundle: bundle) == .missing, "no file, no hooks")
        // Trae's own editor made the file: a version and no hooks.
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(#"{"version":1,"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done","timeout":10}]}]}}"#.utf8).write(to: url)
        try? AgentHookInstaller.install(.trae, home: home, socket: socket, bundle: bundle, folder: url.deletingLastPathComponent())
        var document = (try? ClaudeHookInstaller.read(url)) ?? [:]
        var hooks = document["hooks"] as? [String: Any] ?? [:]
        let pre = (hooks["PreToolUse"] as? [[String: Any]])?.first
        let handler = (pre?["hooks"] as? [[String: Any]])?.first
        let stops = hooks["Stop"] as? [[String: Any]] ?? []
        suite.expect(Set(hooks.keys) == Set(AgentTrae.ideEvents) && document["version"] as? Int == 1
                     && pre?["matcher"] as? String == "*" && handler?["timeout"] as? Int == AgentHookInstaller.eventTimeout
                     && hooks["PermissionRequest"] == nil
                     && (handler?["command"] as? String)?.contains(#"{"openbar":"trae","hook":"PreToolUse""#) == true
                     && stops.count == 2 && ((stops.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String) == "say done",
                     "the IDE's events after the person's own, its version kept: \(hooks)")
        suite.expect(AgentHookInstaller.state(.trae, home: home, socket: socket, bundle: bundle) == .installed, "it reads as installed")
        try? AgentHookInstaller.remove(.trae, home: home, bundle: bundle)
        document = (try? ClaudeHookInstaller.read(url)) ?? [:]
        hooks = document["hooks"] as? [String: Any] ?? [:]
        suite.expect(Set(hooks.keys) == ["Stop"] && document["version"] as? Int == 1, "Remove leaves only the person's own: \(document)")
        // A new file gets Trae's version; an empty one keeps its hooks object.
        let fresh = home.appending(path: "fresh/.trae")
        try? AgentHookInstaller.install(.trae, home: home, socket: socket, bundle: bundle, folder: fresh)
        let made = (try? ClaudeHookInstaller.read(fresh.appending(path: "hooks.json"))) ?? [:]
        suite.expect(made["version"] as? Int == 1, "a new file gets the version Trae writes")
        try? AgentHookInstaller.remove(.trae, home: home, bundle: bundle, folder: fresh)
        let emptied = (try? ClaudeHookInstaller.read(fresh.appending(path: "hooks.json"))) ?? [:]
        suite.expect(emptied["version"] as? Int == 1 && (emptied["hooks"] as? [String: Any])?.isEmpty == true,
                     "emptied, it stays as Trae's editor makes it: \(emptied)")
    }

    // MARK: TRAE CLI

    static let cliSession = "01a24316-4c80-73c3-a90a-a8dec776029e"
    static let transcript = "/Users/a/.trae/cli/sessions/2026/12/04/rollout-2026-12-04T23-04-24-\(cliSession).jsonl"

    /// The fields TRAE CLI's hook input carries for every event.
    static func cli(_ event: String, _ extra: [String: Any] = [:]) -> [String: Any] {
        var json: [String: Any] = [
            "session_id": cliSession, "thread_name": "Fix the build", "session_name": "Fix the build",
            "transcript_path": transcript, "cwd": "/Users/a/code/rocket", "turn_id": "01a24316-dc69-7d70-ba16-a1a1ec0ee44e",
            "hook_event_name": event, "model": "mock-model", "permission_mode": "default",
        ]
        for (key, value) in extra { json[key] = value }
        return json
    }

    static func cliEnvelope(_ event: String, _ extra: [String: Any] = [:]) -> Data {
        T.envelope("traecli", hook: event, pid: 9258, cli(event, extra))
    }

    static func cliSend(_ tracker: AgentHookSessions, _ event: String, _ extra: [String: Any] = [:],
                        policy: ClaudeContentPolicy = T.on, at date: Date = now) {
        T.feed(tracker, cliEnvelope(event, extra), policy: policy, at: date)
    }

    static func tool(_ name: String, _ input: [String: Any], call: String = "call_a300ebb4683847039ffa") -> [String: Any] {
        ["tool_name": name, "tool_input": input, "tool_use_id": call]
    }

    static let bash = tool("Bash", ["command": "echo cli2 > c.txt"])

    static func heldIn(_ decoded: AgentHookMessage.Decoded?) -> ClaudePermission? {
        decoded?.events.compactMap { event -> ClaudePermission? in
            if case .heldPermission(let p) = event.kind { return p } else { return nil }
        }.first
    }

    static func decision(_ data: Data?) -> [String: Any] {
        let json = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
        let output = json["hookSpecificOutput"] as? [String: Any]
        return output?["hookEventName"] as? String == "PermissionRequest" ? output?["decision"] as? [String: Any] ?? [:] : [:]
    }

    static func cliHooks(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        cliSend(tracker, "SessionStart", ["source": "startup"])
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed.count == 1 && listed[0].id == "traecli:\(cliSession)" && listed[0].provider == .traecli
                     && listed[0].project == "rocket" && listed[0].phase == .idle && listed[0].model == "mock-model"
                     && listed[0].editor == nil,
                     "a session start lists it idle, its model named: \(listed)")
        cliSend(tracker, "UserPromptSubmit", ["prompt": "run echo cli2 > c.txt"])
        cliSend(tracker, "PreToolUse", bash.merging(["event_type": "pre_tool_use"]) { a, _ in a })
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .runningTool && listed[0].currentTool?.name == "Bash", "a tool runs: \(listed[0].phase)")
        cliSend(tracker, "PostToolUse", bash.merging(["tool_response": "(No output)"]) { a, _ in a })
        cliSend(tracker, "Stop", ["stop_hook_active": false, "last_assistant_message": "Done. Tool said: (No output)"])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .finished && listed[0].lastText == "Done. Tool said: (No output)", "Stop ends the turn")
        // Escape stops a turn: Interrupt, no Stop.
        cliSend(tracker, "UserPromptSubmit", ["prompt": "go on"])
        cliSend(tracker, "Interrupt")
        suite.expect(T.snapshot(tracker).sessions[0].phase != .generating, "Interrupt ends the turn")
        cliSend(tracker, "SessionEnd", ["reason": "prompt_input_exit"])
        suite.expect(T.snapshot(tracker).sessions.isEmpty, "SessionEnd takes it off")
        suite.expect(AgentHookTools.name(.traecli, "Agent") == "Task" && AgentHookTools.name(.traecli, "Bash") == "Bash",
                     "Claude Code's tool names, its subagent a task")
    }

    static func cliPermissions(_ suite: TestSuite) {
        let escalated = tool("Bash", ["command": "/bin/zsh -lc touch /tmp/outside.txt", "description": "Run the command"],
                             call: "call_e123c1af33434c33bd48")
        let request = cliEnvelope("PermissionRequest", escalated)
        suite.expect(AgentHookMessage.waits(request), "its permission hook waits for the island's answer")
        suite.expect(!AgentHookMessage.waits(cliEnvelope("PreToolUse", bash)) && !AgentHookMessage.waits(cliEnvelope("Stop")),
                     "every other hook is let go at once")
        let decoded = AgentHookMessage.decode(request, now: now, policy: T.off)
        guard let decoded, let held = heldIn(decoded) else {
            return suite.expect(false, "a tool's request is held: \(String(describing: decoded?.events))")
        }
        suite.expect(decoded.permission?.session == cliSession && decoded.permission?.request == held.requestID
                     && held.tool == "Bash" && held.detail == "/bin/zsh -lc touch /tmp/outside.txt" && held.content?.complete == true
                     && !held.offersAlways && !held.inAgentDialog && held.questions.isEmpty,
                     "the request shows its command whatever the previews, without Always: \(held)")
        let tracker = AgentHookSessions()
        cliSend(tracker, "UserPromptSubmit", ["prompt": "go"])
        cliSend(tracker, "PreToolUse", escalated)
        T.feed(tracker, request)
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .waitingPermission && listed[0].permission?.tool == "Bash" && listed[0].waitingFor == nil,
                     "the session waits on the island's card: \(listed[0].phase)")
        // Let go when the person opens the session: TRAE CLI's dialog then asks.
        if let asked = listed[0].permission { tracker.moveToDialog("traecli:\(cliSession)", request: asked.requestID) }
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .waitingPermission && listed[0].waitingFor == CodexSessionState.answerInTerminal
                     && listed[0].permission == nil,
                     "once let go, it is answered in TRAE CLI: \(listed[0].phase)")
        cliSend(tracker, "PostToolUse", escalated)
        suite.expect(T.snapshot(tracker).sessions[0].phase == .generating, "it ran once allowed there")

        suite.expect(decision(AgentTrae.reply(.allow)) as NSDictionary == ["behavior": "allow"]
                     && decision(AgentTrae.reply(.allowAlways)) as NSDictionary == ["behavior": "allow"]
                     && decision(AgentTrae.reply(.deny)) as NSDictionary == ["behavior": "deny", "message": ClaudeHookMessage.denyMessage]
                     && AgentTrae.reply(.answer(["q": ["a"]])) == nil,
                     "allow and deny in Claude Code's words, nothing else")
        suite.expect(AgentTrae.holdLimit < TimeInterval(ClaudeHookInstaller.permissionTimeout), "let go before the hook times out")
    }

    static func cliQuestions(_ suite: TestSuite) {
        let input: [String: Any] = ["questions": [[
            "question": "Which color should the button be?", "header": "Color", "multiSelect": false,
            "options": [["label": "Blue", "description": "Calm"], ["label": "Green", "description": "Fresh"]],
        ]]]
        let tracker = AgentHookSessions()
        cliSend(tracker, "UserPromptSubmit", ["prompt": "ask"])
        cliSend(tracker, "PreToolUse", tool("AskUserQuestion", input, call: "call_q1"))
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .waitingPermission && listed[0].waitingFor == CodexSessionState.answerInTerminal
                     && listed[0].permission == nil && listed[0].timeline.isEmpty,
                     "a question waits, answered in TRAE CLI, not a tool run: \(listed[0].phase)")
        suite.expect(!AgentHookMessage.waits(cliEnvelope("PreToolUse", tool("AskUserQuestion", input))), "its hook isn't held")
        let asked = AgentTrae.dialog("AskUserQuestion", input: input, call: "call_q1", cwd: nil, at: now)
        suite.expect(asked?.questions.first?.options.map(\.label) == ["Blue", "Green"] && asked?.inAgentDialog == true
                     && asked?.summary == "Which color should the button be?",
                     "the question is read from its input: \(String(describing: asked))")
        cliSend(tracker, "PostToolUse", tool("AskUserQuestion", input, call: "call_q1").merging([
            "tool_response": #"{"answers":{"Which color should the button be?":{"answers":["Blue"]}}}"#,
        ]) { a, _ in a })
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .generating && listed[0].permission == nil, "its answer there ends the wait")
        // A plan, answered in its dialog too.
        cliSend(tracker, "PreToolUse", tool("ExitPlanMode", ["plan": "1. Add the button\n2. Test it"], call: "call_p1"))
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .waitingPermission && listed[0].waitingFor == CodexSessionState.answerInTerminal,
                     "a plan waits in TRAE CLI")
        cliSend(tracker, "Interrupt")
        suite.expect(T.snapshot(tracker).sessions[0].phase != .waitingPermission, "Escape there ends it")
        suite.expect(AgentTrae.dialog("AskUserQuestion", input: [:], call: nil, cwd: nil, at: now) == nil,
                     "a question with nothing to show isn't a card")
    }

    static func cliInstaller(_ suite: TestSuite) {
        let home = FileManager.default.temporaryDirectory.appending(path: "vs-traecli-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let socket = "/tmp/island.sock"
        let bundle = "com.openbar.app.dev"
        let folder = AgentTrae.cliFolder(home: home, environment: [:])
        suite.expect(folder.path.hasSuffix("/.trae/cli")
                     && AgentTrae.cliFolder(home: home, environment: ["TRAECLI_HOME": "/c"]).path == "/c"
                     && AgentTrae.cliFolder(home: home, environment: ["TRAE_HOME": "/t"]).path == "/t/cli"
                     && AgentTrae.cliFolder(home: home, environment: ["TRAECLI_HOME": " "]) == folder
                     && AgentTrae.cliConfig(folder: folder).path == home.appending(path: ".trae/traecli.toml").path,
                     "its folder, where TRAECLI_HOME or TRAE_HOME move it, and the config beside it")
        try? AgentHookInstaller.install(.traecli, home: home, socket: socket, bundle: bundle, folder: folder)
        let url = folder.appending(path: "hooks.json")
        let document = (try? ClaudeHookInstaller.read(url)) ?? [:]
        let hooks = document["hooks"] as? [String: Any] ?? [:]
        func handler(_ event: String) -> [String: Any]? {
            ((hooks[event] as? [[String: Any]])?.first?["hooks"] as? [[String: Any]])?.first
        }
        suite.expect(Set(hooks.keys) == Set(AgentTrae.cliEvents) && document["version"] == nil
                     && handler("PermissionRequest")?["timeout"] as? Int == ClaudeHookInstaller.permissionTimeout
                     && handler("Interrupt")?["timeout"] as? Int == 3
                     && handler("Stop")?["timeout"] as? Int == AgentHookInstaller.eventTimeout
                     && (hooks["PreToolUse"] as? [[String: Any]])?.first?["matcher"] as? String == "*",
                     "every event, the permission's long wait, Interrupt held to TRAE CLI's 3 s: \(hooks)")
        suite.expect(AgentHookInstaller.state(.traecli, home: home, socket: socket, bundle: bundle) == .installed, "it reads as installed")

        // Trust: TRAE CLI's hash, over the timeouts as it holds them (checked
        // against the hashes TRAE CLI 0.219.0 wrote for these commands).
        let logger = "/usr/bin/python3 -I /tmp/ob317/hook/log.py cli2-"
        suite.expect(AgentTrae.trustHash(event: "PreToolUse", matcher: "*", command: logger + "PreToolUse", timeout: 60)
                        == "sha256:85825bc3d303762bba94be074834dd5b6e197bb0b9958ceeed4a138fc3c6908d"
                     && AgentTrae.trustHash(event: "SessionEnd", matcher: nil, command: logger + "SessionEnd", timeout: 60)
                        == "sha256:289526f17abf1acf1596cafe7076d1714725bbde169bb381647b8d805662c2a0"
                     && AgentTrae.trustHash(event: "Interrupt", matcher: nil, command: logger + "Interrupt", timeout: 60)
                        == "sha256:074bb618b390ffb991ec79a8678eaf3490c3595ad59a190403d41fed99fc8ef8",
                     "the hashes TRAE CLI trusts by")
        suite.expect(AgentTrae.trusted(folder: folder, bundle: bundle) == false, "new hooks aren't trusted yet")
        let expected = AgentTrae.expectedTrust(url, settings: document, marker: ClaudeHookInstaller.marker(bundle: bundle))
        var toml = "model = \"m\"\n\n[hooks.state]\n"
        for (key, hash) in expected.sorted(by: { $0.key < $1.key }) {
            toml += "\n[hooks.state.\"\(url.path):\(key)\"]\ntrusted_hash = \"\(hash)\"\n"
        }
        try? Data(toml.utf8).write(to: AgentTrae.cliConfig(folder: folder))
        suite.expect(expected.count == AgentTrae.cliEvents.count && AgentTrae.trusted(folder: folder, bundle: bundle) == true,
                     "trusted once every hook's hash is there: \(expected.count)")
        try? AgentHookInstaller.install(.traecli, home: home, socket: "/tmp/moved.sock", bundle: bundle, folder: folder)
        suite.expect(AgentTrae.trusted(folder: folder, bundle: bundle) == false, "a changed hook needs trust again")
        try? AgentHookInstaller.remove(.traecli, home: home, bundle: bundle, folder: folder)
        let removed = (try? ClaudeHookInstaller.read(url)) ?? [:]
        suite.expect((removed["hooks"] as? [String: Any] ?? [:]).isEmpty && AgentTrae.trusted(folder: folder, bundle: bundle) == nil,
                     "Remove takes the island's entries: \(removed)")
    }

    // MARK: Presence and names

    static func presence(_ suite: TestSuite) {
        let home = URL(fileURLWithPath: "/Users/someone")
        suite.expect(AgentHookInstaller.isPresent(.trae, home: home, path: nil, isExecutable: { _ in false },
                                                  exists: { $0 == "/Applications/Trae.app" })
                     && AgentHookInstaller.isPresent(.trae, home: home, path: nil, isExecutable: { _ in false },
                                                     exists: { $0 == "/Users/someone/Applications/Trae CN.app" })
                     && !AgentHookInstaller.isPresent(.trae, home: home, path: nil, isExecutable: { _ in false },
                                                      exists: { $0 == "/Users/someone/.trae" }),
                     "the IDE is found by its app, not by the folder TRAE CLI makes too")
        suite.expect(AgentHookInstaller.isPresent(.traecli, home: home, path: "/opt/bin",
                                                  isExecutable: { $0 == "/opt/bin/traecli" }, exists: { _ in false })
                     && AgentHookInstaller.isPresent(.traecli, home: home, path: nil, isExecutable: { _ in false },
                                                     exists: { $0 == "/Users/someone/.trae/cli" })
                     && !AgentHookInstaller.isPresent(.traecli, home: home, path: nil, isExecutable: { _ in false }, exists: { _ in false }),
                     "TRAE CLI by its command or the folder it makes; else skipped")
        let ide = ClaudeSessionProvider.trae, cli = ClaudeSessionProvider.traecli
        suite.expect(ide.displayName == "Trae" && cli.displayName == "Trae CLI"
                     && ClaudeSessionProvider.hookAgents.contains(ide) && ClaudeSessionProvider.hookAgents.contains(cli)
                     && !ide.answersPermissions && cli.answersPermissions && ide.installsHooks && cli.installsHooks
                     && !ide.takesRepliesDirectly && !cli.takesRepliesDirectly
                     && AgentCLI.command(.traecli) == "traecli" && AgentCLI.command(.trae) == nil
                     && AgentCLI.startArguments(.traecli, prompt: "-go") == ["--", "-go"]
                     && AgentHookInstaller.foldersByHand.contains(ide) && AgentHookInstaller.foldersByHand.contains(cli),
                     "named, listed, answered where each can be")
        let text = FeatureStrings.notchClaudeSessions(.enUS)
        suite.expect(text.agentHint(.trae).contains("~/.trae/hooks.json") && text.agentHint(.trae).contains("Global")
                     && text.agentHint(.traecli).contains("~/.trae/cli/hooks.json")
                     && text.answerIn(.trae) == "Only Trae can answer this." && text.answerIn(.traecli) == "Answer this one in Trae CLI."
                     && NotchClaudeSessionsSupport.agentKey(.trae) == DefaultsKey.notchSessionsAgentTrae
                     && NotchClaudeSessionsSupport.agentKey(.traecli) == DefaultsKey.notchSessionsAgentTraeCli
                     && HooksPageStrings.approvalNote(.traecli, folder: "/x")?.contains("Trust all") == true,
                     "their hints, where each is answered, their own switches")
        suite.expect(ide.character == .trae && cli.character == .traecli && ClawdCharacter.trae.favouredShell == .mint
                     && ClawdCharacter.traecli.favouredShell == .mint
                     && NotchHookAgentMarkPaths.mark(.trae) != nil && NotchHookAgentMarkPaths.mark(.traecli) != nil
                     && AgentHookInstaller.hookFile(.trae, home: home, bundle: "b")?.wholeFile == false
                     && AgentHookInstaller.agentFolder(.trae, home: home, environment: [:])?.path == "/Users/someone/.trae"
                     && AgentHookInstaller.agentFolder(.traecli, home: home, environment: [:])?.path == "/Users/someone/.trae/cli"
                     && ClaudeIDE.find("com.trae.app")?.name == "Trae" && ClaudeTerminalApps.name(of: "com.trae.app") == "Trae",
                     "a figure each, one shell and mark for both, their files, and Trae named as an editor")
    }
}
