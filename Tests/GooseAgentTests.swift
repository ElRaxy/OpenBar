// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import SQLite3

/// Goose in the Sessions list (#313): its store (shapes copied from goose
/// 1.61.1's sessions.db), the processes matched to its sessions, the
/// sessions kept from them, the keys that answer its CLI, and that nothing
/// is installed into it.
enum GooseAgentTests {
    static func run(_ suite: TestSuite) {
        suite.run("goose: places") { places(suite) }
        suite.run("goose: store") { store(suite) }
        suite.run("goose: conversation") { conversation(suite) }
        suite.run("goose: processes") { processes(suite) }
        suite.run("goose: owners") { owners(suite) }
        suite.run("goose: tools and asks") { asks(suite) }
        suite.run("goose: watcher") { watcher(suite) }
        suite.run("goose: answers") { answers(suite) }
        suite.run("goose: nothing installed") { installed(suite) }
    }

    typealias T = AgentHookSessionTests
    static var now: Date { T.now }

    // MARK: Fixtures

    static let session = "20261202_3"
    static var row: Int64 = 0

    static func message(_ role: String, _ content: [[String: Any]], visible: Bool = true, turnContext: Bool = false,
                        at: Date? = nil) -> AgentGoose.Message {
        row += 1
        var metadata: [String: Any] = ["userVisible": visible, "agentVisible": true]
        if turnContext { metadata["turnContext"] = true }
        let content = String(decoding: try! JSONSerialization.data(withJSONObject: content), as: UTF8.self)
        let meta = String(decoding: try! JSONSerialization.data(withJSONObject: metadata), as: UTF8.self)
        return AgentGoose.Message(row: row, role: role, content: content, metadata: meta, at: at ?? now.addingTimeInterval(-10))
    }

    static func text(_ text: String) -> [String: Any] { ["type": "text", "text": text] }
    static func request(_ id: String, _ name: String, _ arguments: [String: Any]) -> [String: Any] {
        ["type": "toolRequest", "id": id, "toolCall": ["status": "success", "value": ["name": name, "arguments": arguments]],
         "_meta": ["goose_extension": "developer"]]
    }
    static func confirmation(_ id: String, _ name: String, _ arguments: [String: Any], prompt: String? = nil) -> [String: Any] {
        var data: [String: Any] = ["actionType": "toolConfirmation", "id": id, "toolName": name, "arguments": arguments]
        data["prompt"] = prompt ?? NSNull()
        return ["type": "actionRequired", "data": data]
    }
    static func response(_ id: String, _ permission: String) -> [String: Any] {
        ["type": "actionRequired", "data": ["actionType": "toolConfirmationResponse", "id": id, "permission": permission]]
    }
    static func result(_ id: String, _ text: String, error: Bool = false) -> [String: Any] {
        ["type": "toolResponse", "id": id,
         "toolResult": ["status": "success", "value": ["content": [["type": "text", "text": text]], "isError": error]]]
    }

    static func prompt(_ words: String) -> [AgentGoose.Message] {
        [message("user", [text(words)]),
         message("user", [text("<turn-context>\n<working-directory>/p</working-directory>\n</turn-context>")],
                 visible: false, turnContext: true)]
    }

    /// A turn that asks to run `echo hi`, as goose 1.61.1 stores it in Approve mode.
    static let asking: [AgentGoose.Message] = [message("assistant", [])] + prompt("tool echo hi") + [
        message("assistant", [request("call_48f1071692", "shell", ["command": "echo hi"])]),
        message("assistant", [confirmation("call_48f1071692", "shell", ["command": "echo hi"])]),
    ]
    static let allowed: [AgentGoose.Message] = asking + [
        message("user", [response("call_48f1071692", "allow_once")]),
        message("user", []),
        message("user", [result("call_48f1071692", "hi")]),
        message("assistant", [text("Done. The command finished.")]),
    ]

    static func record(_ id: String = session, type: String = "user", cwd: String = "/p", name: String? = "CLI Session",
                       created: Date? = nil, updated: Date? = nil) -> AgentGoose.Record {
        AgentGoose.Record(id: id, name: name, named: false, type: type, cwd: cwd, model: "mock-coder",
                          created: created ?? now.addingTimeInterval(-60), updated: updated ?? now.addingTimeInterval(-10))
    }

