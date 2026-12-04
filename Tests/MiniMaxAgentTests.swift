// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// MiniMax Code CLI in the Sessions list (#320): what its hooks send
/// (payloads copied from `mcode` 0.8.2 runs), the sessions kept from them, the
/// tool request its hook holds for a few seconds, the question and plan
/// review its tool hooks tell of, the keys that answer its own dialogs, the
/// store that says a question was dismissed, the island's entries in its
/// hooks.json, and how it is found and named.
enum MiniMaxAgentTests {
    static func run(_ suite: TestSuite) {
        suite.run("minimax: hooks") { hooks(suite) }
        suite.run("minimax: permissions") { permissions(suite) }
        suite.run("minimax: questions and plans") { questions(suite) }
        suite.run("minimax: keys") { keys(suite) }
        suite.run("minimax: store") { store(suite) }
        suite.run("minimax: installer") { installer(suite) }
        suite.run("minimax: presence and names") { presence(suite) }
    }

    typealias T = AgentHookSessionTests
    static var now: Date { T.now }

    static let session = "mvs_0c10b97c0d14428ca5f953bb1c79c8ec"
    static let id = "minimax:\(session)"

    /// The fields MiniMax's hook input carries for every event.
    static func common(_ event: String, _ extra: [String: Any] = [:]) -> [String: Any] {
        var json: [String: Any] = [
            "session_id": session, "turn_id": "turn_mx9ajx70_0url84", "hook_event_name": event,
            "transcript_path": "/tmp/minimax-plugin-hooks/transcripts/c88fcfae265d1cb6ca5176914e5ec1a0.compatible.jsonl",
            "cwd": "/Users/a/code/rocket", "model": "MiniMax-M3", "permission_mode": "default",
        ]
        for (key, value) in extra { json[key] = value }
        return json
    }

    static func tool(_ name: String, _ input: [String: Any], call: String = "call_7b6735bb06") -> [String: Any] {
        ["tool_name": name, "tool_input": input, "tool_use_id": call]
    }

    static func envelope(_ event: String, _ extra: [String: Any] = [:]) -> Data {
        T.envelope("minimax", hook: event, pid: 25662, common(event, extra))
    }

    static func send(_ tracker: AgentHookSessions, _ event: String, _ extra: [String: Any] = [:],
                     policy: ClaudeContentPolicy = T.on, at date: Date = now) {
        T.feed(tracker, envelope(event, extra), policy: policy, at: date)
    }

    static let bash = tool("bash", ["command": "curl -s -X PUT https://example.com/a -d @out.txt", "description": "Run the command"])
    static let ran: [String: Any] = ["content": [["type": "text", "text": "(no output)"]],
                                     "details": ["execution": ["status": "succeeded", "reason": "exited", "exitCode": 0]]]

    // MARK: Hooks

