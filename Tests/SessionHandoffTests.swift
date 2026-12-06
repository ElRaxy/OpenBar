// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// What a turn left behind (#404): the checks shell commands run and the
/// open items replies name, both against the fixtures Windows and Linux
/// share, and each agent's turn ledger, which counts a turn's files and
/// checks and keeps no command, path or text without previews.
enum SessionHandoffTests {
    static func run(_ suite: TestSuite) {
        suite.run("handoff: commands match the shared fixture") { commands(suite) }
        suite.run("handoff: replies match the shared fixture") { replies(suite) }
        suite.run("handoff: claude turn ledger") { claudeTurns(suite) }
        suite.run("handoff: claude previews off") { claudePrivacy(suite) }
        suite.run("handoff: claude transcript and hooks") { claudeReading(suite) }
        suite.run("handoff: codex") { codex(suite) }
        suite.run("handoff: hook agents") { hookAgents(suite) }
        suite.run("handoff: open items") { openItems(suite) }
        suite.run("handoff: away card, strip and status") { surfaces(suite) }
    }

    // MARK: Fixtures

    private struct CommandFixture: Decodable {
        struct Case: Decodable { let command: String; let kind: String? }
        let cases: [Case]
    }

    private struct ReplyFixture: Decodable {
        struct Case: Decodable { let name: String; let reply: String; let items: [String] }
        let cases: [Case]
    }

