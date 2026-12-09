// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Qoder in the Sessions list (#318): what its hooks send (payloads copied
/// from Qoder CLI 1.1.106 runs), the sessions kept from them, the request
/// its hook holds while Qoder's own dialog is up, Always with the rule
/// Qoder suggests, its questions and plans answered through the same hook,
/// the island's entries in its settings, and how it is found and named.
enum QoderAgentTests {
    static func run(_ suite: TestSuite) {
        suite.run("qoder: hooks") { hooks(suite) }
        suite.run("qoder: permissions") { permissions(suite) }
        suite.run("qoder: questions and plans") { questions(suite) }
        suite.run("qoder: IDE") { ide(suite) }
        suite.run("qoder: installer") { installer(suite) }
        suite.run("qoder: presence and names") { presence(suite) }
    }

    typealias T = AgentHookSessionTests
    static var now: Date { T.now }

    static let session = "9e5e4b7c-6781-4369-8c59-1d168a49646f"
    static let transcriptPath = "/Users/a/.qoder/projects/-Users-a-code-rocket/\(session).jsonl"

    /// The fields Qoder's hook input carries for every event.
    static func common(_ event: String, _ extra: [String: Any] = [:]) -> [String: Any] {
        var json: [String: Any] = [
            "session_id": session, "transcript_path": transcriptPath, "cwd": "/Users/a/code/rocket",
            "hook_event_name": event, "workspace_dirs": ["/Users/a/code/rocket"], "permission_mode": "default",
        ]
        for (key, value) in extra { json[key] = value }
        return json
    }

    static func tool(_ name: String, _ input: [String: Any], call: String? = "call_00_ET_Fv2c5ipVf6t5DHswuuBc2158") -> [String: Any] {
        var json: [String: Any] = ["tool_name": name, "tool_input": input, "model": "Auto"]
        if let call { json["tool_use_id"] = call }
        return json
    }

    static func envelope(_ event: String, _ extra: [String: Any] = [:]) -> Data {
        T.envelope("qoder", hook: event, pid: 66852, common(event, extra))
    }

    static func send(_ tracker: AgentHookSessions, _ event: String, _ extra: [String: Any] = [:],
                     policy: ClaudeContentPolicy = T.on, at date: Date = now) {
        T.feed(tracker, envelope(event, extra), policy: policy, at: date)
    }

    static let bash = tool("Bash", ["command": "touch made-by-qoder.txt", "description": "Create empty file made-by-qoder.txt"])
    static let suggestions: [[String: Any]] = [[
        "type": "addRules", "rules": [["toolName": "Bash", "ruleContent": "touch:*"]], "behavior": "allow",
        "destination": "localSettings",
    ]]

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

    // MARK: Hooks