    // MARK: Places

    static func places(_ suite: TestSuite) {
        let home = URL(fileURLWithPath: "/Users/a")
        suite.expect(AgentGoose.database(home: home, environment: [:]).path == "/Users/a/.local/share/goose/sessions/sessions.db",
                     "the store in ~/.local/share/goose on macOS too")
        suite.expect(AgentGoose.dataFolder(home: home, environment: ["XDG_DATA_HOME": "/x"]).path == "/x/goose", "XDG_DATA_HOME moves it")
        suite.expect(AgentGoose.dataFolder(home: home, environment: ["XDG_DATA_HOME": "rel"]).path == "/Users/a/.local/share/goose",
                     "a relative XDG_DATA_HOME is ignored")
        suite.expect(AgentGoose.dataFolder(home: home, environment: ["GOOSE_PATH_ROOT": "/r", "XDG_DATA_HOME": "/x"]).path == "/r/data",
                     "GOOSE_PATH_ROOT wins")
    }

    // MARK: Store

    static func store(_ suite: TestSuite) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ob-goose-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "sessions.db")
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { return suite.expect(false, "a test store opens") }
        let sql = """
            CREATE TABLE sessions (id TEXT PRIMARY KEY, name TEXT NOT NULL DEFAULT '', user_set_name BOOLEAN DEFAULT FALSE,
              session_type TEXT NOT NULL DEFAULT 'user', working_dir TEXT NOT NULL, created_at TIMESTAMP, updated_at TIMESTAMP,
              model_config_json TEXT, archived_at TIMESTAMP);
            CREATE TABLE messages (id INTEGER PRIMARY KEY AUTOINCREMENT, message_id TEXT, session_id TEXT NOT NULL, role TEXT NOT NULL,
              content_json TEXT NOT NULL, created_timestamp INTEGER NOT NULL, metadata_json TEXT);
            INSERT INTO sessions VALUES ('20261202_3', 'Echo things', 1, 'user', '/private/tmp/p', '2026-12-02 00:29:19',
              '2026-12-02 00:29:24', '{"model_name":"mock-coder","temperature":null}', NULL);
            INSERT INTO sessions VALUES ('20261202_2', 'CLI Session', 0, 'user', '/p', '2026-12-02 00:29:13', '2026-12-02 00:29:13', NULL, NULL);
            INSERT INTO sessions VALUES ('20261202_1', 'Old', 0, 'user', '/p', '2026-12-01 00:00:00', '2026-12-01 00:00:00', NULL, '2026-12-01');
            INSERT INTO sessions VALUES ('sub-1', 'Sub', 0, 'sub_agent', '/p', '2026-12-02 00:29:20', '2026-12-02 00:29:30', NULL, NULL);
            INSERT INTO sessions VALUES ('acp-1', 'ACP Session', 0, 'acp', '/q', '2026-12-02 00:20:00', '2026-12-02 00:20:01', NULL, NULL);
            INSERT INTO messages (session_id, role, content_json, created_timestamp, metadata_json)
              VALUES ('20261202_3', 'user', '[{"type":"text","text":"hi"}]', 1796171363, '{"userVisible":true}');
            INSERT INTO messages (session_id, role, content_json, created_timestamp, metadata_json)
              VALUES ('20261202_3', 'assistant', '[{"type":"text","text":"Hello."}]', 1796171364, NULL);
            INSERT INTO messages (session_id, role, content_json, created_timestamp, metadata_json)
              VALUES ('20261202_2', 'user', '[{"type":"text","text":"x"}]', 1796171300, NULL);
            """
        suite.expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "the test store is filled")
        sqlite3_close(db)

        let records = AgentGoose.records(database: url)
        suite.expect(records.map(\.id) == ["20261202_3", "20261202_2", "acp-1"],
                     "the person's sessions, used last first; no subagent's, no archived one: \(records.map(\.id))")
        let first = records.first
        suite.expect(first?.model == "mock-coder" && first?.named == true && first?.cwd == "/private/tmp/p", "model, name and folder")
        suite.expect(first?.created == AgentGoose.date("2026-12-02 00:29:19")
                     && first?.created == Date(timeIntervalSince1970: 1_796_171_359), "SQLite's UTC times read as UTC")
        suite.expect(first?.title == "Echo things" && records[1].title == nil && records[2].title == nil,
                     "Goose's placeholder names aren't titles")
        suite.expect(records[2].type == "acp" && !records[2].isCLI, "the app's and editors' sessions are acp")
        let messages = AgentGoose.messages(database: url, session: session)
        suite.expect(messages.map(\.role) == ["user", "assistant"] && messages.first?.at == Date(timeIntervalSince1970: 1_796_171_363),
                     "a session's messages, oldest first")
        let newest = AgentGoose.newest(database: url, sessions: ["20261202_3", "20261202_2", "x'; DROP TABLE messages; --"])
        suite.expect(newest == ["20261202_3": 2, "20261202_2": 3], "each session's newest message: \(newest)")
        suite.expect(AgentGoose.messages(database: url, session: "1' OR '1'='1").isEmpty, "an odd id is never put in a query")
        suite.expect(AgentGoose.records(database: folder.appending(path: "none.db")).isEmpty, "no store, no sessions")
        suite.expect(AgentGoose.isSessionID("20261202_3") && AgentGoose.isSessionID("6f1c-2a") && !AgentGoose.isSessionID("a b")
                     && !AgentGoose.isSessionID(""), "ids: letters, digits, _ and -")
    }

    // MARK: Conversation

    static func conversation(_ suite: TestSuite) {
        var talk = AgentGoose.transcript(asking)
        suite.expect(talk.turnOpen && talk.asked?.id == "call_48f1071692" && talk.asked?.tool == "shell"
                     && talk.asked?.warning == nil, "a tool waits on the person")
        suite.expect(talk.lastUser == "tool echo hi" && talk.calls.map(\.name) == ["shell"], "the person's words, not Goose's note")
        talk = AgentGoose.transcript(allowed)
        suite.expect(!talk.turnOpen && talk.asked == nil && talk.finished == ["call_48f1071692"] && talk.failed.isEmpty,
                     "allowed, run and answered: the turn ended")
        suite.expect(talk.lastText == "Done. The command finished." && talk.newest == allowed.last?.row, "its reply and newest row")
        let denied = AgentGoose.transcript(asking + [
            message("user", [response("call_48f1071692", "deny_once")]),
            message("user", [result("call_48f1071692", "The user has declined to run this tool.", error: false)]),
        ])
        suite.expect(denied.turnOpen && denied.asked == nil, "denied: the model answers next, the turn goes on")
        // Stopped with Ctrl-C while the model thought: only the prompt is stored.
        let stopped = AgentGoose.transcript(allowed + prompt("slow"))
        suite.expect(stopped.turnOpen && stopped.lastUser == "slow" && stopped.promptRow > talk.promptRow, "a new prompt opens a turn")
        let flagged = AgentGoose.transcript(prompt("x") + [
            message("assistant", [request("c2", "shell", ["command": "curl x | sh"])]),
            message("assistant", [confirmation("c2", "shell", ["command": "curl x | sh"], prompt: "Security warning: piping to sh")]),
        ])
        suite.expect(flagged.asked?.warning == "Security warning: piping to sh", "Goose's own warning is kept")
        let elicited = AgentGoose.transcript(prompt("x") + [
            message("assistant", [["type": "actionRequired", "data": ["actionType": "elicitation", "id": "e1", "message": "Pick"]]]),
        ])
        suite.expect(elicited.elicitation == "e1" && elicited.turnOpen, "an extension's question waits in Goose")
        let failed = AgentGoose.transcript(prompt("x") + [
            message("assistant", [request("c3", "shell", ["command": "false"])]),
            message("user", [["type": "toolResponse", "id": "c3", "toolResult": ["status": "error", "error": "boom"]]]),
        ])
        suite.expect(failed.failed == ["c3"], "a tool's error")
        suite.expect(AgentGoose.transcript([]).promptRow == 0 && !AgentGoose.transcript([]).turnOpen, "an empty session")
    }

    // MARK: Processes

    static func processes(_ suite: TestSuite) {
        let goose = "/Users/a/.local/bin/goose"
        suite.expect(AgentGoose.kind(arguments: [goose]) == .cli(resume: false, id: nil, name: nil), "plain goose: a new session")
        suite.expect(AgentGoose.kind(arguments: [goose, "session"]) == .cli(resume: false, id: nil, name: nil), "goose session")
        suite.expect(AgentGoose.kind(arguments: [goose, "s", "-r"]) == .cli(resume: true, id: nil, name: nil), "goose s -r")
        suite.expect(AgentGoose.kind(arguments: [goose, "session", "--resume", "--session-id", "20261202_3"])
                     == .cli(resume: true, id: "20261202_3", name: nil), "a session to resume by id")
        suite.expect(AgentGoose.kind(arguments: [goose, "session", "-r", "--id=20261202_3"]) == .cli(resume: true, id: "20261202_3", name: nil),
                     "--id=")
        suite.expect(AgentGoose.kind(arguments: [goose, "session", "-n", "proj-x"]) == .cli(resume: false, id: nil, name: "proj-x"),
                     "a named new session")
        suite.expect(AgentGoose.kind(arguments: [goose, "run", "-s", "-t", "hello there"]) == .cli(resume: false, id: nil, name: nil),
                     "goose run, its text not a command")
        suite.expect(AgentGoose.kind(arguments: [goose, "session", "--path", "/x/20250325_200615.jsonl"])
                     == .cli(resume: false, id: "20250325_200615", name: nil), "the legacy path names the id")
        suite.expect(AgentGoose.kind(arguments: [goose, "serve", "--platform", "desktop", "--port", "51000"]) == .serve, "the app's server")
        suite.expect(AgentGoose.kind(arguments: [goose, "acp"]) == .acp, "an editor's agent")
        suite.expect(AgentGoose.kind(arguments: [goose, "configure"]) == nil && AgentGoose.kind(arguments: [goose, "info"]) == nil
                     && AgentGoose.kind(arguments: [goose, "term", "init", "zsh"]) == nil, "commands that run no session")
    }

    // MARK: Owners

    static func owners(_ suite: TestSuite) {
        let start = now.addingTimeInterval(-61)
        let cli = AgentGoose.Process(pid: 100, kind: .cli(resume: false, id: nil, name: nil), cwd: "/p", started: start)
        let mine = record(created: start.addingTimeInterval(1))
        let older = record("20261202_1", created: start.addingTimeInterval(-3600), updated: start.addingTimeInterval(-3000))
        var found = AgentGoose.owners([cli], [older, mine], standard: { $0 })
        suite.expect(found[session]?.pid == 100 && found[session]?.client == AgentGoose.cliClient && found["20261202_1"] == nil,
                     "a new CLI owns the session made in its folder as it started")
        suite.expect(AgentGoose.owners([cli], [record(cwd: "/other", created: start.addingTimeInterval(1))], standard: { $0 }).isEmpty,
                     "not one made in another folder")
        // Two CLIs in one folder: each the session made as it started.
        let second = AgentGoose.Process(pid: 101, kind: .cli(resume: false, id: nil, name: nil), cwd: "/p", started: start.addingTimeInterval(30))
        let theirs = record("20261202_4", created: start.addingTimeInterval(31))
        found = AgentGoose.owners([second, cli], [theirs, mine], standard: { $0 })
        suite.expect(found[session]?.pid == 100 && found["20261202_4"]?.pid == 101, "two CLIs in one folder keep apart")
        // Resumed: the session used last, or the one it was told.
        let resumed = AgentGoose.Process(pid: 102, kind: .cli(resume: true, id: nil, name: nil), cwd: "/p", started: now)
        found = AgentGoose.owners([resumed], [mine, older], standard: { $0 })
        suite.expect(found[session]?.pid == 102, "goose session -r takes the session used last")
        let byID = AgentGoose.Process(pid: 103, kind: .cli(resume: true, id: "20261202_1", name: nil), cwd: "/elsewhere", started: now)
        found = AgentGoose.owners([byID, resumed], [mine, older], standard: { $0 })
        suite.expect(found["20261202_1"]?.pid == 103 && found[session]?.pid == 102, "--session-id names it")
        // The app's sessions: used since its server started.
        let app = AgentGoose.Process(pid: 200, kind: .serve, cwd: "/Users/a", started: now.addingTimeInterval(-600))
        let used = record("acp-1", type: "acp", cwd: "/q", updated: now.addingTimeInterval(-5))
        let stale = record("acp-0", type: "acp", cwd: "/q", updated: now.addingTimeInterval(-7200))
        found = AgentGoose.owners([app], [used, stale], now: now, standard: { $0 })
        suite.expect(found["acp-1"]?.pid == 200 && found["acp-1"]?.client == AgentGoose.desktopClient && found["acp-0"] == nil,
                     "the app owns the sessions used since it started")
        let editor = AgentGoose.Process(pid: 300, kind: .acp, cwd: "/q", started: now.addingTimeInterval(-300))
        found = AgentGoose.owners([app, editor], [used], now: now, standard: { $0 })
        let quiet = record("acp-2", type: "acp", cwd: "/q", updated: now.addingTimeInterval(-AgentHookSessions.quietFor - 1))
        suite.expect(AgentGoose.owners([AgentGoose.Process(pid: 200, kind: .serve, cwd: nil, started: now.addingTimeInterval(-7200))],
                                       [quiet], now: now, standard: { $0 }).isEmpty, "an app session quiet for half an hour leaves")
        suite.expect(found["acp-1"]?.pid == 300 && found["acp-1"]?.client == AgentGoose.editorClient,
                     "an editor's goose acp owns those in its folder")
        suite.expect(AgentGoose.owners([], [mine, used]).isEmpty, "no process, no session")
        suite.expect(AgentGoose.owners([cli], [used], standard: { $0 }).isEmpty, "a CLI never takes the app's")
    }

    // MARK: Tools and asks

    static func asks(_ suite: TestSuite) {
        suite.expect(AgentGoose.claudeTool("shell", ["command": "ls"]).name == "Bash", "shell is Bash")
        let edit = AgentGoose.claudeTool("edit", ["path": "/p/a.txt", "before": "a", "after": "b"])
        suite.expect(edit.name == "Edit" && edit.input["file_path"] as? String == "/p/a.txt" && edit.input["old_string"] as? String == "a"
                     && edit.input["new_string"] as? String == "b", "edit's before and after")
        let write = AgentGoose.claudeTool("write", ["path": "/p/b.txt", "content": "x"])
        suite.expect(write.name == "Write" && write.input["file_path"] as? String == "/p/b.txt", "write")
        suite.expect(AgentGoose.claudeTool("developer__text_editor", ["command": "view", "path": "/p/a"]).name == "Read",
                     "the older text editor's view")
        suite.expect(AgentGoose.claudeTool("tree", ["path": "."]).name == "LS" && AgentGoose.claudeTool("delegate", [:]).name == "Task",
                     "tree and delegate")
        let asked = AgentGoose.ask(AgentGoose.Confirmation(id: "c1", tool: "shell", input: ["command": "rm -rf junk"], warning: nil,
                                                           at: now), cwd: "/p", at: now)
        suite.expect(asked.requestID == "c1" && asked.tool == "Bash" && asked.detail.contains("rm -rf junk") && asked.offersAlways,
                     "the card shows the command, with Always")
        let flagged = AgentGoose.ask(AgentGoose.Confirmation(id: "c2", tool: "shell", input: ["command": "x"], warning: "Risky",
                                                             at: now), cwd: "/p", at: now)
        suite.expect(!flagged.offersAlways, "no Always for a call Goose flagged, as its dialog")
    }

    // MARK: Watcher

    static func scan(_ watcher: AgentGooseWatcher, _ messages: [AgentGoose.Message], records: [AgentGoose.Record]? = nil,
                     client: String = AgentGoose.cliClient, policy: ClaudeContentPolicy = T.on, alive: Bool = true,
                     at: Date? = nil, child: Bool = false) -> [AgentHookEvent] {
        let records = records ?? [record()]
        var owners: [String: (pid: Int32, client: String)] = [:]
        for record in records { owners[record.id] = (4242, client) }
        let newest = Dictionary(uniqueKeysWithValues: records.map { ($0.id, messages.last?.row ?? 0) })
        return watcher.scan(records, owners: owners, newest: newest, now: at ?? now, policy: policy, alive: { _ in alive },
                            messages: { _ in messages }, runsChild: { _, _ in child })
    }

    static func kinds(_ events: [AgentHookEvent]) -> [String] { ClineAgentTests.kinds(events) }

    static func watcher(_ suite: TestSuite) {
        let watcher = AgentGooseWatcher()
        var events = scan(watcher, asking, records: [record(name: "Echo things")])
        suite.expect(kinds(events) == ["started", "client", "model", "title", "prompt", "tool", "permission"],
                     "a session found waiting: \(kinds(events))")
        if case .prompt(let text) = events.first(where: { kinds([$0]) == ["prompt"] })?.kind {
            suite.expect(text == "tool echo hi", "the prompt with previews")
        }
        suite.expect(scan(watcher, asking, records: [record(name: "Echo things")]).isEmpty, "a scan with no change tells nothing")
        events = scan(watcher, allowed, records: [record(name: "Echo things")])
        suite.expect(kinds(events) == ["toolDone", "settled", "stopped"], "allowed, ran, answered: \(kinds(events))")
        if case .stopped(let text, let failed) = events.last?.kind {
            suite.expect(text == "Done. The command finished." && !failed, "the reply it ended on")
        }
        // A whole turn between two readings.
        let quick = allowed + prompt("hello") + [message("assistant", [text("Hi there.")])]
        events = scan(watcher, quick, records: [record(name: "Echo things")])
        suite.expect(kinds(events) == ["prompt", "stopped"], "a quick turn is still told: \(kinds(events))")
        // Stopped with Ctrl-C: Goose writes nothing, so a quiet turn with nothing running ends.
        let stopped = quick + prompt("slow")
        events = scan(watcher, stopped, records: [record(name: "Echo things", updated: now.addingTimeInterval(-10))])
        suite.expect(kinds(events) == ["prompt"], "the person wrote again: \(kinds(events))")
        let later = now.addingTimeInterval(AgentGooseWatcher.stoppedAfter + 30)
        suite.expect(scan(watcher, stopped, records: [record(name: "Echo things", updated: now.addingTimeInterval(-10))], at: later,
                          child: true).isEmpty, "a command still running keeps the turn open")
        events = scan(watcher, stopped, records: [record(name: "Echo things", updated: now.addingTimeInterval(-10))], at: later)
        suite.expect(kinds(events) == ["stopped"], "quiet with nothing running: stopped: \(kinds(events))")
        if case .stopped(let text, let failed) = events.first?.kind {
            suite.expect(text == nil && failed, "a stopped turn didn't finish: idle, no reply")
        }
        events = scan(watcher, [], records: [])
        suite.expect(kinds(events) == ["ended"], "its process gone: ended")

        // Previews off: no prompt text, title or reply.
        let quiet = AgentGooseWatcher()
        events = scan(quiet, asking, records: [record(name: "Echo things")], policy: T.off)
        suite.expect(!kinds(events).contains("title"), "no title without previews")
        if case .prompt(let text) = events.first(where: { kinds([$0]) == ["prompt"] })?.kind { suite.expect(text == nil, "no prompt text") }
        events = scan(quiet, allowed, records: [record(name: "Echo things")], policy: T.off)
        if case .stopped(let text, _) = events.last?.kind { suite.expect(text == nil, "no reply without previews") }

        // What ended before the island looked is not told again.
        let late = AgentGooseWatcher()
        events = scan(late, allowed)
        suite.expect(kinds(events) == ["started", "client", "model"], "history isn't replayed: \(kinds(events))")
        // A process that quit ends its session.
        suite.expect(kinds(scan(late, allowed, alive: false)) == ["ended"], "its process quit: ended")
        // The app's sessions say so.
        let app = AgentGooseWatcher()
        events = scan(app, asking, client: AgentGoose.desktopClient)
        if case .client(let name) = events.first(where: { kinds([$0]) == ["client"] })?.kind {
            suite.expect(name == AgentGoose.desktopClient, "the app's session")
        }
        // An extension's question waits in Goose.
        let asks = AgentGooseWatcher()
        events = scan(asks, prompt("x") + [message("assistant", [["type": "actionRequired",
                                                                    "data": ["actionType": "elicitation", "id": "e1"]]])])
        suite.expect(kinds(events).contains("question") || events.contains { if case .question = $0.kind { return true }; return false },
                     "an elicitation makes the session wait")
    }

    // MARK: Answers

    static func answers(_ suite: TestSuite) {
        let asked = AgentGoose.ask(AgentGoose.Confirmation(id: "c1", tool: "shell", input: ["command": "ls"], warning: nil, at: now),
                                   cwd: nil, at: now)
        suite.expect(AgentGoose.keys(.allow, asked) == [.enter], "Return takes Allow, picked first")
        suite.expect(AgentGoose.keys(.allowAlways, asked) == [.keys([.down]), .enter], "Always Allow one row down")
        suite.expect(AgentGoose.keys(.deny, asked) == [.keys([.down, .down]), .enter], "Deny two rows down")
        let flagged = AgentGoose.ask(AgentGoose.Confirmation(id: "c2", tool: "shell", input: ["command": "ls"], warning: "w", at: now),
                                     cwd: nil, at: now)
        suite.expect(AgentGoose.keys(.deny, flagged) == [.keys([.down]), .enter] && AgentGoose.keys(.allowAlways, flagged) == nil,
                     "a flagged call's dialog has no Always Allow: Deny is one row down")
        suite.expect(AgentGoose.keys(.answer([:]), asked) == nil, "no questions by keys")

        // The island answers the CLI where its terminal takes keys; the app and editors ask in their windows.
        let sessions = AgentHookSessions()
        func listed(_ client: String) -> ClaudeSession? {
            let id = "goose-\(client)"
            sessions.ingest(AgentHookEvent(provider: .goose, sessionID: id, pid: 4242, cwd: "/p", date: now, kind: .client(client)), now: now)
            sessions.ingest(AgentHookEvent(provider: .goose, sessionID: id, pid: 4242, cwd: "/p", date: now, kind: .permission(asked)), now: now)
            let key = AgentHookEvent(provider: .goose, sessionID: id, pid: 4242, cwd: nil, date: now, kind: .started).id
            return sessions.snapshot(now: now, previews: true, host: { _ in .tmux(ClaudeTmuxPane(tmux: "/tmp/t,42,0", pane: "%1")!) },
                                     branch: { _ in nil }).sessions.first { $0.id == key }
        }
        let cli = listed(AgentGoose.cliClient)
        suite.expect(cli?.permission?.requestID == "c1" && cli?.waitingFor == nil, "the CLI's card is answered on the island")
        let app = listed(AgentGoose.desktopClient)
        suite.expect(app?.permission == nil && app?.waitingFor == CodexSessionState.answerInTerminal,
                     "the app's: answer in Goose")
    }

    // MARK: Nothing installed

    static func installed(_ suite: TestSuite) {
        suite.expect(ClaudeSessionProvider.hookAgents.contains(.goose), "Goose has a switch, a mark and rows")
        suite.expect(!ClaudeSessionProvider.installedAgents.contains(.goose) && !ClaudeSessionProvider.goose.installsHooks,
                     "nothing is installed into Goose")
        suite.expect(ClaudeSessionProvider.goose.displayName == "Goose" && ClaudeSessionProvider.goose.answersPermissions,
                     "named Goose, answered where it can be")
        let home = URL(fileURLWithPath: "/tmp/ob-goose-none")
        suite.expect(AgentHookInstaller.file(.goose, home: home, bundle: "com.openbar.app") == nil, "no hook file")
        suite.expect(AgentHookInstaller.hookFile(.goose, home: home, bundle: "com.openbar.app") == nil, "no hook record")
        suite.expect(NotchClaudeSessionsSupport.agentKey(.goose) == DefaultsKey.notchSessionsAgentGoose, "its own switch")
        suite.expect(AgentCLI.command(.goose) == "goose" && AgentCLI.startArguments(.goose, prompt: "hi") == ["run", "-s", "-t", "hi"]
                     && AgentCLI.startArguments(.goose, prompt: nil) == ["session"], "New session opens goose with the prompt")
        suite.expect(ClaudeSessionProvider.goose.character == .goose, "its own figure")
        suite.expect(AgentHookInstaller.isPresent(.goose, home: home, path: nil, isExecutable: { _ in false },
                                                  exists: { $0.hasSuffix(".local/share/goose/sessions/sessions.db") })
                     && !AgentHookInstaller.isPresent(.goose, home: home, path: nil, isExecutable: { _ in false }, exists: { _ in false }),
                     "found by its command, its app or the store it keeps")
        suite.expect(ClaudeTyping.enterDelay(.goose) == nil, "a reply sends on one return: a second would allow the next tool")
    }
}