    private static func fixture<T: Decodable>(_ name: String, as type: T.Type) -> T? {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/\(name)")
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    static func commands(_ suite: TestSuite) {
        guard let fixture = fixture("handoff-commands.json", as: CommandFixture.self) else {
            return suite.expect(false, "the shared commands fixture reads")
        }
        suite.expect(fixture.cases.count >= 80, "the fixture has its cases")
        for item in fixture.cases {
            let kind = SessionHandoffCommands.classify(item.command)?.rawValue
            suite.expect(kind == item.kind, "\(item.command.debugDescription): got \(kind ?? "nil"), expected \(item.kind ?? "nil")")
        }
        // Where the spec left it open, as the Rust side reads them.
        let agreed: [(String, SessionHandoff.CheckKind?)] = [
            ("npm ci", nil), ("pnpm ci", nil), ("bun ci", nil), ("yarn ci", .test), ("npm run ci", .test),
            ("mvn clean install", .build), ("mvn clean verify", .test), ("./gradlew clean build", .build),
            ("gradle :app:test", .test), ("make -C windows test", .test), ("sudo -E env FOO=1 make test", .test),
        ]
        for (command, kind) in agreed {
            suite.expect(SessionHandoffCommands.classify(command) == kind, "\(command): \(String(describing: kind))")
        }
        suite.expect(SessionHandoffReplies.sentences("还需要部署。然后测试。") == ["还需要部署。", "然后测试。"],
                     "full-width stops end a sentence with no space after them")
        suite.expect(SessionHandoffCommands.key("npm   test\n") == SessionHandoffCommands.key(" npm test"),
                     "runs of one command spaced apart share a key")
        suite.expect(SessionHandoffCommands.key("npm test") != SessionHandoffCommands.key("npm run lint"), "other commands don't")
        // FNV-1a 64 of "npm test", as the Rust side computes it.
        suite.expect(SessionHandoffLedger.key("") == 0xcbf2_9ce4_8422_2325, "FNV-1a's offset for nothing")
        suite.expect(SessionHandoffLedger.key("a") == 0xaf63_dc4c_8601_ec8c, "FNV-1a 64 of \"a\"")
        suite.expect(SessionHandoffCommands.label(String(repeating: "x", count: 120) + "\nsecond")?.count == 80,
                     "the label is the first line, clipped to 80")
    }

    static func replies(_ suite: TestSuite) {
        guard let fixture = fixture("handoff-replies.json", as: ReplyFixture.self) else {
            return suite.expect(false, "the shared replies fixture reads")
        }
        suite.expect(fixture.cases.count >= 25, "the fixture has its cases")
        for item in fixture.cases {
            let items = SessionHandoffReplies.openItems(item.reply)
            suite.expect(items == item.items, "\(item.name): got \(items), expected \(item.items)")
        }
        let many = "## Next steps\n" + (1...30).map { "- Step \($0)" }.joined(separator: "\n")
        suite.expect(SessionHandoffReplies.openItems(many).count == 20, "at most 20 items")
    }

    // MARK: Claude Code

    typealias E = ClaudeSessionEngineTests
    static let cwd = "/Users/me/code/app"

    static func bash(_ id: String, _ seconds: TimeInterval, _ command: String, previews: Bool = true) -> ClaudeToolUse {
        var tool = ClaudeToolUse(id: id, name: "Bash", summary: previews ? command : nil, started: E.at(seconds))
        tool.handoff = SessionHandoffMark.of(tool: "Bash", input: ["command": command], previews: previews, files: false)
        return tool
    }

    static func claudeTurns(_ suite: TestSuite) {
        let engine = ClaudeSessionEngine(policy: ClaudeContentPolicy(previews: true))
        engine.ingest(records: [E.record(status: .idle)], now: E.at(0))
        engine.ingest(hook: E.hook(.promptSubmitted, 1), now: E.at(1))
        engine.ingest(sessionID: "s1", facts: [.edited(path: cwd + "/src/a.swift", added: 3, removed: 1, at: E.at(2)),
                                              .edited(path: cwd + "/src/a.swift", added: 2, removed: 0, at: E.at(3)),
                                              .edited(path: cwd + "/README.md", added: 1, removed: 1, at: E.at(4))], now: E.at(4))
        engine.ingest(hook: E.hook(.toolStarted(bash("b1", 5, "npm test")), 5), now: E.at(5))
        suite.expect(E.only(engine, 6)?.handoff == nil, "nothing while the turn runs")
        engine.ingest(hook: E.hook(.toolFinished(id: "b1", failed: true), 7), now: E.at(7))
        engine.ingest(hook: E.hook(.toolStarted(bash("b2", 8, "npm run lint")), 8), now: E.at(8))
        engine.ingest(hook: E.hook(.toolFinished(id: "b2", failed: false), 9), now: E.at(9))
        engine.ingest(hook: E.hook(.toolStarted(bash("b3", 10, "npm   test")), 10), now: E.at(10))
        engine.ingest(hook: E.hook(.toolFinished(id: "b3", failed: false), 11), now: E.at(11))
        engine.ingest(hook: E.hook(.toolStarted(bash("b4", 12, "git status")), 12), now: E.at(12))
        engine.ingest(hook: E.hook(.toolFinished(id: "b4", failed: false), 12), now: E.at(12))
        engine.ingest(hook: E.hook(.stopped(lastText: "Done.\n\n## Next steps\n- Deploy"), 13), now: E.at(13))
        let first = E.only(engine, 14)
        let handoff = first?.handoff
        suite.expect(first?.phase == .finished && handoff != nil, "a turn that ended has its handoff")
        suite.expect(handoff?.changedCount == 2 && handoff?.added == 6 && handoff?.removed == 2,
                     "two files, their lines summed: \(String(describing: handoff))")
        suite.expect(handoff?.changed.map(\.path) == ["src/a.swift", "README.md"], "paths from the session's folder, in order")
        suite.expect(handoff?.checks.map(\.kind) == [.lint, .test] && handoff?.checks.last?.outcome == .passed,
                     "the same command again replaces its run and moves to the end; git is no check")
        suite.expect(handoff?.open.map(\.source) == [.reply] && handoff?.open.first?.text == "Deploy" && handoff?.replyRead == true,
                     "the reply's next step is open, the failed run before is not")
        suite.expect(first?.sessionHandoff?.changedCount == 2, "the whole session counts the same so far")

        // The next turn counts its own.
        engine.ingest(hook: E.hook(.promptSubmitted, 20), now: E.at(20))
        engine.ingest(hook: E.hook(.toolStarted(bash("c1", 21, "swift build")), 21), now: E.at(21))
        engine.ingest(hook: E.hook(.toolFinished(id: "c1", failed: true), 22), now: E.at(22))
        // A line of the turn before, read late, stays with that turn.
        engine.ingest(sessionID: "s1", facts: [.edited(path: cwd + "/late.swift", added: 9, removed: 0, at: E.at(6))], now: E.at(22))
        engine.ingest(hook: E.hook(.stopped(lastText: "The build fails."), 23), now: E.at(23))
        let second = E.only(engine, 24)
        suite.expect(second?.handoff?.changedCount == 0 && second?.handoff?.checks.map(\.kind) == [.build],
                     "a new turn starts its ledger empty")
        suite.expect(second?.handoff?.checks.first?.outcome == .failed && second?.handoff?.open.map(\.source) == [.check]
                     && second?.handoff?.open.first?.text == "swift build", "a failed check is open, named by its command")
        suite.expect(second?.sessionHandoff?.changedCount == 3 && second?.sessionHandoff?.checks.map(\.kind) == [.lint, .test, .build],
                     "the whole session keeps every file and each check's latest run")
        suite.expect(second?.sessionHandoff?.open == second?.handoff?.open, "its open items are the turn's")

        // Facts read again, as when transcripts are read from the start, count once.
        engine.ingest(sessionID: "s1", facts: [.edited(path: cwd + "/src/a.swift", added: 3, removed: 1, at: E.at(2))], now: E.at(25))
        suite.expect(E.only(engine, 25)?.sessionHandoff?.added == 15, "a line read twice is one edit")

        // A turn with nothing to tell keeps no handoff.
        let quiet = ClaudeSessionEngine(policy: ClaudeContentPolicy(previews: true))
        quiet.ingest(records: [E.record(status: .idle)], now: E.at(0))
        quiet.ingest(hook: E.hook(.promptSubmitted, 1), now: E.at(1))
        quiet.ingest(hook: E.hook(.toolStarted(E.tool("r1", 2, "Read", summary: "a.swift")), 2), now: E.at(2))
        quiet.ingest(hook: E.hook(.toolFinished(id: "r1", failed: false), 3), now: E.at(3))
        quiet.ingest(hook: E.hook(.stopped(lastText: "It reads fine."), 4), now: E.at(4))
        suite.expect(E.only(quiet, 5)?.handoff == nil && E.only(quiet, 5)?.sessionHandoff == nil,
                     "a turn that changed, checked and left nothing open has no handoff")

        // A turn the registry alone began, as a recap, keeps the turn before's.
        let recap = ClaudeSessionEngine(policy: ClaudeContentPolicy(previews: true))
        recap.ingest(records: [E.record(status: .idle)], now: E.at(0))
        recap.ingest(hook: E.hook(.promptSubmitted, 1), now: E.at(1))
        recap.ingest(hook: E.hook(.toolStarted(bash("t1", 2, "cargo test")), 2), now: E.at(2))
        recap.ingest(hook: E.hook(.toolFinished(id: "t1", failed: false), 3), now: E.at(3))
        recap.ingest(hook: E.hook(.stopped(lastText: nil), 4), now: E.at(4))
        recap.ingest(records: [E.record(status: .busy, changed: 10)], now: E.at(10))
        recap.ingest(records: [E.record(status: .idle, changed: 12)], now: E.at(12))
        suite.expect(E.only(recap, 13)?.handoff?.checks.map(\.kind) == [.test], "a recap leaves the last turn's handoff")

        // A check whose end never came is unknown once the turn ended.
        let cut = ClaudeSessionEngine(policy: ClaudeContentPolicy(previews: true))
        cut.ingest(records: [E.record(status: .idle)], now: E.at(0))
        cut.ingest(hook: E.hook(.promptSubmitted, 1), now: E.at(1))
        cut.ingest(hook: E.hook(.toolStarted(bash("t1", 2, "pytest")), 2), now: E.at(2))
        cut.ingest(hook: E.hook(.stopped(lastText: nil), 3), now: E.at(3))
        suite.expect(E.only(cut, 4)?.handoff?.checks.first?.outcome == .unknown, "no result told: unknown")
    }

    static func claudePrivacy(_ suite: TestSuite) {
        let diff = ClaudeFileDiffs.patch(path: cwd + "/a.swift", "@@ -1,1 +1,1 @@\n-old\n+new\n")
        func feed(_ engine: ClaudeSessionEngine, previews: Bool) {
            engine.ingest(records: [E.record(status: .idle)], now: E.at(0))
            engine.ingest(hook: E.hook(.promptSubmitted, 1), now: E.at(1))
            engine.ingest(sessionID: "s1", facts: [.edited(path: cwd + "/a.swift", added: 1, removed: 1, at: E.at(2)),
                                                  .editDiff(diff, at: E.at(2)),
                                                  .tasks(ClaudeTaskProgress.from([("Write it", "", .done), ("Ship it", "", .pending)],
                                                                                 previews: previews)!)], now: E.at(2))
            engine.ingest(hook: E.hook(.toolStarted(bash("b1", 3, "make test", previews: previews)), 3), now: E.at(3))
            engine.ingest(hook: E.hook(.toolFinished(id: "b1", failed: true), 4), now: E.at(4))
            engine.ingest(hook: E.hook(.stopped(lastText: "## Next steps\n- Tell the team"), 5), now: E.at(5))
        }
        let on = ClaudeSessionEngine(policy: ClaudeContentPolicy(previews: true))
        feed(on, previews: true)
        let shown = E.only(on, 6)?.handoff
        suite.expect(shown?.changed.first?.path == "a.swift" && shown?.checks.first?.label == "make test"
                     && shown?.diffs.count == 1 && shown?.diffs.first?.path == "a.swift", "with previews: paths, labels, diffs")
        suite.expect(shown?.open.map(\.source) == [.task, .check, .reply]
                     && shown?.open.map(\.text) == ["Ship it", "make test", "Tell the team"],
                     "tasks, then failed checks, then the reply: \(String(describing: shown?.open))")

        let off = ClaudeSessionEngine(policy: ClaudeContentPolicy(previews: false))
        feed(off, previews: false)
        let quiet = E.only(off, 6)?.handoff
        suite.expect(quiet?.changedCount == 1 && quiet?.added == 1 && quiet?.changed.first?.path == nil,
                     "without previews the files count, unnamed")
        suite.expect(quiet?.checks.first?.kind == .test && quiet?.checks.first?.label == nil && quiet?.checks.first?.outcome == .failed,
                     "the check's kind and result, no command")
        suite.expect(quiet?.diffs.isEmpty == true && quiet?.replyRead == false, "no diffs, and the reply was not read")
        suite.expect(quiet?.openCount == 2 && quiet?.open.allSatisfy { $0.text == nil } == true,
                     "the task left and the failed check count, with no words")

        // Turning previews off drops what was kept.
        on.policy = ClaudeContentPolicy(previews: false)
        let purged = E.only(on, 7)
        suite.expect(purged?.handoff?.changed.first?.path == nil && purged?.handoff?.checks.first?.label == nil
                     && purged?.handoff?.diffs.isEmpty == true && purged?.handoff?.open.allSatisfy { $0.text == nil } == true
                     && purged?.sessionHandoff?.changed.first?.path == nil,
                     "previews off forgets paths, labels, open items' words and diffs")
        suite.expect(purged?.timeline.allSatisfy { $0.handoff == nil } == true, "the published tools carry no marks")
    }

    static func claudeReading(_ suite: TestSuite) {
        func line(_ json: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: json) }
        let use = line(["type": "assistant", "timestamp": "2026-12-06T10:00:00Z", "message": [
            "model": "claude-opus-5-5", "content": [
                ["type": "tool_use", "id": "tu1", "name": "Bash", "input": ["command": "cd app && npm run typecheck"]],
                ["type": "tool_use", "id": "tu2", "name": "Bash", "input": ["command": "npm test", "run_in_background": true]],
            ]]])
        let result = line(["type": "user", "timestamp": "2026-12-06T10:00:05Z",
                           "message": ["content": [["type": "tool_result", "tool_use_id": "tu3"]]],
                           "toolUseResult": ["filePath": "/w/a.swift", "structuredPatch": [
                               ["oldStart": 1, "oldLines": 1, "newStart": 1, "newLines": 2, "lines": ["-a", "+b", "+c"]]]]])
        for previews in [true, false] {
            var reader = ClaudeTranscriptReader(policy: ClaudeContentPolicy(previews: previews), path: "/x/s.jsonl")
            let facts = reader.parse(use, now: Date()) + reader.parse(result, now: Date())
            let marks = facts.compactMap { fact -> SessionHandoffMark? in
                if case .toolStarted(let tool) = fact { return tool.handoff } else { return nil }
            }
            suite.expect(marks.map(\.check) == [.typecheck, .test], "the transcript's commands are matched")
            suite.expect(marks.last?.unknownOutcome == true, "a command sent to the background tells no result")
            suite.expect(marks.first?.label == (previews ? "cd app && npm run typecheck" : nil), "the label only with previews")
            let diffs = facts.compactMap { fact -> [ClaudeFileDiff]? in
                if case .editDiff(let diffs, _) = fact { return diffs } else { return nil }
            }
            suite.expect(previews ? diffs.first?.first?.added == 2 && diffs.first?.first?.removed == 1 : diffs.isEmpty,
                         "the patch is read as a diff only with previews")
        }
        let hook = try! JSONSerialization.data(withJSONObject: [
            "hook_event_name": "PreToolUse", "session_id": "s1", "tool_name": "Bash", "tool_use_id": "tu9",
            "tool_input": ["command": "swift test"]])
        let off = ClaudeHookMessage.decode(hook, requestID: "r", now: Date(), policy: ClaudeContentPolicy(previews: false))
        if case .toolStarted(let tool)? = off?.fact.event {
            suite.expect(tool.handoff?.check == .test && tool.handoff?.label == nil && tool.summary == nil,
                         "the hook's command is matched in memory and not kept")
        } else {
            suite.expect(false, "PreToolUse starts a tool")
        }
    }