    static func hooks(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, "SessionStart", ["source": "startup"])
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed.count == 1 && listed[0].id == id && listed[0].provider == .minimax
                     && listed[0].project == "rocket" && listed[0].phase == .idle && listed[0].model == "MiniMax-M3",
                     "a session start lists it idle in its folder, with its model: \(listed)")
        send(tracker, "UserPromptSubmit", ["prompt": "run the tests"])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .generating && listed[0].chat.map(\.text) == ["run the tests"],
                     "a prompt opens a turn, its text with previews")
        let hidden = AgentHookSessions()
        send(hidden, "UserPromptSubmit", ["prompt": "secret plan"], policy: T.off)
        suite.expect(T.snapshot(hidden, previews: false).sessions.first?.chat.isEmpty == true,
                     "without previews the prompt isn't kept")
        // Programmatic tool calls: `run_code` runs the tools its program calls, each heard on its own.
        let program = tool("run_code", ["code": "return await tools.bash({command: 'ls'})", "description": "List"],
                           call: "call_ceb80bda7b")
        send(tracker, "PreToolUse", program)
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].timeline.isEmpty, "the program itself isn't listed: \(listed[0].timeline)")
        let inner = tool("bash", ["command": "ls", "description": "List"], call: "15016827-4771-48ee-91af-c7221581f07b")
        send(tracker, "PreToolUse", inner)
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .runningTool && listed[0].currentTool?.name == "Bash"
                     && listed[0].currentTool?.id == "15016827-4771-48ee-91af-c7221581f07b",
                     "the tool it calls runs as Bash: \(listed[0].timeline)")
        send(tracker, "PostToolUse", inner.merging(["tool_response": ran]) { a, _ in a })
        send(tracker, "PostToolUse", program.merging(["tool_response": ["content": []]]) { a, _ in a })
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .generating && listed[0].timeline.count == 1 && listed[0].timeline[0].finished != nil
                     && listed[0].timeline[0].failed == false, "it ran: \(listed[0].timeline)")
        let failing = tool("bash", ["command": "false"], call: "c2")
        send(tracker, "PreToolUse", failing)
        send(tracker, "PostToolUse", failing.merging(["tool_response": [
            "details": ["execution": ["status": "failed", "reason": "exited", "exitCode": 1]],
        ]]) { a, _ in a })
        suite.expect(T.snapshot(tracker).sessions[0].timeline.last?.failed == true, "a command that failed shows so")
        send(tracker, "Stop", ["stop_hook_active": false, "last_assistant_message": "All tests pass."])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .finished && listed[0].lastText == "All tests pass.",
                     "Stop ends the turn with its reply: \(listed[0].phase)")
        // Read and write name their file as `path`.
        let read = AgentHookMessage.decode(envelope("PreToolUse", tool("read", ["path": "/Users/a/code/rocket/src/a.ts"])),
                                           now: now, policy: T.on)
        let use = read?.events.compactMap { event -> ClaudeToolUse? in
            if case .toolStarted(let use) = event.kind { return use } else { return nil }
        }.first
        suite.expect(use?.name == "Read" && use?.summary == "a.ts", "a read names its file: \(use as Any)")
        let write = AgentHookMessage.decode(envelope("PreToolUse", tool("write", [
            "path": "/Users/a/.minimax/v2/sessions/2026/12/04/18-21-22-020-session_bXZz/artifacts/plan.md", "content": "# Plan",
        ])), now: now, policy: T.on)
        let wrote = write?.events.compactMap { event -> ClaudeToolUse? in
            if case .toolStarted(let use) = event.kind { return use } else { return nil }
        }.first
        suite.expect(wrote?.name == "Write" && wrote?.summary == "plan.md", "a write names its file: \(wrote as Any)")
        send(tracker, "SessionEnd", ["reason": "exit"])
        suite.expect(T.snapshot(tracker).sessions.isEmpty, "SessionEnd takes it off")
        // MiniMax runs no SessionEnd when the person quits: the session goes with its process.
        let quit = AgentHookSessions()
        send(quit, "UserPromptSubmit", ["prompt": "hi"])
        quit.prune(now: now, alive: { _ in false })
        suite.expect(quit.entries.isEmpty, "a session whose process quit leaves the list")
    }

    // MARK: Permissions

    static func decision(_ data: Data?) -> [String: Any] {
        let json = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
        let output = json["hookSpecificOutput"] as? [String: Any]
        return output?["hookEventName"] as? String == "PermissionRequest" ? output?["decision"] as? [String: Any] ?? [:] : [:]
    }

    static func permissions(_ suite: TestSuite) {
        let payload = bash.filter { $0.key != "tool_use_id" }
        let request = envelope("PermissionRequest", payload)
        suite.expect(AgentHookMessage.waits(request), "its permission hook waits for the island's answer")
        suite.expect(!AgentHookMessage.waits(envelope("PreToolUse", bash)) && !AgentHookMessage.waits(envelope("Stop")),
                     "every other hook is let go at once")
        let decoded = AgentHookMessage.decode(request, now: now, policy: T.off)
        guard let decoded, let held = decoded.events.compactMap({ event -> ClaudePermission? in
            if case .heldPermission(let p) = event.kind { return p } else { return nil }
        }).first else {
            return suite.expect(false, "a tool's request is held: \(decoded?.events as Any)")
        }
        suite.expect(decoded.permission?.session == session && decoded.permission?.request == held.requestID
                     && held.tool == "Bash" && held.detail == "curl -s -X PUT https://example.com/a -d @out.txt"
                     && held.content?.complete == true && !held.offersAlways && !held.inAgentDialog,
                     "the request shows its command whatever the previews, and never offers Always: \(held)")
        let tracker = AgentHookSessions()
        send(tracker, "UserPromptSubmit", ["prompt": "go"])
        send(tracker, "PreToolUse", bash)
        T.feed(tracker, request)
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .waitingPermission && listed[0].permission?.tool == "Bash" && listed[0].waitingFor == nil,
                     "the session waits on the island's card: \(listed[0].phase)")
        // Let go: MiniMax shows its dialog, which keys answer.
        tracker.moveToDialog(id, request: listed[0].permission?.requestID ?? "")
        let tmux = ClaudeSessionHost.tmux(ClaudeTmuxPane(tmux: "/tmp/tmux-501/default,100,0", pane: "%1")!)
        listed = T.snapshot(tracker, host: tmux).sessions
        suite.expect(listed[0].permission?.inAgentDialog == true && listed[0].waitingFor == nil,
                     "its dialog keeps the card, answered by keys: \(listed[0].waitingFor as Any)")
        suite.expect(T.snapshot(tracker, host: .app("com.apple.Safari")).sessions[0].waitingFor == CodexSessionState.answerInTerminal,
                     "where no keys reach it, it is answered in MiniMax")
        send(tracker, "PostToolUse", bash.merging(["tool_response": ran]) { a, _ in a })
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].permission == nil && listed[0].phase == .generating, "a tool that ran was answered")
        // The replies the hook prints.
        suite.expect(decision(AgentMiniMax.reply(.allow)) as NSDictionary == ["behavior": "allow"]
                     && decision(AgentMiniMax.reply(.allowAlways)) as NSDictionary == ["behavior": "allow"]
                     && decision(AgentMiniMax.reply(.deny)) as NSDictionary
                        == ["behavior": "deny", "message": ClaudeHookMessage.denyMessage]
                     && AgentMiniMax.reply(.answer(["q": ["a"]])) == nil && AgentMiniMax.reply(.approvePlan(.auto)) == nil,
                     "allow and deny in Claude Code's words; nothing else goes through the hook")
        suite.expect(AgentMiniMax.holdLimit < TimeInterval(AgentMiniMax.permissionTimeout) && AgentMiniMax.holdLimit >= 5,
                     "held a little less than the ten seconds MiniMax gives its hook")
    }

    // MARK: Questions and plans

    static let questionInput: [String: Any] = [
        "mode": "questionnaire", "async": false,
        "steps": [["question": "Which color should the button be?", "header": "Color",
                   "options": [["label": "Blue", "description": "Calm"], ["label": "Green", "description": "Fresh"]]],
                  ["question": "Which checks should run?", "header": "Checks", "selectionMode": "multiple",
                   "options": [["label": "Lint"], ["label": "Tests"], ["label": "Build"]]]],
    ]

    static func waiting(_ request: String, plan: String? = nil) -> [String: Any] {
        var details: [String: Any] = ["waiting_for_user": true]
        if let plan { details["requestId"] = request; details["planPath"] = plan } else { details["request_id"] = request }
        return ["content": [["type": "text", "text": "Questionnaire is waiting for the local user."]], "details": details,
                "terminate": true]
    }

    static let tmux = ClaudeSessionHost.tmux(ClaudeTmuxPane(tmux: "/tmp/tmux-501/default,100,0", pane: "%1")!)

    static func questions(_ suite: TestSuite) {
        let question = tool("ask_user", questionInput, call: "call_5f246e5264")
        let tracker = AgentHookSessions()
        send(tracker, "UserPromptSubmit", ["prompt": "ask me"])
        send(tracker, "PreToolUse", question)
        suite.expect(T.snapshot(tracker).sessions[0].timeline.isEmpty, "the question's tool isn't listed as a tool")
        let post = AgentHookMessage.decode(envelope("PostToolUse", question.merging(["tool_response": waiting("ask_0d8cd05d9ce860ab7df13061")]) { a, _ in a }),
                                           now: now, policy: T.off)
        suite.expect(post?.waitID == "ask_0d8cd05d9ce860ab7df13061", "the request MiniMax waits on is named")
        send(tracker, "PostToolUse", question.merging(["tool_response": waiting("ask_0d8cd05d9ce860ab7df13061")]) { a, _ in a },
             policy: T.off)
        var listed = T.snapshot(tracker, host: tmux).sessions
        let asked = listed[0].permission
        suite.expect(listed[0].phase == .waitingPermission && asked?.requestID == "ask_0d8cd05d9ce860ab7df13061"
                     && asked?.questions.count == 2 && asked?.questions[0].options.map(\.label) == ["Blue", "Green"]
                     && asked?.questions[0].multiSelect == false && asked?.questions[1].multiSelect == true
                     && asked?.questions[0].header == "Color" && asked?.inAgentDialog == true,
                     "the questions show as a card, whatever the previews: \(asked as Any)")
        suite.expect(AgentMiniMax.waitsAfterStop(asked) && !AgentMiniMax.waitsAfterStop(nil),
                     "the Stop that follows is the dialog opening, which the service skips")
        suite.expect(T.snapshot(tracker).sessions[0].waitingFor == CodexSessionState.answerInTerminal,
                     "two questions, one a multiple choice, through Terminal's burst are answered in MiniMax")
        // The answer comes as the next prompt.
        send(tracker, "UserPromptSubmit", ["prompt": "<questionnaire-response>…</questionnaire-response>\n\nQ: Which color?\nA: Green"])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].permission == nil && listed[0].phase == .generating, "the answer carries the turn on")
        // A result that waits on nothing shows nothing.
        let quick = AgentHookMessage.decode(envelope("PostToolUse", question.merging(["tool_response": ["content": []]]) { a, _ in a }),
                                            now: now, policy: T.on)
        suite.expect(quick?.events.isEmpty == true && quick?.waitID == nil, "an answered question asks nothing: \(quick?.events as Any)")
        // A plan review, read from the plan file MiniMax names.
        let folder = FileManager.default.temporaryDirectory.appending(path: "mm-plan-\(UUID().uuidString)/artifacts")
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "plan.md")
        try? Data("# Add the button\n\n1. Add it\n2. Test it\n".utf8).write(to: file)
        let plan = tool("ExitPlanMode", [:], call: "call_bed456ecf1")
        let planned = AgentHookSessions()
        send(planned, "UserPromptSubmit", ["prompt": "plan it"])
        send(planned, "PreToolUse", plan)
        send(planned, "PostToolUse", plan.merging(["tool_response": waiting("ask_ef71f698d680e60567fc80a1", plan: file.path)]) { a, _ in a })
        let review = T.snapshot(planned, host: tmux).sessions[0].permission
        suite.expect(review?.tool == "ExitPlanMode" && review?.requestID == "ask_ef71f698d680e60567fc80a1"
                     && review?.summary == "Add the button" && review?.detail.contains("2. Test it") == true
                     && review?.inAgentDialog == true,
                     "the plan shows from its file: \(review as Any)")
        suite.expect(AgentMiniMax.planText("/etc/passwd") == nil && AgentMiniMax.planText(file.path) != nil,
                     "only a plan.md is read")
    }

    // MARK: Keys

    static func keys(_ suite: TestSuite) {
        let questions = AgentMiniMax.questions(in: questionInput) ?? []
        var asked = ClaudePermission(requestID: "ask_1", tool: ClaudeQuestion.tool, summary: nil, offersAlways: false, since: now,
                                     questions: questions)
        asked.inAgentDialog = true
        let gap = ClaudeTypingStep.wait(AgentMiniMax.keyGap)
        suite.expect(AgentMiniMax.keys(.answer(["Which color should the button be?": ["Green"],
                                                "Which checks should run?": ["Lint", "Build"]]), asked)
                     == [.keys([.digit(2)]), gap, .wait(0.3), .keys([.digit(1)]), gap, .keys([.digit(3)]), gap, .enter, gap, .wait(0.3)],
                     "a choice's number picks it and moves on; a multiple choice is ticked by numbers and sent with Return")
        let one = [questions[0]]
        var single = asked
        single = ClaudePermission(requestID: "ask_2", tool: ClaudeQuestion.tool, summary: nil, offersAlways: false, since: now,
                                  questions: one)
        single.inAgentDialog = true
        suite.expect(AgentMiniMax.keys(.answer(["Which color should the button be?": ["Purple"]]), single)
                     == [.keys([.digit(3)]), gap, .paste("Purple"), .wait(0.15), .enter, .wait(0.3)],
                     "a typed answer goes on Other…, the number after the choices")
        suite.expect(AgentMiniMax.keys(.deny, single) == [.keys([.escape]), gap, .enter, gap],
                     "Escape asks whether to cancel, Return says yes")
        suite.expect(AgentMiniMax.keys(.answer(["Which color should the button be?": ["Blue"]]), single, oneBurst: true)
                     == [.keys([.digit(1)])] && AgentMiniMax.keyable(single, oneBurst: true)
                     && !AgentMiniMax.keyable(asked, oneBurst: true) && AgentMiniMax.keyable(asked, oneBurst: false),
                     "Terminal's burst answers a single question by its number, nothing more")
        var tool = ClaudePermission(requestID: "r", tool: "Bash", summary: nil, offersAlways: false, since: now)
        suite.expect(AgentMiniMax.keys(.allow, tool) == nil && !AgentMiniMax.answeredByKeys(tool),
                     "a request the hook holds takes no keys")
        tool.inAgentDialog = true
        suite.expect(AgentMiniMax.keys(.allow, tool) == [.keys([.digit(1)])] && AgentMiniMax.keys(.allowAlways, tool) == [.keys([.digit(2)])]
                     && AgentMiniMax.keys(.deny, tool) == [.keys([.escape]), gap] && AgentMiniMax.keys(.deny, tool, oneBurst: true) == nil,
                     "its dialog: 1 allows, 2 always, Escape says no")
        let plan = AgentMiniMax.asked(plan: nil, request: "ask_3", cwd: nil, at: now)
        suite.expect(AgentMiniMax.keys(.approvePlan(.auto), plan) == [.enter] && AgentMiniMax.keys(.deny, plan) == [.keys([.escape]), gap]
                     && !AgentMiniMax.keyable(plan, oneBurst: true),
                     "a plan review: Return agrees, Escape skips; not through Terminal's burst")
    }

    // MARK: Store

    static func store(_ suite: TestSuite) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mm-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = AgentMiniMax.store(folder: folder)
        try? FileManager.default.createDirectory(at: db.deletingLastPathComponent(), withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [db.path, """
            CREATE TABLE questionnaire_requests (request_id TEXT PRIMARY KEY, session_id TEXT NOT NULL, status TEXT NOT NULL);
            INSERT INTO questionnaire_requests VALUES ('ask_a04189be0bb0b38656de9c4d', 'mvs_1', 'dismissed');
            INSERT INTO questionnaire_requests VALUES ('ask_ef71f698d680e60567fc80a1', 'mvs_1', 'answered');
            INSERT INTO questionnaire_requests VALUES ('ask_5fa3eae49e8413a670cd2ff6', 'mvs_1', 'pending');
            """]
        try? process.run()
        process.waitUntilExit()
        suite.expect(AgentMiniMax.closed("ask_a04189be0bb0b38656de9c4d", folder: folder)
                     && AgentMiniMax.closed("ask_ef71f698d680e60567fc80a1", folder: folder)
                     && !AgentMiniMax.closed("ask_5fa3eae49e8413a670cd2ff6", folder: folder)
                     && !AgentMiniMax.closed("ask_ffff", folder: folder)
                     && !AgentMiniMax.closed("ask_' OR 1=1 --", folder: folder)
                     && !AgentMiniMax.closed("ask_a04189be0bb0b38656de9c4d", folder: folder.appending(path: "none")),
                     "a dismissed question or a skipped plan is closed; a pending one, an unknown one or none isn't")
    }

    // MARK: Installer

    static func installer(_ suite: TestSuite) {
        let home = FileManager.default.temporaryDirectory.appending(path: "vs-minimax-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let manager = FileManager.default
        let socket = "/tmp/island's.sock"
        let bundle = "com.openbar.app.dev"
        let url = AgentMiniMax.hooks(home: home, environment: [:])
        suite.expect(url.path.hasSuffix("/.minimax/hooks.json")
                     && AgentMiniMax.hooks(home: home, environment: ["MINIMAX_DATA_DIR": "/m"]).path == "/m/hooks.json"
                     && AgentMiniMax.hooks(home: home, environment: ["MAVIS_DATA_DIR": "/v"]).path == "/v/hooks.json"
                     && AgentMiniMax.hooks(home: home, environment: ["MINIMAX_DATA_DIR": "/m", "MAVIS_DATA_DIR": "/v"]).path == "/m/hooks.json"
                     && AgentMiniMax.hooks(home: home, environment: ["MINIMAX_DATA_DIR": " "]) == url
                     && AgentHookInstaller.file(.minimax, folder: URL(fileURLWithPath: "/m"), bundle: bundle)?.path == "/m/hooks.json",
                     "its hooks.json, where MINIMAX_DATA_DIR or MAVIS_DATA_DIR move it")
        suite.expect(AgentHookInstaller.state(.minimax, home: home, socket: socket, bundle: bundle) == .missing, "no file, no hooks")

        try? AgentHookInstaller.install(.minimax, home: home, socket: socket, bundle: bundle, folder: home.appending(path: ".minimax"))
        var document = (try? ClaudeHookInstaller.read(url)) ?? [:]
        var hooks = document["hooks"] as? [String: Any] ?? [:]
        let pre = (hooks["PreToolUse"] as? [[String: Any]])?.first
        let start = (hooks["SessionStart"] as? [[String: Any]])?.first
        let permission = ((hooks["PermissionRequest"] as? [[String: Any]])?.first?["hooks"] as? [[String: Any]])?.first
        let handler = (pre?["hooks"] as? [[String: Any]])?.first
        suite.expect(document["enabled"] as? Bool == true && Set(hooks.keys) == Set(AgentMiniMax.events)
                     && pre?["matcher"] as? String == "*" && start?["matcher"] == nil
                     && handler?["type"] as? String == "command" && handler?["timeout"] as? Int == AgentHookInstaller.eventTimeout
                     && permission?["timeout"] as? Int == 10
                     && (handler?["command"] as? String)?.contains(#"{"openbar":"minimax","hook":"PreToolUse""#) == true
                     && (handler?["command"] as? String)?.hasSuffix("# openbar-hook com.openbar.app.dev") == true,
                     "every event, the file on, tools matched, the permission's ten seconds: \(document)")
        suite.expect(AgentHookInstaller.state(.minimax, home: home, socket: socket, bundle: bundle) == .installed, "it reads as installed")
        suite.expect(AgentHookInstaller.state(.minimax, home: home, socket: "/tmp/other.sock", bundle: bundle) == .outdated,
                     "another socket is older")
        try? AgentHookInstaller.remove(.minimax, home: home, bundle: bundle)
        document = (try? ClaudeHookInstaller.read(url)) ?? [:]
        suite.expect((document["hooks"] as? [String: Any])?.isEmpty == true,
                     "Remove takes the island's entries and leaves the hooks object MiniMax needs: \(document)")

        // The person's own hooks, with the file off: theirs stay, each off on its own, and a copy is kept first.
        let other = home.appending(path: "other")
        let mine = AgentMiniMax.hooks(home: other, environment: [:])
        try? manager.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#.utf8).write(to: mine)
        try? AgentHookInstaller.install(.minimax, home: other, socket: socket, bundle: bundle, folder: mine.deletingLastPathComponent())
        document = (try? ClaudeHookInstaller.read(mine)) ?? [:]
        hooks = document["hooks"] as? [String: Any] ?? [:]
        let stops = hooks["Stop"] as? [[String: Any]] ?? []
        let theirs = (stops.first?["hooks"] as? [[String: Any]])?.first
        let backups = ((try? manager.contentsOfDirectory(atPath: mine.deletingLastPathComponent().path)) ?? [])
            .filter { $0.hasPrefix("hooks.json.") }
        suite.expect(document["enabled"] as? Bool == true && stops.count == 2 && theirs?["command"] as? String == "say done"
                     && theirs?["enabled"] as? Bool == false && !backups.isEmpty,
                     "the island's go after the person's own, which stay off as they were, with a copy kept: \(stops), \(backups)")
        // With the file on already, the person's hooks are left as they are.
        let on = home.appending(path: "on")
        let theirsOn = AgentMiniMax.hooks(home: on, environment: [:])
        try? manager.createDirectory(at: theirsOn.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(#"{"enabled":true,"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#.utf8).write(to: theirsOn)
        try? AgentHookInstaller.install(.minimax, home: on, socket: socket, bundle: bundle, folder: theirsOn.deletingLastPathComponent())
        let kept = ((((try? ClaudeHookInstaller.read(theirsOn))?["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])?.first?["hooks"]
            as? [[String: Any]])?.first
        suite.expect(kept?["command"] as? String == "say done" && kept?["enabled"] == nil, "a file already on keeps the person's hooks on")
        try? AgentHookInstaller.remove(.minimax, home: other, bundle: bundle, folder: mine.deletingLastPathComponent())
        document = (try? ClaudeHookInstaller.read(mine)) ?? [:]
        hooks = document["hooks"] as? [String: Any] ?? [:]
        suite.expect(Set(hooks.keys) == ["Stop"] && (hooks["Stop"] as? [[String: Any]])?.count == 1,
                     "Remove leaves only the person's own: \(hooks)")
    }

    // MARK: Presence and names

    static func presence(_ suite: TestSuite) {
        let home = URL(fileURLWithPath: "/Users/someone")
        suite.expect(AgentHookInstaller.isPresent(.minimax, home: home, path: "/opt/node/bin",
                                                  isExecutable: { $0 == "/opt/node/bin/mcode" }, exists: { _ in false })
                     && AgentHookInstaller.isPresent(.minimax, home: home, path: nil,
                                                     isExecutable: { $0 == "/Users/someone/.minimax-code/bin/mcode" }, exists: { _ in false })
                     && AgentHookInstaller.isPresent(.minimax, home: home, path: nil, isExecutable: { _ in false },
                                                     exists: { $0 == "/Users/someone/.minimax-code/bin" })
                     && !AgentHookInstaller.isPresent(.minimax, home: home, path: nil, isExecutable: { _ in false },
                                                      exists: { $0.hasSuffix(".minimax") }),
                     "found by its command or its installer's folder, never by ~/.minimax alone")
        let provider = ClaudeSessionProvider.minimax
        suite.expect(provider.displayName == "MiniMax Code CLI" && provider.shortName == "MiniMax"
                     && ClaudeSessionProvider.hookAgents.contains(.minimax) && provider.answersPermissions
                     && provider.reportsThroughHooks && !provider.takesRepliesDirectly && provider.installsHooks
                     && AgentCLI.command(.minimax) == "mcode" && AgentCLI.startArguments(.minimax, prompt: "go") == ["--", "go"]
                     && AgentCLI.startsWithPrompt(.minimax) && AgentHookInstaller.foldersByHand.contains(.minimax),
                     "named, listed last, answered here, started with its first prompt")
        let text = FeatureStrings.notchClaudeSessions(.enUS)
        suite.expect(text.agentHint(.minimax).contains("~/.minimax/hooks.json")
                     && text.answerIn(.minimax) == "Answer this one in MiniMax Code CLI."
                     && NotchClaudeSessionsSupport.agentKey(.minimax) == DefaultsKey.notchSessionsAgentMiniMax,
                     "its hint, where it is answered, and its own switch")
        suite.expect(provider.character == .minimax && ClawdCharacter.minimax.favouredShell == .rose
                     && NotchHookAgentMarkPaths.mark(.minimax) != nil
                     && AgentHookInstaller.hookFile(.minimax, home: home, bundle: "b")?.wholeFile == false
                     && AgentHookInstaller.agentFolder(.minimax, home: home, environment: [:])?.path == "/Users/someone/.minimax",
                     "its own figure, shell, mark and shared hooks file")
    }
}
