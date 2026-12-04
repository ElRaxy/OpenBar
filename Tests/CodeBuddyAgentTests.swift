// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// CodeBuddy in the Sessions list (#319): what its hooks send (payloads
/// copied from CodeBuddy Code 2.188.1 runs), the sessions kept from them,
/// the tool request its hook holds for the island, the question and plan
/// read from its transcript and answered by keys in its own dialog, a no
/// given in that dialog, the IDE's agent, the island's entries in its
/// settings, and how it is found and named.
enum CodeBuddyAgentTests {
    static func run(_ suite: TestSuite) {
        suite.run("codebuddy: hooks") { hooks(suite) }
        suite.run("codebuddy: permissions") { permissions(suite) }
        suite.run("codebuddy: questions and plans") { questions(suite) }
        suite.run("codebuddy: keys") { keys(suite) }
        suite.run("codebuddy: transcript") { transcript(suite) }
        suite.run("codebuddy: IDE") { ide(suite) }
        suite.run("codebuddy: installer") { installer(suite) }
        suite.run("codebuddy: presence and names") { presence(suite) }
    }

    typealias T = AgentHookSessionTests
    static var now: Date { T.now }

    static let session = "01a23c46-d717-75a9-bdfc-3938a98b02c9"
    static let transcriptPath = "/Users/a/.codebuddy/projects/Users-a-code-rocket/\(session).jsonl"

    /// The fields CodeBuddy Code's hook input carries for every event.
    static func common(_ event: String, _ extra: [String: Any] = [:], client: String = "CLI") -> [String: Any] {
        var json: [String: Any] = [
            "session_id": session, "transcript_path": transcriptPath, "cwd": "/Users/a/code/rocket",
            "hook_event_name": event, "agent_type": "cli", "permission_mode": "default", "client": client,
            "version": "2.188.1", "generation_id": "01a23c4c798e7db2ab53fdbd43db7f8a", "model": "default-model",
        ]
        for (key, value) in extra { json[key] = value }
        return json
    }

    static func tool(_ name: String, _ input: [String: Any], call: String = "call_4595ffd3ba") -> [String: Any] {
        ["tool_name": name, "tool_input": input, "call_id": call, "tool_use_id": call]
    }

    static func envelope(_ event: String, _ extra: [String: Any] = [:], client: String = "CLI") -> Data {
        T.envelope("codebuddy", hook: event, pid: 81981, common(event, extra, client: client))
    }

    static func send(_ tracker: AgentHookSessions, _ event: String, _ extra: [String: Any] = [:], client: String = "CLI",
                     policy: ClaudeContentPolicy = T.on, at date: Date = now) {
        T.feed(tracker, envelope(event, extra, client: client), policy: policy, at: date)
    }

    static let bash = tool("Bash", ["command": "touch danger.txt", "description": "Run the command"])

    static func note(_ tool: String) -> [String: Any] {
        ["message": "needs your permission to use \(tool)", "notification_type": "permission_prompt", "title": "CodeBuddy Code"]
    }

    // MARK: Hooks