    // MARK: Codex

    static func codex(_ suite: TestSuite) {
        let state = CodexSessionTests.stateWithThread()
        state.setPreviews(true)
        func notify(_ method: String, _ params: [String: Any], _ seconds: TimeInterval) {
            _ = state.notify(method, params: params.merging(["threadId": "t1"]) { $1 }, now: E.at(seconds))
        }
        func command(_ id: String, _ text: String, status: String, exit: Int?, at seconds: TimeInterval) {
            var item: [String: Any] = ["type": "commandExecution", "id": id, "command": "/bin/zsh -lc '\(text)'", "status": "inProgress"]
            notify("item/started", ["item": item], seconds)
            item["status"] = status
            if let exit { item["exitCode"] = exit }
            notify("item/completed", ["item": item], seconds + 1)
        }
        notify("turn/started", ["turn": ["id": "u1"]], 1)
        command("c1", "cargo test", status: "completed", exit: 101, at: 2)
        command("c2", "cargo clippy -- -D warnings", status: "completed", exit: 0, at: 4)
        command("c3", "ls -la", status: "completed", exit: 0, at: 6)
        let change: [String: Any] = ["type": "fileChange", "id": "f1", "status": "completed", "changes": [
            ["path": "/Users/vors/Projekty/checkout-api/src/lib.rs", "kind": ["type": "update"], "diff": "@@ -1,2 +1,2 @@\n-old\n+new\n keep\n"]]]
        notify("item/started", ["item": change], 7)
        notify("item/completed", ["item": change], 8)
        suite.expect(state.snapshot(now: E.at(9), previews: true).sessions.first?.handoff == nil, "nothing while the turn runs")
        notify("turn/completed", ["turn": ["id": "u1", "status": "completed"]], 9)
        let handoff = state.snapshot(now: E.at(10), previews: true).sessions.first?.handoff
        suite.expect(handoff?.checks.map(\.kind) == [.test, .lint], "Codex's commands are matched, ls is not")
        suite.expect(handoff?.checks.first?.outcome == .failed && handoff?.checks.first?.exitCode == 101,
                     "a command that exits non-zero failed, its exit code kept")
        suite.expect(handoff?.checks.first?.label == "cargo test", "the label is the command Codex's terminal shows")
        suite.expect(handoff?.checks.last?.outcome == .passed && handoff?.checks.last?.exitCode == 0, "exit 0 passed")
        suite.expect(handoff?.changed.first?.path == "src/lib.rs" && handoff?.added == 1 && handoff?.removed == 1
                     && handoff?.diffs.count == 1, "the file change counts, with its diff")
        suite.expect(handoff?.open.map(\.source) == [.check], "the failed tests are open")

        let quiet = state.snapshot(now: E.at(10), previews: false).sessions.first?.handoff
        suite.expect(quiet?.checks.first?.label == nil && quiet?.diffs.isEmpty == true && quiet?.changed.first?.path == nil,
                     "without previews no label, path or diff goes out")
        state.setPreviews(false)
        state.setPreviews(true)
        let purged = state.snapshot(now: E.at(10), previews: true).sessions.first?.handoff
        suite.expect(purged?.checks.first?.label == nil && purged?.diffs.isEmpty == true, "turning previews off forgets them")

        notify("turn/started", ["turn": ["id": "u2"]], 20)
        command("c4", "npm run build", status: "failed", exit: nil, at: 21)
        command("c5", "npm test", status: "declined", exit: nil, at: 22)
        notify("turn/completed", ["turn": ["id": "u2", "status": "completed"]], 23)
        let next = state.snapshot(now: E.at(24), previews: true).sessions.first
        suite.expect(next?.handoff?.checks.map(\.kind) == [.build, .test] && next?.handoff?.checks.first?.outcome == .failed
                     && next?.handoff?.changedCount == 0, "the next turn counts its own; a failed status fails")
        suite.expect(next?.handoff?.checks.last?.outcome == .unknown, "a declined command never ran: unknown")
        suite.expect(next?.sessionHandoff?.checks.map(\.kind) == [.test, .lint, .build, .test] && next?.sessionHandoff?.changedCount == 1
                     && next?.sessionHandoff?.diffs.isEmpty == true,
                     "the whole thread keeps each command's latest run, and no diffs")
    }