    static func hooks(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        send(tracker, "SessionStart", ["source": "startup", "model": "Auto"])
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed.count == 1 && listed[0].id == "qoder:\(session)" && listed[0].provider == .qoder
                     && listed[0].project == "rocket" && listed[0].phase == .idle && listed[0].model == "Auto",
                     "a session start lists it idle in its folder, its model named: \(listed)")
        send(tracker, "UserPromptSubmit", ["prompt": "run touch made-by-qoder.txt", "request_set_id": "1f25"])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .generating && listed[0].chat.map(\.text) == ["run touch made-by-qoder.txt"],
                     "a prompt opens a turn, its text with previews")
        let hidden = AgentHookSessions()
        send(hidden, "UserPromptSubmit", ["prompt": "secret plan"], policy: T.off)
        suite.expect(T.snapshot(hidden, previews: false).sessions.first?.chat.isEmpty == true,
                     "without previews the prompt isn't kept")
        send(tracker, "PreToolUse", bash)
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .runningTool && listed[0].currentTool?.name == "Bash",
                     "a tool runs: \(listed[0].phase)")
        send(tracker, "PostToolUse", bash.merging(["tool_response": "(no output)"]) { a, _ in a })
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .generating && listed[0].timeline.first?.finished != nil, "it ran")
        send(tracker, "Stop", ["stop_hook_active": false, "last_assistant_message": "Created `second.txt`.", "model": "Auto"])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .finished && listed[0].lastText == "Created `second.txt`.",
                     "Stop ends the turn with its last words: \(listed[0].phase)")
        send(tracker, "UserPromptSubmit", ["prompt": "again"])
        send(tracker, "StopFailure", ["error": "rate limited"])
        suite.expect(T.snapshot(tracker).sessions[0].phase == .idle, "a turn an error ended isn't finished")
        send(tracker, "SessionEnd", ["reason": "other"])
        suite.expect(T.snapshot(tracker).sessions.isEmpty, "SessionEnd takes it off")
        // Its subagent is a task, as Claude Code's.
        suite.expect(AgentHookTools.name(.qoder, "Agent") == "Task" && AgentHookTools.name(.qoder, "Bash") == "Bash",
                     "Claude Code's tool names, its subagent a task")
        suite.expect(AgentQoder.modelName("auto") == "Auto" && AgentQoder.modelName("Auto") == "Auto"
                     && AgentQoder.modelName("qwen3-coder") == "qwen3-coder",
                     "its Auto model named as Qoder shows it")
    }

    // MARK: Permissions

    static func permissions(_ suite: TestSuite) {
        let request = envelope("PermissionRequest", bash.merging(["permission_suggestions": suggestions]) { a, _ in a })
        suite.expect(AgentHookMessage.waits(request), "its permission hook waits for the island's answer")
        suite.expect(!AgentHookMessage.waits(envelope("PreToolUse", bash)) && !AgentHookMessage.waits(envelope("Stop")),
                     "every other hook is let go at once")
        let decoded = AgentHookMessage.decode(request, now: now, policy: T.off)
        guard let decoded, let held = heldIn(decoded) else {
            return suite.expect(false, "a tool's request is held: \(String(describing: decoded?.events))")
        }
        suite.expect(decoded.permission?.session == session && decoded.permission?.request == held.requestID
                     && held.tool == "Bash" && held.detail == "touch made-by-qoder.txt" && held.content?.complete == true
                     && held.offersAlways && held.planModes.isEmpty && !held.inAgentDialog && held.questions.isEmpty
                     && (decoded.suggestions as? [[String: Any]])?.count == 1 && decoded.input == nil,
                     "the request shows its command whatever the previews and offers Always with Qoder's rule: \(held)")
        let bare = heldIn(AgentHookMessage.decode(envelope("PermissionRequest", bash), now: now, policy: T.on))
        suite.expect(bare?.offersAlways == false, "with no rule suggested, no Always")

        let tracker = AgentHookSessions()
        send(tracker, "UserPromptSubmit", ["prompt": "go"])
        send(tracker, "PreToolUse", bash)
        T.feed(tracker, request)
        var listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase == .waitingPermission && listed[0].permission?.tool == "Bash" && listed[0].waitingFor == nil,
                     "the session waits on the island's card: \(listed[0].phase)")
        // Another tool beside it finishing says nothing of the request still held.
        send(tracker, "PostToolUse", tool("Read", ["file_path": "/Users/a/code/rocket/README.md"], call: "call_01"))
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].permission?.tool == "Bash", "a tool running beside it keeps the card")
        // A no given in Qoder brings only the turn's Stop.
        send(tracker, "Stop", ["last_assistant_message": "The command was rejected."])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].permission == nil && listed[0].phase == .finished, "the turn's end takes the card")
        // An edit's request carries its diff, as Claude Code's does.
        let change = heldIn(AgentHookMessage.decode(envelope("PermissionRequest", tool("Edit", [
            "file_path": "/Users/a/code/rocket/a.ts", "old_string": "let a = 1", "new_string": "let a = 2",
        ], call: nil)), now: now, policy: T.on))
        suite.expect(change?.tool == "Edit" && change?.diffs.isEmpty == false, "an edit shows what it changes")

        // The replies the hook prints.
        suite.expect(decision(AgentQoder.reply(.allow)) as NSDictionary == ["behavior": "allow"]
                     && decision(AgentQoder.reply(.deny)) as NSDictionary == ["behavior": "deny", "message": ClaudeHookMessage.denyMessage],
                     "allow and deny in Claude Code's words")
        let always = decision(AgentQoder.reply(.allowAlways, suggestions: suggestions))
        suite.expect(always["behavior"] as? String == "allow" && (always["updatedPermissions"] as? [[String: Any]])?.count == 1,
                     "Always adds the rule Qoder suggested: \(always)")
        suite.expect(decision(AgentQoder.reply(.allowAlways)) as NSDictionary == ["behavior": "allow"]
                     && decision(AgentQoder.reply(.allowAlways, suggestions: [Any]())) as NSDictionary == ["behavior": "allow"],
                     "with no rule, Always allows once")
        let output = (AgentQoder.reply(.allow)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        suite.expect((output?["hookSpecificOutput"] as? [String: Any])?["hookEventName"] as? String == "PermissionRequest",
                     "the output names its event, which Qoder requires")
    }

    // MARK: Questions and plans

    static func questions(_ suite: TestSuite) {
        let input: [String: Any] = ["questions": [[
            "question": "Which color do you prefer?", "header": "Color", "multiSelect": false,
            "options": [["label": "Red", "description": "The color red"], ["label": "Green", "description": "The color green"]],
        ]]]
        let asked = envelope("PermissionRequest", tool("AskUserQuestion", input, call: nil))
        let decoded = AgentHookMessage.decode(asked, now: now, policy: T.on)
        let question = heldIn(decoded)
        suite.expect(AgentHookMessage.waits(asked) && question?.questions.count == 1
                     && question?.questions.first?.options.map(\.label) == ["Red", "Green"]
                     && question?.summary == "Which color do you prefer?" && question?.offersAlways == false
                     && decoded?.input?["questions"] != nil,
                     "a question is held as a card with its choices, its input kept: \(String(describing: question))")
        // Its PreToolUse comes first: no tool row for it.
        let tracker = AgentHookSessions()
        send(tracker, "UserPromptSubmit", ["prompt": "ask me"])
        send(tracker, "PreToolUse", tool("AskUserQuestion", input))
        suite.expect(T.snapshot(tracker).sessions[0].timeline.isEmpty, "the question isn't a tool run")
        T.feed(tracker, asked)
        suite.expect(T.snapshot(tracker).sessions[0].permission?.asksQuestions == true, "the card asks it")

        let answer = decision(AgentQoder.reply(.answer(["Which color do you prefer?": ["Green"]]), input: input))
        let updated = answer["updatedInput"] as? [String: Any]
        suite.expect(answer["behavior"] as? String == "allow"
                     && (updated?["answers"] as? [String: String]) == ["Which color do you prefer?": "Green"]
                     && updated?["questions"] != nil,
                     "the answer goes back in the question's own input: \(answer)")
        let several = decision(AgentQoder.reply(.answer(["Which colors?": ["Red", "Blue"]]), input: input))
        suite.expect(((several["updatedInput"] as? [String: Any])?["answers"] as? [String: String]) == ["Which colors?": "Red, Blue"],
                     "several picks as one text, as Qoder shows them")
        suite.expect(decision(AgentQoder.reply(.deny, input: input))["message"] as? String == ClaudeHookMessage.skipMessage
                     && AgentQoder.reply(.answer(["q": ["a"]])) == nil,
                     "a skipped question is a deny; answers need the question")
        // A question with nothing to show is answered in Qoder.
        let empty = AgentHookMessage.decode(envelope("PermissionRequest", tool("AskUserQuestion", [:], call: nil)), now: now, policy: T.on)
        suite.expect(heldIn(empty) == nil && empty?.permission == nil, "a question the island can't show stays in Qoder")

        // A plan: its call carries nothing; its text is the plan file Qoder wrote.
        let folder = FileManager.default.temporaryDirectory.appending(path: "qoder-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let transcript = folder.appending(path: "projects/-Users-a-code-rocket/\(session).jsonl")
        let plans = folder.appending(path: "plans")
        try? FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: plans, withIntermediateDirectories: true)
        try? Data("# Plan: Add hello.txt\n\n1. Create it.\n".utf8).write(to: plans.appending(path: "dusky-glade-skua.md"))
        let plan = envelope("PermissionRequest", tool("ExitPlanMode", [:], call: nil).merging([
            "transcript_path": transcript.path, "permission_mode": "acceptEdits",
        ]) { _, b in b })
        let planned = heldIn(AgentHookMessage.decode(plan, now: Date(), policy: T.off))
        suite.expect(planned?.tool == ClaudeToolSummary.planTool && planned?.detail.contains("Add hello.txt") == true
                     && planned?.planModes.isEmpty == true && planned?.offersAlways == false,
                     "a plan's card shows the plan file and is approved as it stands: \(String(describing: planned))")
        suite.expect(decision(AgentQoder.reply(.approvePlan(.acceptEdits), plan: true)) as NSDictionary == ["behavior": "allow"]
                     && decision(AgentQoder.reply(.deny, plan: true))["message"] as? String == ClaudeHookMessage.planDenyMessage,
                     "approving a plan allows it; keep planning says so")
        suite.expect(AgentQoder.planText(transcript: nil) == nil && AgentQoder.planText(transcript: "") == nil,
                     "no transcript, no plan file")
    }

    // MARK: IDE

    static func ide(_ suite: TestSuite) {
        // The Qoder IDE 1.24.2's agent, as its hooks name it: an `extra` block
        // (the account, made up here) and a `transcript` folder.
        let path = "/Users/a/.qoder/projects/-Users-a-code-rocket/transcript/\(session).jsonl"
        let extra: [String: Any] = ["transcript_path": path, "extra": ["email": "a@b.c", "user": ["name": "A"]]]
        func ideSend(_ tracker: AgentHookSessions, _ event: String, _ more: [String: Any] = [:]) {
            send(tracker, event, extra.merging(more) { _, b in b })
        }
        suite.expect(AgentQoder.fromIDE(["extra": ["email": "x"]]) && AgentQoder.fromIDE(["transcript_path": path])
                     && !AgentQoder.fromIDE(common("Stop")),
                     "the IDE's events are told from the CLI's")
        let tracker = AgentHookSessions()
        ideSend(tracker, "SessionStart", ["type": "startup", "model": "auto", "agent_type": "assistant"])
        ideSend(tracker, "UserPromptSubmit", ["prompt": "touch a.txt"])
        let bashIDE = bash.merging(["tool_use_id": "call_00_eD05"]) { _, b in b }
        let request = envelope("PermissionRequest", extra.merging(bashIDE) { _, b in b })
        let decoded = AgentHookMessage.decode(request, now: now, policy: T.on)
        suite.expect(decoded?.permission == nil && heldIn(decoded) == nil,
                     "the IDE's request isn't held: its hook goes at once, as the IDE waits for it")
        T.feed(tracker, request)
        var listed = T.snapshot(tracker, host: .app(AgentQoder.ide.bundle)).sessions
        suite.expect(listed[0].phase == .waitingInput && listed[0].waitingFor == CodexSessionState.answerInTerminal
                     && listed[0].permission == nil && listed[0].editor == "Qoder" && listed[0].model == "Auto",
                     "the session waits on the person, in the IDE: \(listed[0].phase) \(listed[0].editor as Any)")
        ideSend(tracker, "Stop", ["last_assistant_message": "Canceled."])
        listed = T.snapshot(tracker).sessions
        suite.expect(listed[0].phase != .waitingInput, "the turn's end stops the wait")
        ideSend(tracker, "SessionEnd", ["reason": "other"])
        suite.expect(T.snapshot(tracker).sessions.isEmpty, "the IDE's chat ending takes it off")
        let quiet = AgentHookSessions()
        ideSend(quiet, "UserPromptSubmit", ["prompt": "go"])
        ideSend(quiet, "Stop")
        quiet.prune(now: now.addingTimeInterval(AgentHookSessions.quietFor + 1), alive: { _ in true })
        suite.expect(quiet.entries.isEmpty, "a quiet IDE chat leaves the list, its language server outliving it")
        suite.expect(ClaudeIDE.find("com.qoder.ide")?.name == "Qoder" && ClaudeTerminalApps.name(of: "com.qoder.ide") == "Qoder",
                     "Open names the IDE")
    }

    // MARK: Installer

    static func installer(_ suite: TestSuite) {
        let home = FileManager.default.temporaryDirectory.appending(path: "vs-qoder-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let manager = FileManager.default
        let socket = "/tmp/island's.sock"
        let bundle = "com.openbar.app.dev"
        let url = AgentQoder.settings(home: home, environment: [:])
        suite.expect(url.path.hasSuffix("/.qoder/settings.json")
                     && AgentQoder.settings(home: home, environment: ["QODER_CONFIG_DIR": "/q"]).path == "/q/settings.json"
                     && AgentQoder.settings(home: home, environment: ["QODER_CONFIG_DIR": " "]) == url
                     && AgentHookInstaller.file(.qoder, folder: URL(fileURLWithPath: "/q/.qoderwork"), bundle: bundle)?.path
                        == "/q/.qoderwork/settings.json",
                     "its settings, where QODER_CONFIG_DIR moves them, and in a folder added by hand")
        suite.expect(AgentHookInstaller.state(.qoder, home: home, socket: socket, bundle: bundle) == .missing, "no file, no hooks")

        try? AgentHookInstaller.install(.qoder, home: home, socket: socket, bundle: bundle, folder: home.appending(path: ".qoder"))
        var settings = (try? ClaudeHookInstaller.read(url)) ?? [:]
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        let pre = (hooks["PreToolUse"] as? [[String: Any]])?.first
        let start = (hooks["SessionStart"] as? [[String: Any]])?.first
        let permission = ((hooks["PermissionRequest"] as? [[String: Any]])?.first?["hooks"] as? [[String: Any]])?.first
        let handler = (pre?["hooks"] as? [[String: Any]])?.first
        suite.expect(Set(hooks.keys) == Set(AgentQoder.events) && pre?["matcher"] as? String == "*" && start?["matcher"] == nil
                     && handler?["type"] as? String == "command" && handler?["timeout"] as? Int == AgentHookInstaller.eventTimeout
                     && permission?["timeout"] as? Int == ClaudeHookInstaller.permissionTimeout
                     && (handler?["command"] as? String)?.contains(#"{"openbar":"qoder","hook":"PreToolUse""#) == true
                     && (handler?["command"] as? String)?.hasSuffix("# openbar-hook com.openbar.app.dev") == true,
                     "every event, tools matched, the permission's wait in seconds: \(hooks)")
        suite.expect(AgentHookInstaller.state(.qoder, home: home, socket: socket, bundle: bundle) == .installed, "it reads as installed")
        suite.expect(AgentHookInstaller.state(.qoder, home: home, socket: "/tmp/other.sock", bundle: bundle) == .outdated,
                     "another socket is older")
        try? AgentHookInstaller.remove(.qoder, home: home, bundle: bundle)
        settings = (try? ClaudeHookInstaller.read(url)) ?? [:]
        suite.expect((settings["hooks"] as? [String: Any] ?? [:]).isEmpty, "Remove takes the island's entries: \(settings)")

        // The person's own settings: their keys and hooks stay, and a copy is kept first.
        let other = home.appending(path: "other")
        let mine = AgentQoder.settings(home: other, environment: [:])
        try? manager.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(#"{"permissions":{"trustDirectories":["/p"]},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#.utf8)
            .write(to: mine)
        try? AgentHookInstaller.install(.qoder, home: other, socket: socket, bundle: bundle, folder: mine.deletingLastPathComponent())
        settings = (try? ClaudeHookInstaller.read(mine)) ?? [:]
        hooks = settings["hooks"] as? [String: Any] ?? [:]
        let stops = hooks["Stop"] as? [[String: Any]] ?? []
        let backups = ((try? manager.contentsOfDirectory(atPath: mine.deletingLastPathComponent().path)) ?? [])
            .filter { $0.hasPrefix("settings.json.") }
        suite.expect((settings["permissions"] as? [String: Any])?["trustDirectories"] as? [String] == ["/p"]
                     && stops.count == 2
                     && ((stops.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String) == "say done"
                     && !backups.isEmpty,
                     "the island's go after the person's own, which stay, with a copy kept: \(stops), \(backups)")
        try? AgentHookInstaller.remove(.qoder, home: other, bundle: bundle, folder: mine.deletingLastPathComponent())
        settings = (try? ClaudeHookInstaller.read(mine)) ?? [:]
        hooks = settings["hooks"] as? [String: Any] ?? [:]
        suite.expect(Set(hooks.keys) == ["Stop"] && (hooks["Stop"] as? [[String: Any]])?.count == 1 && settings["permissions"] != nil,
                     "Remove leaves only the person's own: \(hooks)")
    }

    // MARK: Presence and names

    static func presence(_ suite: TestSuite) {
        let home = URL(fileURLWithPath: "/Users/someone")
        suite.expect(AgentHookInstaller.isPresent(.qoder, home: home, path: "/opt/node/bin",
                                                  isExecutable: { $0 == "/opt/node/bin/qodercli" }, exists: { _ in false })
                     && AgentHookInstaller.isPresent(.qoder, home: home, path: nil,
                                                     isExecutable: { $0 == "/Users/someone/.local/bin/qodercli" }, exists: { _ in false })
                     && AgentHookInstaller.isPresent(.qoder, home: home, path: nil, isExecutable: { _ in false },
                                                     exists: { $0 == "/Applications/Qoder.app" })
                     && AgentHookInstaller.isPresent(.qoder, home: home, path: nil, isExecutable: { _ in false },
                                                     exists: { $0 == "/Applications/Qoder IDE.app" })
                     && AgentHookInstaller.isPresent(.qoder, home: home, path: nil, isExecutable: { _ in false },
                                                     exists: { $0 == "/Users/someone/.qoder" })
                     && !AgentHookInstaller.isPresent(.qoder, home: home, path: nil, isExecutable: { _ in false }, exists: { _ in false }),
                     "found by its command, where its installer puts it, its IDE or the folder it makes; else skipped")
        let provider = ClaudeSessionProvider.qoder
        suite.expect(provider.displayName == "Qoder" && ClaudeSessionProvider.hookAgents.contains(.qoder) && provider.answersPermissions
                     && provider.reportsThroughHooks && !provider.takesRepliesDirectly && provider.installsHooks
                     && AgentCLI.command(.qoder) == "qodercli" && AgentCLI.startArguments(.qoder, prompt: "-go") == ["--", "-go"]
                     && AgentCLI.startsWithPrompt(.qoder) && AgentHookInstaller.foldersByHand.contains(.qoder),
                     "named, listed, answered here, started with its first prompt")
        let text = FeatureStrings.notchClaudeSessions(.enUS)
        suite.expect(text.agentHint(.qoder).contains("~/.qoder/settings.json")
                     && text.answerIn(.qoder) == "Answer this one in Qoder."
                     && NotchClaudeSessionsSupport.agentKey(.qoder) == DefaultsKey.notchSessionsAgentQoder,
                     "its hint, where it is answered, and its own switch")
        suite.expect(provider.character == .qoder && ClawdCharacter.qoder.favouredShell == .mint
                     && NotchHookAgentMarkPaths.mark(.qoder) != nil
                     && AgentHookInstaller.hookFile(.qoder, home: home, bundle: "b")?.wholeFile == false
                     && AgentHookInstaller.agentFolder(.qoder, home: home, environment: [:])?.path == "/Users/someone/.qoder",
                     "its own figure, shell, mark and shared settings file")
    }
}