    static func hooks(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, "SessionStart", ["source": "startup"])
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed.count == 1 && listed[0].id == "codebuddy:\(session)" && listed[0].provider == .codebuddy
                     && listed[0].project == "rocket" && listed[0].phase == .idle && listed[0].model == "Auto",
                     "a session start lists it idle in its folder, its Auto model named so: \(listed)")
        send(tracker, "UserPromptSubmit", ["prompt": "run touch danger.txt", "is_internal_continuation": false, "model": "hy3"])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .generating && listed[0].chat.map(\.text) == ["run touch danger.txt"]
                     && listed[0].model == "hy3",
                     "a prompt opens a turn, its text with previews, the model it runs on: \(listed[0].model as Any)")
        let hidden = AgentHookSessions()
        send(hidden, "UserPromptSubmit", ["prompt": "secret plan"], policy: T.off)
        suite.expect(T.snapshot(hidden, previews: false).sessions.first?.chat.isEmpty == true,
                     "without previews the prompt isn't kept")
        send(tracker, "PreToolUse", bash)
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .runningTool && listed[0].currentTool?.name == "Bash"
                     && listed[0].currentTool?.id == "call_4595ffd3ba",
                     "a tool runs under its call id: \(listed[0].timeline)")
        send(tracker, "PostToolUse", bash.merging(["tool_response": ["stdout": ""]]) { a, _ in a })
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .generating && listed[0].timeline.first?.finished != nil, "it ran")
        send(tracker, "Stop", ["stop_hook_active": false, "stop_reason": "completed",
                               "last_assistant_message": "Done. Tool said: Exit Code: 0"])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .finished && listed[0].lastText == "Done. Tool said: Exit Code: 0",
                     "Stop ends the turn with its reply: \(listed[0].phase)")
        send(tracker, "UserPromptSubmit", ["prompt": "slow"])
        send(tracker, "Stop", ["stop_reason": "cancelled", "last_assistant_message": ""])
        suite.expect(T.snapshot(tracker).sessions[0].phase != .generating, "Escape mid-turn stops it too")
        send(tracker, "UserPromptSubmit", ["prompt": "x"])
        send(tracker, "StopFailure", ["error": "rate limited"])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .idle, "a turn an error ended isn't finished: \(listed[0].phase)")
        send(tracker, "SessionEnd", ["reason": "exit"])
        suite.expect(T.snapshot(tracker).sessions.isEmpty, "SessionEnd takes it off")
        // Its auth note at start names no session.
        let auth = AgentHookMessage.decode(T.envelope("codebuddy", hook: "Notification", [
            "transcript_path": "", "cwd": "/w", "hook_event_name": "Notification", "message": "auth_success: x",
            "notification_type": "auth_success",
        ]), now: now, policy: T.on)
        suite.expect(auth?.events.isEmpty == true, "a note with no session is no session")
    }

    // MARK: Permissions

    static func decision(_ data: Data?) -> [String: Any] {
        let json = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
        let output = json["hookSpecificOutput"] as? [String: Any]
        return output?["hookEventName"] as? String == "PermissionRequest" ? output?["decision"] as? [String: Any] ?? [:] : [:]
    }

    static func permissions(_ suite: TestSuite) {
        let request = envelope("PermissionRequest", bash.merging(["permission_suggestions": [[
            "rule": ["toolName": "Bash"], "behavior": "allow", "destination": "session", "label": "Allow Bash for this session",
        ]]]) { a, _ in a })
        suite.expect(AgentHookMessage.waits(request), "its permission hook waits for the island's answer")
        suite.expect(!AgentHookMessage.waits(envelope("PreToolUse", bash)) && !AgentHookMessage.waits(envelope("Notification", note("Bash"))),
                     "every other hook is let go at once")
        let decoded = AgentHookMessage.decode(request, now: now, policy: T.off)
        guard let decoded, let held = decoded.events.compactMap({ event -> ClaudePermission? in
            if case .heldPermission(let p) = event.kind { return p } else { return nil }
        }).first else {
            return suite.expect(false, "a tool's request is held: \(decoded?.events as Any)")
        }
        suite.expect(decoded.permission?.session == session && decoded.permission?.request == held.requestID
                     && held.tool == "Bash" && held.detail == "touch danger.txt" && held.content?.complete == true
                     && !held.offersAlways && held.planModes.isEmpty && !held.inAgentDialog,
                     "the request shows its command whatever the previews, and never offers Always: \(held)")
        let tracker = AgentHookSessions()
        send(tracker, "UserPromptSubmit", ["prompt": "go"])
        send(tracker, "PreToolUse", bash)
        T.feed(tracker, request)
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .waitingPermission && listed[0].permission?.tool == "Bash" && listed[0].waitingFor == nil,
                     "the session waits on the island's card: \(listed[0].phase)")
        // Opened: the island lets the hook go and CodeBuddy shows its dialog, which keys answer.
        // (The service drops the dialog's own note while the card is up.)
        tracker.moveToDialog("codebuddy:\(session)", request: listed[0].permission?.requestID ?? "")
        let tmux = ClaudeSessionHost.tmux(ClaudeTmuxPane(tmux: "/tmp/tmux-501/default,100,0", pane: "%1")!)
        listed = T.snapshot(tracker, host: tmux).sessions
        suite.expect(listed[0].permission?.inAgentDialog == true && listed[0].waitingFor == nil,
                     "its dialog keeps the card, answered by keys: \(listed[0].waitingFor as Any)")
        suite.expect(T.snapshot(tracker, host: .app("com.apple.Safari")).sessions[0].waitingFor == CodexSessionState.answerInTerminal
                     && T.snapshot(tracker).sessions[0].waitingFor == CodexSessionState.answerInTerminal,
                     "where no keys reach it, or only Terminal's burst, it is answered in CodeBuddy")
        send(tracker, "PostToolUse", bash)
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].permission == nil && listed[0].phase == .generating, "a tool that ran was answered")
        // An edit's request carries its diff, as Claude Code's does.
        let edit = AgentHookMessage.decode(envelope("PermissionRequest", tool("Edit", [
            "file_path": "/Users/a/code/rocket/a.ts", "old_string": "let a = 1", "new_string": "let a = 2",
        ])), now: now, policy: T.on)
        let change = edit?.events.compactMap { event -> ClaudePermission? in
            if case .heldPermission(let p) = event.kind { return p } else { return nil }
        }.first
        suite.expect(change?.tool == "Edit" && change?.diffs.isEmpty == false, "an edit shows what it changes")
        // A dialog with no card waits in CodeBuddy.
        let waiting = AgentHookSessions()
        send(waiting, "UserPromptSubmit", ["prompt": "go"])
        send(waiting, "Notification", note("Bash"))
        suite.expect(T.snapshot(waiting).sessions[0].waitingFor == CodexSessionState.answerInTerminal
                     && T.snapshot(waiting).sessions[0].phase == .waitingInput,
                     "a dialog only CodeBuddy shows says to answer there")
        // The replies the hook prints.
        suite.expect(decision(AgentCodeBuddy.reply(.allow)) as NSDictionary == ["behavior": "allow"]
                     && decision(AgentCodeBuddy.reply(.allowAlways)) as NSDictionary == ["behavior": "allow"]
                     && decision(AgentCodeBuddy.reply(.deny)) as NSDictionary
                        == ["behavior": "deny", "message": ClaudeHookMessage.denyMessage]
                     && AgentCodeBuddy.reply(.answer(["q": ["a"]])) == nil && AgentCodeBuddy.reply(.approvePlan(.auto)) == nil,
                     "allow and deny in Claude Code's words; nothing else goes through the hook")
        suite.expect(AgentCodeBuddy.holdLimit < TimeInterval(ClaudeHookInstaller.permissionTimeout) && AgentCodeBuddy.holdLimit > 60,
                     "held almost as long as its hook may wait, which CodeBuddy doesn't cap")
    }

    // MARK: Questions and plans

    static let questionCall: [String: Any] = [
        "type": "function_call", "callId": "call_671ca7729c", "name": "AskUserQuestion", "sessionId": session,
        "arguments": #"{"questions": [{"question": "Which color should the button be?", "header": "Color", "multiSelect": false, "options": [{"label": "Blue", "description": "Calm"}, {"label": "Green", "description": "Fresh"}]}]}"#,
    ]

    static func writeTranscript(_ records: [[String: Any]]) -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "codebuddy-\(UUID().uuidString).jsonl")
        let lines = records.compactMap { (try? JSONSerialization.data(withJSONObject: $0)).flatMap { String(data: $0, encoding: .utf8) } }
        try? Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }

    static func questions(_ suite: TestSuite) {
        let noted = AgentHookMessage.decode(envelope("Notification", note("AskUserQuestion")), now: now, policy: T.on)
        suite.expect(noted?.dialogTool == "AskUserQuestion" && noted?.transcript == transcriptPath
                     && noted?.events.contains { $0.kind == .question } == true,
                     "a question's note names it, for the service to read: \(noted?.dialogTool as Any)")
        suite.expect(AgentHookMessage.decode(envelope("Notification", note("Bash")), now: now, policy: T.on)?.dialogTool == nil,
                     "a tool's note names no question")
        suite.expect(AgentCodeBuddy.notedTool("needs your permission to use ExitPlanMode") == "ExitPlanMode"
                     && AgentCodeBuddy.notedTool("Claude needs your attention") == nil && AgentCodeBuddy.notedTool(nil) == nil,
                     "the tool is the note's last word")
        let log = writeTranscript([
            ["type": "message", "role": "user", "content": [["type": "input_text", "text": "ask"]]],
            ["type": "file-history-snapshot", "messageId": "m"],
            questionCall,
        ])
        defer { try? FileManager.default.removeItem(at: log) }
        guard let asked = AgentCodeBuddy.asked("AskUserQuestion", transcript: log.path, cwd: "/w", at: now) else {
            return suite.expect(false, "the question is read from the transcript")
        }
        suite.expect(asked.requestID == "call_671ca7729c" && asked.questions.count == 1
                     && asked.questions[0].options.map(\.label) == ["Blue", "Green"] && asked.inAgentDialog
                     && asked.summary == "Which color should the button be?" && !asked.offersAlways,
                     "its question and choices, answered in CodeBuddy's dialog: \(asked)")
        suite.expect(AgentCodeBuddy.asked("AskUserQuestion", transcript: "/nope", cwd: nil, at: now) == nil
                     && AgentCodeBuddy.asked("Bash", transcript: log.path, cwd: nil, at: now) == nil,
                     "nothing to read, or a tool that isn't asked in its dialog, gives no card")
        let tracker = AgentHookSessions()
        send(tracker, "UserPromptSubmit", ["prompt": "ask"])
        tracker.ingest(AgentHookEvent(provider: .codebuddy, sessionID: session, pid: 81981, cwd: "/w", date: now,
                                      kind: .permission(asked)), now: now)
        let tmux = ClaudeSessionHost.tmux(ClaudeTmuxPane(tmux: "/tmp/tmux-501/default,100,0", pane: "%1")!)
        var listed = T.snapshot(tracker, host: tmux).sessions
        suite.expect(listed[0].phase == .waitingPermission && listed[0].permission?.questions.count == 1 && listed[0].waitingFor == nil,
                     "the card shows the question where keys reach the terminal")
        suite.expect(T.snapshot(tracker, host: .terminal(tty: "/dev/ttys001")).sessions[0].permission == nil,
                     "Terminal's one burst of keys can't pick a choice: answered in CodeBuddy")
        suite.expect(T.snapshot(tracker, host: .tmux(ClaudeTmuxPane(tmux: "/tmp/tmux-501/default,100,0", pane: "%1")!)).sessions[0].permission != nil,
                     "tmux takes keys one by one")
        // Its own hooks for the question come once it was answered.
        let question = tool("AskUserQuestion", ["questions": []], call: "call_671ca7729c")
        send(tracker, "PreToolUse", question)
        send(tracker, "PostToolUse", question)
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].permission == nil && listed[0].timeline.isEmpty,
                     "answered in CodeBuddy: the card goes, the question isn't a tool run: \(listed[0].timeline)")
        // A plan, its text from the call or from the plan file CodeBuddy wrote.
        let folder = FileManager.default.temporaryDirectory.appending(path: "cb-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let project = folder.appending(path: "projects/Users-a-code-rocket")
        try? FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: folder.appending(path: "plans"), withIntermediateDirectories: true)
        try? Data("## Plan\n\n1. Add a button.".utf8).write(to: folder.appending(path: "plans/plan-x.md"))
        let planLog = project.appending(path: "\(session).jsonl")
        try? Data((#"{"type":"function_call","callId":"call_ab","name":"ExitPlanMode","arguments":"{}"}"# + "\n").utf8).write(to: planLog)
        let plan = AgentCodeBuddy.asked("ExitPlanMode", transcript: planLog.path, cwd: "/w", at: now)
        suite.expect(plan?.tool == "ExitPlanMode" && plan?.detail.contains("Add a button") == true && plan?.inAgentDialog == true
                     && plan?.planModes.isEmpty == true,
                     "a plan reads its plan file, with no mode to pick: \(plan as Any)")
        try? Data((#"{"type":"function_call","callId":"call_ab","name":"ExitPlanMode","arguments":"{\"plan\":\"1. Ship it\"}"}"# + "\n").utf8)
            .write(to: planLog)
        suite.expect(AgentCodeBuddy.asked("ExitPlanMode", transcript: planLog.path, cwd: "/w", at: now)?.detail.contains("Ship it") == true,
                     "or the plan its call carries")
    }

    // MARK: Keys

    static func apart(_ keys: [ClaudeKey?]) -> [ClaudeTypingStep] {
        keys.flatMap { key -> [ClaudeTypingStep] in [key.map { .keys([$0]) } ?? .enter, .wait(AgentCodeBuddy.keyGap)] }
    }

    static func keys(_ suite: TestSuite) {
        let question = "Which color should the button be?"
        let asked = ClaudePermission(requestID: "c", tool: "AskUserQuestion", summary: nil, offersAlways: false, since: now,
                                     questions: [ClaudeQuestion(question: question, options: [.init(label: "Blue"), .init(label: "Green")])])
        suite.expect(AgentCodeBuddy.keys(.answer([question: ["Blue"]]), asked) == apart([nil]) + [.wait(0.3), .enter]
                     && AgentCodeBuddy.keys(.answer([question: ["Green"]]), asked) == apart([.down, nil]) + [.wait(0.3), .enter],
                     "a choice is reached with arrows and taken with Return, then the review's Submit")
        suite.expect(AgentCodeBuddy.keys(.answer([question: ["Purple"]]), asked)
                     == apart([.down, .down]) + [.paste("Purple"), .wait(0.15), .enter, .wait(0.3), .enter],
                     "a typed answer goes on Type something, after the choices")
        suite.expect(AgentCodeBuddy.keys(.deny, asked) == apart([.escape]) && AgentCodeBuddy.keys(.allow, asked) == nil
                     && AgentCodeBuddy.keys(.answer([:]), asked) == nil,
                     "Skip is Escape; a question is answered, never allowed or left empty")
        suite.expect(AgentCodeBuddy.keys(.answer([question: ["Blue"]]), asked, oneBurst: true) == nil
                     && !AgentCodeBuddy.keyable(asked, oneBurst: true) && AgentCodeBuddy.keyable(asked, oneBurst: false),
                     "CodeBuddy reads one key a burst: Terminal can't answer a question")
        let checks = ClaudeQuestion(question: "Which checks should run?",
                                    options: [.init(label: "Lint"), .init(label: "Tests"), .init(label: "Build")], multiSelect: true)
        suite.expect(AgentCodeBuddy.questionKeys(["Which checks should run?": ["Build"]], [checks])
                     == apart([.down, .down, nil, .down, .down, nil]) + [.wait(0.3), .enter]
                     && AgentCodeBuddy.questionKeys(["Which checks should run?": ["Lint", "Build"]], [checks])
                     == apart([nil, .down, .down, nil, .down, .down, nil]) + [.wait(0.3), .enter],
                     "ticks take Return, Submit two below the last choice moves on")
        suite.expect(AgentCodeBuddy.questionKeys(["Which checks should run?": ["Mine"]], [checks]) == nil,
                     "a typed answer among ticks isn't one the keys can give")
        let size = ClaudeQuestion(question: "Which size?", options: [.init(label: "Small"), .init(label: "Large")])
        suite.expect(AgentCodeBuddy.questionKeys([question: ["Green"], "Which size?": ["Large"]],
                                                 [asked.questions[0], size])
                     == apart([.down, nil]) + [.wait(0.3)] + apart([.down, nil]) + [.wait(0.3), .enter]
                     && AgentCodeBuddy.questionKeys([question: ["Green"]], [asked.questions[0], size]) == nil,
                     "several questions in turn, then one Submit; none left out")
        let plan = ClaudePermission(requestID: "p", tool: "ExitPlanMode", summary: nil, offersAlways: false, since: now)
        suite.expect(AgentCodeBuddy.keys(.allow, plan) == [.keys([.digit(1)])]
                     && AgentCodeBuddy.keys(.approvePlan(.manual), plan) == [.keys([.digit(1)])]
                     && AgentCodeBuddy.keys(.deny, plan) == [.keys([.digit(2)])]
                     && AgentCodeBuddy.keys(.allow, plan, oneBurst: true) == nil
                     && AgentCodeBuddy.keyable(plan, oneBurst: false) && !AgentCodeBuddy.keyable(plan, oneBurst: true),
                     "a plan: 1 goes ahead, 2 keeps planning; Terminal's burst takes no number")
        var tool = ClaudePermission(requestID: "t", tool: "Bash", summary: nil, offersAlways: false, since: now)
        suite.expect(AgentCodeBuddy.keys(.allow, tool) == nil && !AgentCodeBuddy.answeredByKeys(tool),
                     "a held tool's request goes through its hook")
        tool.inAgentDialog = true
        suite.expect(AgentCodeBuddy.keys(.allow, tool) == [.keys([.digit(1)])]
                     && AgentCodeBuddy.keys(.allowAlways, tool) == [.keys([.digit(2)])]
                     && AgentCodeBuddy.keys(.deny, tool) == [.keys([.digit(3)])]
                     && AgentCodeBuddy.keys(.deny, tool, oneBurst: true) == nil && !AgentCodeBuddy.keyable(tool, oneBurst: true),
                     "let go to its dialog: 1 yes, 2 for the session, 3 no; in Terminal it is answered in CodeBuddy")
    }

    // MARK: Transcript

    static func transcript(_ suite: TestSuite) {
        let declined = writeTranscript([
            ["type": "function_call", "callId": "call_cf", "name": "Bash", "arguments": #"{"command":"touch d2.txt"}"#],
            ["type": "function_call_result", "callId": "call_cf", "name": "Bash", "status": "incomplete",
             "output": ["type": "text", "text": "The user declined this tool use."]],
            ["type": "file-history-snapshot", "messageId": "m"],
        ])
        let ran = writeTranscript([
            ["type": "function_call", "callId": "call_0f", "name": "Bash", "arguments": #"{"command":"touch d3.txt"}"#],
            ["type": "function_call_result", "callId": "call_0f", "name": "Bash", "status": "completed"],
        ])
        let asking = writeTranscript([questionCall])
        let answered = writeTranscript([
            ["type": "function_call_result", "callId": "call_0f", "name": "Bash", "status": "incomplete"],
            ["type": "message", "role": "assistant", "status": "completed", "content": [["type": "output_text", "text": "ok"]]],
        ])
        defer { [declined, ran, asking, answered].forEach { try? FileManager.default.removeItem(at: $0) } }
        suite.expect(AgentCodeBuddy.declined(transcript: declined.path) && !AgentCodeBuddy.declined(transcript: ran.path)
                     && !AgentCodeBuddy.declined(transcript: asking.path) && !AgentCodeBuddy.declined(transcript: answered.path)
                     && !AgentCodeBuddy.declined(transcript: "/nope"),
                     "a no in its dialog is a last call's incomplete result, and nothing after it")
        let tracker = AgentHookSessions()
        send(tracker, "UserPromptSubmit", ["prompt": "go"])
        send(tracker, "Notification", note("Bash"))
        tracker.ingest(AgentHookEvent(provider: .codebuddy, sessionID: session, pid: 81981, cwd: "/w", date: now,
                                      kind: .stopped(lastText: nil, failed: false)), now: now)
        suite.expect(T.snapshot(tracker).sessions[0].phase != .waitingInput, "the turn the no ended stops waiting")
        // The transcript found again by the session's id.
        let folder = FileManager.default.temporaryDirectory.appending(path: "cb-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "projects/private-tmp-proj/\(session).jsonl")
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("{}\n".utf8).write(to: file)
        suite.expect(AgentCodeBuddy.transcript(session, folder: folder) == file.path
                     && AgentCodeBuddy.transcript("other", folder: folder) == nil,
                     "a session's transcript, by its id")
        // A cut first line at the window's edge isn't read as a record.
        let big = FileManager.default.temporaryDirectory.appending(path: "cb-big-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: big) }
        let filler = String(repeating: "x", count: 70_000)
        try? Data((#"{"type":"message","text":""# + filler + "\"}\n"
                   + #"{"type":"function_call_result","status":"incomplete"}"# + "\n").utf8).write(to: big)
        suite.expect(AgentCodeBuddy.declined(transcript: big.path) && AgentCodeBuddy.tail(big.path, limit: 100).count == 1,
                     "only whole records from the transcript's end")
    }

    // MARK: IDE

    static func ide(_ suite: TestSuite) {
        // The IDE's agent, as its hooks name it (CodeBuddy IDE 4.12.2).
        let client = "CodeBuddyIDE"
        let tracker = AgentHookSessions()
        send(tracker, "SessionStart", client: client)
        send(tracker, "UserPromptSubmit", ["prompt": "go"], client: client)
        var listed = T.snapshot(tracker, host: .app("com.tencent.codebuddy")).sessions
        suite.expect(listed[0].editor == "CodeBuddy" && listed[0].phase == .generating,
                     "the IDE's agent is listed, in its editor: \(listed[0].editor as Any)")
        let noted = AgentHookMessage.decode(envelope("Notification", note("AskUserQuestion"), client: client), now: now, policy: T.on)
        suite.expect(noted?.dialogTool == nil, "the IDE's question isn't read: the IDE asks it")
        send(tracker, "Notification", note("Bash"), client: client)
        listed = T.snapshot(tracker, host: .app("com.tencent.codebuddy")).sessions
        suite.expect(listed[0].waitingFor == CodexSessionState.answerInTerminal && listed[0].permission == nil,
                     "what the IDE asks is answered in the IDE")
        // Even with a card, nothing is typed into the IDE's agent.
        tracker.ingest(AgentHookEvent(provider: .codebuddy, sessionID: session, pid: 81981, cwd: "/w", date: now,
                                      kind: .heldPermission(ClaudePermission(requestID: "r", tool: "Bash", summary: nil,
                                                                             offersAlways: false, since: now))), now: now)
        suite.expect(T.snapshot(tracker, host: .tmux(ClaudeTmuxPane(tmux: "/s,100,0", pane: "%1")!)).sessions[0].permission == nil,
                     "an IDE session's request is never answered from here")
        let text = FeatureStrings.notchClaudeSessions(.enUS)
        listed = T.snapshot(tracker).sessions
        suite.expect(text.replyUnavailable(for: listed[0]).contains("CodeBuddy")
                     && !NotchClaudeSessionsSupport.repliesReach(listed[0]),
                     "replies are written in the IDE")
        suite.expect(ClaudeIDE.find("com.tencent.codebuddy")?.name == "CodeBuddy"
                     && ClaudeTerminalApps.name(of: "com.tencent.codebuddy") == "CodeBuddy",
                     "its integrated terminal is one the bridge reaches, and Open names it")
        // Its tool hooks name the root as their folder: the prompt's folder stays.
        let rooted = AgentHookMessage.decode(envelope("PreToolUse", tool("Bash", ["command": "ls"]).merging(["cwd": "/"]) { _, b in b },
                                                      client: client), now: now, policy: T.on)
        suite.expect(rooted?.events.allSatisfy { $0.cwd == nil } == true, "the root is no folder")
        // Its question shows and returns at once, both tool hooks together; the answer is the next prompt.
        let asking = AgentHookSessions()
        send(asking, "UserPromptSubmit", ["prompt": "ask me"], client: client)
        let question = tool("ask_followup_question", ["title": "Which size?"], call: "q1")
        send(asking, "PreToolUse", question, client: client)
        send(asking, "PostToolUse", question.merging(["tool_response": ["type": "multi_question_result"]]) { a, _ in a }, client: client)
        listed = T.snapshot(asking, host: .app("com.tencent.codebuddy")).sessions
        suite.expect(listed[0].phase == .waitingInput && listed[0].waitingFor == CodexSessionState.answerInTerminal
                     && listed[0].timeline.isEmpty,
                     "the IDE's question waits on the person, in the IDE: \(listed[0].phase)")
        send(asking, "UserPromptSubmit", ["prompt": "Small"], client: client)
        suite.expect(T.snapshot(asking).sessions[0].phase == .generating, "the answer, the next prompt, carries on")
        let quiet = AgentHookSessions()
        send(quiet, "UserPromptSubmit", ["prompt": "go"], client: client)
        send(quiet, "Stop", [:], client: client)
        quiet.prune(now: now.addingTimeInterval(AgentHookSessions.quietFor + 1), alive: { _ in true })
        suite.expect(quiet.entries.isEmpty, "a quiet IDE conversation leaves the list, its process outliving it")
    }

    // MARK: Installer

    static func installer(_ suite: TestSuite) {
        let home = FileManager.default.temporaryDirectory.appending(path: "vs-codebuddy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let manager = FileManager.default
        let socket = "/tmp/island's.sock"
        let bundle = "com.openbar.app.dev"
        let url = AgentCodeBuddy.settings(home: home, environment: [:])
        suite.expect(url.path.hasSuffix("/.codebuddy/settings.json")
                     && AgentCodeBuddy.settings(home: home, environment: ["CODEBUDDY_CONFIG_DIR": "/c"]).path == "/c/settings.json"
                     && AgentCodeBuddy.settings(home: home, environment: ["CODEBUDDY_CONFIG_DIR": " "]) == url
                     && AgentHookInstaller.file(.codebuddy, folder: URL(fileURLWithPath: "/c"), bundle: bundle)?.path == "/c/settings.json",
                     "its settings, where CODEBUDDY_CONFIG_DIR moves them")
        suite.expect(AgentHookInstaller.state(.codebuddy, home: home, socket: socket, bundle: bundle) == .missing, "no file, no hooks")

        try? AgentHookInstaller.install(.codebuddy, home: home, socket: socket, bundle: bundle, folder: home.appending(path: ".codebuddy"))
        var settings = (try? ClaudeHookInstaller.read(url)) ?? [:]
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        let pre = (hooks["PreToolUse"] as? [[String: Any]])?.first
        let start = (hooks["SessionStart"] as? [[String: Any]])?.first
        let permission = ((hooks["PermissionRequest"] as? [[String: Any]])?.first?["hooks"] as? [[String: Any]])?.first
        let handler = (pre?["hooks"] as? [[String: Any]])?.first
        suite.expect(Set(hooks.keys) == Set(AgentCodeBuddy.events) && pre?["matcher"] as? String == "*" && start?["matcher"] == nil
                     && handler?["type"] as? String == "command" && handler?["timeout"] as? Int == AgentHookInstaller.eventTimeout
                     && permission?["timeout"] as? Int == ClaudeHookInstaller.permissionTimeout
                     && (handler?["command"] as? String)?.contains(#"{"openbar":"codebuddy","hook":"PreToolUse""#) == true
                     && (handler?["command"] as? String)?.hasSuffix("# openbar-hook com.openbar.app.dev") == true,
                     "every event, tools matched, the permission's wait in seconds: \(hooks)")
        suite.expect(AgentHookInstaller.state(.codebuddy, home: home, socket: socket, bundle: bundle) == .installed, "it reads as installed")
        suite.expect(AgentHookInstaller.state(.codebuddy, home: home, socket: "/tmp/other.sock", bundle: bundle) == .outdated,
                     "another socket is older")
        try? AgentHookInstaller.remove(.codebuddy, home: home, bundle: bundle)
        settings = (try? ClaudeHookInstaller.read(url)) ?? [:]
        suite.expect((settings["hooks"] as? [String: Any] ?? [:]).isEmpty, "Remove takes the island's entries: \(settings)")

        // The person's own settings: their keys and hooks stay, and a copy is kept first.
        let other = home.appending(path: "other")
        let mine = AgentCodeBuddy.settings(home: other, environment: [:])
        try? manager.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(#"{"model":"hy3","env":{"CODEBUDDY_TELEMETRY":"0"},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#.utf8)
            .write(to: mine)
        try? AgentHookInstaller.install(.codebuddy, home: other, socket: socket, bundle: bundle, folder: mine.deletingLastPathComponent())
        settings = (try? ClaudeHookInstaller.read(mine)) ?? [:]
        hooks = settings["hooks"] as? [String: Any] ?? [:]
        let stops = hooks["Stop"] as? [[String: Any]] ?? []
        let backups = ((try? manager.contentsOfDirectory(atPath: mine.deletingLastPathComponent().path)) ?? [])
            .filter { $0.hasPrefix("settings.json.") }
        suite.expect(settings["model"] as? String == "hy3" && (settings["env"] as? [String: Any])?["CODEBUDDY_TELEMETRY"] as? String == "0"
                     && stops.count == 2
                     && ((stops.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String) == "say done"
                     && !backups.isEmpty,
                     "the island's go after the person's own, which stay, with a copy kept: \(stops), \(backups)")
        try? AgentHookInstaller.remove(.codebuddy, home: other, bundle: bundle, folder: mine.deletingLastPathComponent())
        settings = (try? ClaudeHookInstaller.read(mine)) ?? [:]
        hooks = settings["hooks"] as? [String: Any] ?? [:]
        suite.expect(Set(hooks.keys) == ["Stop"] && (hooks["Stop"] as? [[String: Any]])?.count == 1 && settings["model"] as? String == "hy3",
                     "Remove leaves only the person's own: \(hooks)")
    }

    // MARK: Presence and names

    static func presence(_ suite: TestSuite) {
        let home = URL(fileURLWithPath: "/Users/someone")
        suite.expect(AgentHookInstaller.isPresent(.codebuddy, home: home, path: "/opt/node/bin",
                                                  isExecutable: { $0 == "/opt/node/bin/codebuddy" }, exists: { _ in false })
                     && AgentHookInstaller.isPresent(.codebuddy, home: home, path: nil, isExecutable: { _ in false },
                                                     exists: { $0 == "/Applications/CodeBuddy.app" })
                     && !AgentHookInstaller.isPresent(.codebuddy, home: home, path: nil, isExecutable: { _ in false },
                                                      exists: { $0.hasSuffix(".codebuddy") }),
                     "found by its command or its IDE, never by ~/.codebuddy alone")
        let provider = ClaudeSessionProvider.codebuddy
        suite.expect(provider.displayName == "CodeBuddy" && provider.shortName == "CodeBuddy"
                     && ClaudeSessionProvider.hookAgents.contains(.codebuddy) && provider.answersPermissions
                     && provider.reportsThroughHooks && !provider.takesRepliesDirectly && provider.installsHooks
                     && AgentCLI.command(.codebuddy) == "codebuddy" && AgentCLI.startArguments(.codebuddy, prompt: "go") == ["--", "go"]
                     && AgentCLI.startsWithPrompt(.codebuddy) && AgentHookInstaller.foldersByHand.contains(.codebuddy)
                     && ClaudeTyping.enterDelay(.codebuddy) == nil,
                     "named, listed last, answered here, started with its first prompt, replies sent with one Return")
        let text = FeatureStrings.notchClaudeSessions(.enUS)
        suite.expect(text.agentHint(.codebuddy).contains("~/.codebuddy/settings.json")
                     && text.answerIn(.codebuddy) == "Answer this one in CodeBuddy."
                     && NotchClaudeSessionsSupport.agentKey(.codebuddy) == DefaultsKey.notchSessionsAgentCodeBuddy,
                     "its hint, where it is answered, and its own switch")
        suite.expect(provider.character == .codebuddy && ClawdCharacter.codebuddy.favouredShell == .teal
                     && NotchHookAgentMarkPaths.mark(.codebuddy) != nil
                     && AgentHookInstaller.hookFile(.codebuddy, home: home, bundle: "b")?.wholeFile == false
                     && AgentHookInstaller.agentFolder(.codebuddy, home: home, environment: [:])?.path == "/Users/someone/.codebuddy",
                     "its own figure, shell, mark and shared settings file")
        suite.expect(AgentCodeBuddy.modelName("default-model") == "Auto" && AgentCodeBuddy.modelName("hy3") == "hy3",
                     "its Auto model named as CodeBuddy shows it")
    }
}