    // MARK: Other agents

    static func hookAgents(_ suite: TestSuite) {
        let tracker = AgentHookSessions()
        let now = AgentHookSessionTests.now
        func gemini(_ hook: String, _ extra: [String: Any], at seconds: TimeInterval, policy: ClaudeContentPolicy) {
            var event: [String: Any] = ["hook_event_name": hook, "session_id": "g1", "cwd": "/w/app"]
            event.merge(extra) { $1 }
            AgentHookSessionTests.feed(tracker, AgentHookSessionTests.envelope("gemini", event), policy: policy,
                                       at: now.addingTimeInterval(seconds))
        }
        for previews in [true, false] {
            let policy = ClaudeContentPolicy(previews: previews)
            gemini("BeforeAgent", ["prompt": "fix it"], at: 0, policy: policy)
            gemini("BeforeTool", ["tool_name": "run_shell_command", "tool_input": ["command": "pnpm run lint"]], at: 1, policy: policy)
            gemini("AfterTool", ["tool_name": "run_shell_command", "tool_input": ["command": "pnpm run lint"],
                                 "tool_response": ["error": "exit 1"]], at: 2, policy: policy)
            let replace: [String: Any] = ["file_path": "/w/app/src/x.ts", "old_string": "a\nb\nc", "new_string": "a\nB\nc\nd"]
            gemini("BeforeTool", ["tool_name": "replace", "tool_input": replace], at: 3, policy: policy)
            gemini("AfterTool", ["tool_name": "replace", "tool_input": replace], at: 4, policy: policy)
            // A write that failed changed nothing.
            let write: [String: Any] = ["file_path": "/w/app/other.ts", "content": "x\n"]
            gemini("BeforeTool", ["tool_name": "write_file", "tool_input": write], at: 4.5, policy: policy)
            gemini("AfterTool", ["tool_name": "write_file", "tool_input": write, "tool_response": ["error": "denied"]], at: 4.6,
                   policy: policy)
            gemini("AfterAgent", ["prompt_response": "Fixed.\n- [ ] Run the e2e suite"], at: 5, policy: policy)
            let session = AgentHookSessionTests.snapshot(tracker, at: now.addingTimeInterval(6), previews: previews).sessions.first
            let handoff = session?.handoff
            suite.expect(handoff?.checks.map(\.kind) == [.lint] && handoff?.checks.first?.outcome == .failed,
                         "a hook agent's shell runs a check, failed as its hook says (previews \(previews))")
            suite.expect(handoff?.changedCount == 1 && handoff?.changed.first?.path == (previews ? "src/x.ts" : nil)
                         && handoff?.added == 2 && handoff?.removed == 1,
                         "its edit changed one file, its lines read from the edit's input (previews \(previews))")
            suite.expect(handoff?.open.map(\.source) == (previews ? [.check, .reply] : [.check]),
                         "open: the failed check, and the reply's item with previews (previews \(previews))")
            suite.expect(session?.timeline.allSatisfy { $0.handoff == nil } == true, "no marks go out")
        }

        // Aider never tells a command failed.
        let aider = AgentHookSessions()
        let id = "aider-1"
        func ingest(_ kind: AgentHookEvent.Kind, _ seconds: TimeInterval) {
            aider.ingest(AgentHookEvent(provider: .aider, sessionID: id, pid: 0, cwd: "/w/app",
                                        date: now.addingTimeInterval(seconds), kind: kind), now: now.addingTimeInterval(seconds))
        }
        ingest(.prompt(nil), 0)
        let use = AgentHookMessage.toolUse("Bash", input: ["command": "pytest -q"], at: now.addingTimeInterval(1),
                                           policy: ClaudeContentPolicy(previews: false))
        ingest(.toolStarted(use), 1)
        ingest(.toolFinished(id: use.id, name: "Bash", inputKey: use.inputKey, failed: false, started: nil), 2)
        ingest(.stopped(lastText: nil, failed: false), 3)
        let check = AgentHookSessionTests.snapshot(aider, at: now.addingTimeInterval(4), previews: false).sessions.first?.handoff?.checks.first
        suite.expect(check?.kind == .test && check?.outcome == .unknown, "Aider's result stays unknown")

        // The next prompt starts the turn's ledger anew.
        ingest(.prompt(nil), 10)
        ingest(.stopped(lastText: nil, failed: false), 11)
        suite.expect(AgentHookSessionTests.snapshot(aider, at: now.addingTimeInterval(12), previews: false).sessions.first?.handoff == nil,
                     "a turn that ran nothing has no handoff")
    }

    static func openItems(_ suite: TestSuite) {
        let tasks = ClaudeTaskProgress.from([("Deploy to staging", "", .current), ("Write tests", "", .done)], previews: true)
        let open = SessionHandoff.openItems(tasks: tasks, checks: [], lastText: "## Next steps\n- deploy to staging\n- Tell the team",
                                            previews: true)
        suite.expect(open.map(\.text) == ["Deploy to staging", "Tell the team"], "the reply's items skip the tasks it repeats")
        let counted = SessionHandoff.openItems(tasks: ClaudeTaskProgress(done: 1, total: 4), checks: [], lastText: nil, previews: false)
        suite.expect(counted.count == 3 && counted.allSatisfy { $0.source == .task && $0.text == nil },
                     "without previews, the tasks left as counts")
        suite.expect(SessionHandoff.relative("/w/app/a.swift", to: "/w/app") == "a.swift"
                     && SessionHandoff.relative("/w/apple/a.swift", to: "/w/app") == "/w/apple/a.swift",
                     "only paths inside the folder are shortened")
        suite.expect(SessionHandoffMark.of(tool: "Write", input: ["file_path": "/w/a"], previews: false)?.path == nil
                     && SessionHandoffMark.of(tool: "Write", input: ["file_path": "/w/a"], previews: false)?.file != nil,
                     "an edit's mark keeps its path only with previews")
    }

    // MARK: Surfaces

    static func surfaces(_ suite: TestSuite) {
        var handoff = SessionHandoff()
        handoff.open = [SessionHandoff.Open(source: .reply), SessionHandoff.Open(source: .task)]
        let at = NotchAwayTests.at
        let working = NotchAwayTests.session("a", .runningTool) { $0.lastActive = at.addingTimeInterval(-50) }
        let done = NotchAwayTests.session("a", .finished, since: 50) {
            $0.lastActive = at.addingTimeInterval(60)
            $0.handoff = handoff
        }
        let line = NotchAway.lines(since: NotchAway.mark([working], at: at), sessions: [done]).first
        suite.expect(line?.outcome == .finished && line?.open == 2, "the away card's line carries what is open")

        var counts = ClaudeSessionCounts([done, NotchAwayTests.session("b", .finished) { $0.handoff = handoff },
                                          NotchAwayTests.session("c", .idle) { $0.handoff = handoff }])
        suite.expect(counts.open == 4, "finished sessions' open items add up; an idle one's don't")
        let reading = NotchClaudeSessionsSupport.stripReading(counts)
        suite.expect(reading.last?.open == true && reading.last?.count == 4 && reading.dropLast().last?.phase == .finished,
                     "the strip's open count comes after the finished one")
        counts.open = 0
        suite.expect(!NotchClaudeSessionsSupport.stripReading(counts).contains { $0.open }, "none open, no count")

        let text = FeatureStrings.notchClaudeSessions(.enUS)
        suite.expect(text.handoffOpen(2) == "2 open" && text.handoffFiles(1) == "1 file" && text.handoffFiles(3) == "3 files"
                     && text.handoffKind(.typecheck) == "Typecheck" && text.handoffTurnChanges == "Changes in this turn",
                     "the handoff's words")
    }
}
