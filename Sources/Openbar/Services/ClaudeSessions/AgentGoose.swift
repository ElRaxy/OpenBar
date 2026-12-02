// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Darwin
import Foundation
import SQLite3

/// Goose, Block's open-source agent (#313): its CLI (`goose session`,
/// `goose run`), its desktop app (which runs `goose serve`) and `goose acp`
/// for editors keep every session in one store, `sessions/sessions.db` in
/// Goose's data folder, a message at a time. A tool Goose asks about is a
/// message of its own there (`toolConfirmation`, under the tool call's id)
/// until the person's answer lands beside it. So the island reads the store
/// and puts nothing into Goose: its hooks run through `sh` on every system
/// (missing on most Windows computers), fire before Goose decides to ask,
/// and say nothing when the person stops a turn either.
///
/// The store names no process, so a session is matched to the `goose`
/// process that runs it: a CLI by its folder and when it started (or the
/// session it was told to resume), the app's and an editor's sessions to
/// their `goose serve` or `goose acp`.
///
/// The CLI's dialog is a menu whose first choice, Allow, is picked: Return
/// allows, arrows down reach Always Allow and Deny. Its prompt takes a reply
/// and Return. The app and editors ask in their own windows.
enum AgentGoose {
    /// Where a session is answered.
    static let cliClient = "cli"
    static let desktopClient = "desktop"
    static let editorClient = "acp"

    // MARK: Places

    /// Goose's data folder: `<GOOSE_PATH_ROOT>/data`, else `goose` in the XDG
    /// data folder (Goose uses it on macOS too).
    static func dataFolder(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let root = environment["GOOSE_PATH_ROOT"], root.hasPrefix("/") { return URL(fileURLWithPath: root).appending(path: "data") }
        if let xdg = environment["XDG_DATA_HOME"], xdg.hasPrefix("/") { return URL(fileURLWithPath: xdg).appending(path: "goose") }
        return home.appending(path: ".local/share/goose")
    }

    static func database(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        dataFolder(home: home, environment: environment).appending(path: "sessions/sessions.db")
    }

    // MARK: Store

    /// A session as Goose's store has it.
    struct Record: Equatable {
        let id: String
        let name: String?
        /// Whether the person named it; otherwise Goose did, from the chat.
        let named: Bool
        /// `user` for the CLI's, `acp` for the app's and editors'.
        let type: String
        let cwd: String
        let model: String?
        let created: Date?
        let updated: Date?

        var isCLI: Bool { type == "user" }

        /// The name worth showing: not one of Goose's placeholders.
        var title: String? {
            guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                  !["CLI Session", "ACP Session", "New Chat", "New session", "New Session"].contains(name) else { return nil }
            return name
        }
    }

    /// The sessions used last, the person's own (not a subagent's, a
    /// schedule's or the terminal integration's).
    static func records(database: URL, limit: Int = 100) -> [Record] {
        let sql = """
            SELECT id, name, user_set_name, session_type, working_dir, created_at, updated_at, model_config_json
            FROM sessions WHERE session_type IN ('user', 'acp') AND archived_at IS NULL
            ORDER BY updated_at DESC LIMIT \(max(1, limit))
            """
        return rows(database, sql) { stmt in
            guard let id = text(stmt, 0) else { return nil }
            let model = text(stmt, 7).flatMap { $0.data(using: .utf8) }
                .flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }?["model_name"] as? String
            return Record(id: id, name: text(stmt, 1), named: sqlite3_column_int64(stmt, 2) != 0, type: text(stmt, 3) ?? "user",
                          cwd: text(stmt, 4) ?? "", model: model.flatMap { $0.isEmpty ? nil : $0 },
                          created: text(stmt, 5).flatMap(date), updated: text(stmt, 6).flatMap(date))
        }
    }

    /// A row of the store's `messages`.
    struct Message: Equatable {
        let row: Int64
        let role: String
        let content: String
        let metadata: String?
        let at: Date?
    }

    /// The session's last messages, oldest first, and the row of its newest.
    static func messages(database: URL, session: String, limit: Int = 400) -> [Message] {
        guard isSessionID(session) else { return [] }
        let sql = """
            SELECT id, role, content_json, metadata_json, created_timestamp FROM messages
            WHERE session_id = '\(session)' ORDER BY id DESC LIMIT \(max(1, limit))
            """
        return rows(database, sql) { stmt in
            let seconds = sqlite3_column_int64(stmt, 4)
            return Message(row: sqlite3_column_int64(stmt, 0), role: text(stmt, 1) ?? "", content: text(stmt, 2) ?? "[]",
                           metadata: text(stmt, 3), at: seconds > 0 ? Date(timeIntervalSince1970: TimeInterval(seconds)) : nil)
        }.reversed()
    }

    /// Each listed session's newest message, so a session is read again only once it changed.
    static func newest(database: URL, sessions: [String]) -> [String: Int64] {
        let ids = sessions.filter(isSessionID)
        guard !ids.isEmpty else { return [:] }
        let list = ids.map { "'\($0)'" }.joined(separator: ",")
        let sql = "SELECT session_id, MAX(id) FROM messages WHERE session_id IN (\(list)) GROUP BY session_id"
        var out: [String: Int64] = [:]
        for (id, row) in rows(database, sql, { stmt -> (String, Int64)? in
            text(stmt, 0).map { ($0, sqlite3_column_int64(stmt, 1)) }
        }) { out[id] = row }
        return out
    }

    /// Goose's ids (`20261202_3`, a UUID for some): letters, digits, `_` and `-`
    /// only, so one can sit in a query as it is.
    static func isSessionID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 128 && id.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "_" || $0 == "-"
        }
    }

    private static func rows<T>(_ database: URL, _ sql: String, _ row: (OpaquePointer) -> T?) -> [T] {
        let path = database.path
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let db else { return [] }
        sqlite3_busy_timeout(db, 300)
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [T] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let value = row(stmt) { out.append(value) }
        }
        return out
    }

    private static func text(_ stmt: OpaquePointer, _ column: Int32) -> String? {
        guard let raw = sqlite3_column_text(stmt, column) else { return nil }
        let value = String(cString: raw)
        return value.isEmpty ? nil : value
    }

    /// The store's times: SQLite's `YYYY-MM-DD HH:MM:SS` in UTC, or RFC 3339.
    static func date(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm:ss.SSS"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return AgentHookMessage.timestamp(text)
    }

    // MARK: Conversation

    /// A tool call in the conversation.
    struct Call: Equatable {
        let id: String
        let name: String
        let input: [String: Any]
        let at: Date?

        static func == (a: Call, b: Call) -> Bool {
            a.id == b.id && a.name == b.name && NSDictionary(dictionary: a.input).isEqual(to: b.input)
        }
    }

    /// A tool call Goose asks the person about.
    struct Confirmation: Equatable {
        let id: String
        let tool: String
        let input: [String: Any]
        /// Goose's own warning, when its security check flagged the call; its
        /// dialog then offers no Always Allow.
        let warning: String?
        let at: Date?

        static func == (a: Confirmation, b: Confirmation) -> Bool {
            a.id == b.id && a.tool == b.tool && a.warning == b.warning && NSDictionary(dictionary: a.input).isEqual(to: b.input)
        }
    }

    /// What the conversation's last messages say.
    struct Transcript: Equatable {
        var calls: [Call] = []
        var finished: Set<String> = []
        var failed: Set<String> = []
        /// Asked about, and not answered yet.
        var asked: Confirmation?
        /// An extension asks the person for something only Goose can show.
        var elicitation: String?
        /// The row of the person's last message, and what it said.
        var promptRow: Int64 = 0
        var lastUser: String?
        var lastText: String?
        /// A turn the person started that hasn't ended with the agent's answer.
        var turnOpen = false
        /// When the conversation last changed.
        var lastAt: Date?
        var newest: Int64 = 0

        var open: Call? { calls.last { !finished.contains($0.id) } }
    }

    static func transcript(_ messages: [Message]) -> Transcript {
        var out = Transcript()
        var confirmations: [String: Confirmation] = [:]
        var answered: Set<String> = []
        var elicitations: [String] = []
        var elicited: Set<String> = []
        for message in messages {
            out.newest = max(out.newest, message.row)
            if let at = message.at { out.lastAt = max(out.lastAt ?? at, at) }
            guard let parts = (try? JSONSerialization.jsonObject(with: Data(message.content.utf8))) as? [[String: Any]],
                  !parts.isEmpty else { continue }
            let metadata = message.metadata.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
            let visible = metadata?["userVisible"] as? Bool ?? true
            var texts: [String] = []
            var acts = false
            for part in parts {
                switch part["type"] as? String {
                case "text":
                    if let text = (part["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                        texts.append(text)
                    }
                case "toolRequest":
                    acts = true
                    guard let id = part["id"] as? String,
                          let value = (part["toolCall"] as? [String: Any])?["value"] as? [String: Any],
                          let name = value["name"] as? String else { continue }
                    out.calls.append(Call(id: id, name: name, input: AgentHookMessage.arguments(value["arguments"]), at: message.at))
                case "toolResponse":
                    acts = true
                    guard let id = part["id"] as? String else { continue }
                    out.finished.insert(id)
                    let result = part["toolResult"] as? [String: Any]
                    let value = result?["value"] as? [String: Any]
                    if result?["status"] as? String == "error" || value?["isError"] as? Bool == true { out.failed.insert(id) }
                case "actionRequired":
                    acts = true
                    guard let data = part["data"] as? [String: Any], let id = data["id"] as? String else { continue }
                    switch data["actionType"] as? String {
                    case "toolConfirmation":
                        let warning = (data["prompt"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                        confirmations[id] = Confirmation(id: id, tool: data["toolName"] as? String ?? "",
                                                         input: AgentHookMessage.arguments(data["arguments"]),
                                                         warning: warning, at: message.at)
                    case "toolConfirmationResponse": answered.insert(id)
                    case "elicitation": elicitations.append(id)
                    case "elicitationResponse": elicited.insert(id)
                    default: break
                    }
                default: continue
                }
            }
            if message.role == "user" {
                // The person's words; Goose's own notes to the model aren't shown to them.
                if !acts, visible, metadata?["turnContext"] as? Bool != true, !texts.isEmpty {
                    out.promptRow = message.row
                    out.lastUser = texts.joined(separator: "\n")
                    out.turnOpen = true
                } else if acts {
                    out.turnOpen = true
                }
            } else if message.role == "assistant" {
                if !texts.isEmpty, visible { out.lastText = texts.joined(separator: "\n") }
                // An answer with nothing more to do ends the turn; a call keeps it going.
                if acts { out.turnOpen = true } else if !texts.isEmpty, out.promptRow > 0 { out.turnOpen = false }
            }
        }
        out.asked = confirmations.values
            .filter { !answered.contains($0.id) && !out.finished.contains($0.id) }
            .max { ($0.at ?? .distantPast) < ($1.at ?? .distantPast) }
        out.elicitation = elicitations.last { !elicited.contains($0) }
        if out.asked != nil || out.elicitation != nil { out.turnOpen = true }
        return out
    }

    // MARK: Processes

    /// What a `goose` process runs.
    enum Kind: Equatable {
        /// `goose session`, `goose run` or plain `goose`: one session, in a
        /// terminal. `id` and `name` are the session it was told to use.
        case cli(resume: Bool, id: String?, name: String?)
        /// `goose serve`: the desktop app's server.
        case serve
        /// `goose acp`: an editor's agent.
        case acp
    }

    struct Process: Equatable {
        let pid: Int32
        let kind: Kind
        let cwd: String?
        let started: Date?
    }

    /// The kind of a `goose` process, from its command line; nil for one
    /// that runs no session (`goose configure`, `goose info`, …).
    static func kind(arguments: [String]) -> Kind? {
        var command: String?
        var resume = false
        var id: String?
        var name: String?
        var index = 1
        let args = arguments
        func value(_ flag: String, at i: inout Int) -> String? {
            let arg = args[i]
            if arg.hasPrefix(flag + "=") { return String(arg.dropFirst(flag.count + 1)) }
            guard i + 1 < args.count else { return nil }
            i += 1
            return args[i]
        }
        while index < args.count {
            let arg = args[index]
            if arg == "--" { break }
            if !arg.hasPrefix("-") {
                if command == nil { command = arg } else if command != "session" && command != "s" && command != "run" { break }
            } else if arg == "-r" || arg == "--resume" {
                resume = true
            } else if arg == "--session-id" || arg == "--id" || arg.hasPrefix("--session-id=") || arg.hasPrefix("--id=") {
                id = value(arg.hasPrefix("--id") ? "--id" : "--session-id", at: &index)
            } else if arg == "-n" || arg == "--name" || arg.hasPrefix("--name=") {
                name = value("--name", at: &index)
            } else if arg == "--path" || arg.hasPrefix("--path=") {
                id = value("--path", at: &index).map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
            }
            index += 1
        }
        switch command {
        case nil, "session", "s", "run": return .cli(resume: resume, id: id, name: name)
        case "serve": return .serve
        case "acp": return .acp
        default: return nil
        }
    }

    /// Goose's processes now: those named `goose` that run sessions.
    static func processes() -> [Process] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard filled > 0 else { return [] }
        return pids.prefix(Int(filled)).compactMap { pid in
            guard pid > 1 else { return nil }
            var name = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
            guard proc_name(pid, &name, UInt32(name.count)) > 0, String(cString: name) == "goose",
                  let kind = kind(arguments: ClaudeZellij.arguments(of: pid)) else { return nil }
            return Process(pid: pid, kind: kind, cwd: ClaudeSessionHosts.cwd(of: pid),
                           started: ClaudeSessionRegistryReader.processStart(pid))
        }
    }

    /// Whether a process started a child since `since`: Goose runs a
    /// shell command as one, and writes nothing until it ends. Extensions
    /// it started with the session are older.
    static func runsChild(_ pid: Int32, since: Date) -> Bool {
        let count = proc_listchildpids(pid, nil, 0)
        guard count > 0 else { return false }
        var children = [Int32](repeating: 0, count: Int(count) + 8)
        let filled = proc_listchildpids(pid, &children, Int32(children.count * MemoryLayout<Int32>.size))
        guard filled > 0 else { return false }
        return children.prefix(Int(filled)).contains { child in
            child > 0 && (ClaudeSessionRegistryReader.processStart(child).map { $0 >= since.addingTimeInterval(-1) } ?? false)
        }
    }

    /// Which process runs each session, and where it is answered: a CLI
    /// its session (named by its command line, or the one it made in its
    /// folder as it started), an editor's `goose acp` those in its folder,
    /// the app's `goose serve` the rest of the app's used since it started.
    /// The app and an editor keep many sessions open: one quiet for half an
    /// hour leaves the list, as Cursor's conversations do.
    static func owners(_ processes: [Process], _ records: [Record], now: Date = Date(),
                       standard: (String) -> String = standardPath) -> [String: (pid: Int32, client: String)] {
        var out: [String: (pid: Int32, client: String)] = [:]
        var claimed: Set<String> = []
        func claim(_ record: Record?, _ process: Process, _ client: String) {
            guard let record, !claimed.contains(record.id) else { return }
            claimed.insert(record.id)
            out[record.id] = (process.pid, client)
        }
        let byStart = processes.sorted { ($0.started ?? .distantPast) < ($1.started ?? .distantPast) }
        let mine = records.filter(\.isCLI)
        for process in byStart {
            guard case .cli(let resume, let id, let name) = process.kind else { continue }
            let free = mine.filter { !claimed.contains($0.id) }
            let here = process.cwd.map(standard)
            let started = process.started ?? .distantPast
            let picked: Record?
            if let id {
                picked = free.first { $0.id == id }
            } else if let name, resume {
                picked = free.filter { $0.name == name }.max { ($0.updated ?? .distantPast) < ($1.updated ?? .distantPast) }
            } else if resume {
                // Goose resumes the session used last, and goes back to its folder.
                let recent = free.sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
                picked = recent.first { here != nil && standard($0.cwd) == here } ?? recent.first
            } else {
                // A new session is made as Goose starts, in its folder.
                picked = free.filter { record in
                    guard let created = record.created, standard(record.cwd) == here else { return false }
                    return created >= started.addingTimeInterval(-5) && created <= started.addingTimeInterval(120)
                        && (name == nil || record.name == name)
                }.min { ($0.created ?? .distantPast) < ($1.created ?? .distantPast) }
            }
            claim(picked, process, cliClient)
        }
        let editors = byStart.filter { $0.kind == .acp }
        let apps = byStart.filter { $0.kind == .serve }
        for record in records where !record.isCLI && !claimed.contains(record.id) {
            let updated = record.updated ?? .distantPast
            guard now.timeIntervalSince(updated) < AgentHookSessions.quietFor else { continue }
            let folder = standard(record.cwd)
            if let editor = editors.last(where: { $0.cwd.map(standard) == folder && updated >= ($0.started ?? .distantPast).addingTimeInterval(-5) }) {
                claim(record, editor, editorClient)
            } else if let app = apps.last(where: { updated >= ($0.started ?? .distantPast).addingTimeInterval(-5) }) {
                claim(record, app, desktopClient)
            } else if editors.count == 1, updated >= (editors[0].started ?? .distantPast).addingTimeInterval(-5) {
                claim(record, editors[0], editorClient)
            }
        }
        return out
    }

    static func standardPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    // MARK: Tools

    /// A call under the name Claude Code gives the same tool, with Claude
    /// Code's arguments, so it reads and sums up alike. Goose's own tools
    /// come bare (`shell`); an extension's as `<extension>__<tool>`.
    static func claudeTool(_ name: String, _ input: [String: Any]) -> (name: String, input: [String: Any]) {
        switch name {
        case "shell", "developer__shell":
            return ("Bash", ["command": input["command"] as? String ?? ""])
        case "write":
            return ("Write", ["file_path": input["path"] as? String ?? "", "content": input["content"] as? String ?? ""])
        case "edit":
            return ("Edit", ["file_path": input["path"] as? String ?? "", "old_string": input["before"] as? String ?? "",
                             "new_string": input["after"] as? String ?? ""])
        case "developer__text_editor":
            let path = input["path"] as? String ?? ""
            switch input["command"] as? String {
            case "view": return ("Read", ["file_path": path])
            case "write": return ("Write", ["file_path": path, "content": input["file_text"] as? String ?? ""])
            default: return ("Edit", ["file_path": path, "old_string": input["old_str"] as? String ?? "",
                                      "new_string": input["new_str"] as? String ?? input["file_text"] as? String ?? ""])
            }
        case "tree":
            return ("LS", ["path": input["path"] as? String ?? ""])
        case "read_image":
            return ("Read", ["file_path": input["source"] as? String ?? ""])
        default:
            return (AgentHookTools.name(.goose, name), input)
        }
    }

    /// The call as the timeline shows it.
    static func use(_ call: Call, at date: Date, policy: ClaudeContentPolicy) -> ClaudeToolUse {
        let tool = claudeTool(call.name, call.input)
        let use = AgentHookMessage.toolUse(tool.name, input: tool.input, at: call.at.map { min($0, date) } ?? date, policy: policy)
        return ClaudeToolUse(id: call.id, name: use.name, summary: use.summary, started: use.started, inputKey: use.inputKey)
    }

    // MARK: Asks

    /// What Goose asks about: the command or change it waits to run. Shown
    /// whatever the previews, since the person decides on it. Always Allow
    /// is offered as Goose's dialog offers it: not for a flagged call.
    static func ask(_ asked: Confirmation, cwd: String?, at date: Date) -> ClaudePermission {
        let tool = claudeTool(asked.tool, asked.input)
        let found = AgentHookMessage.grokAsk(tool.name, input: tool.input, cwd: cwd, at: date)
        var permission = ClaudePermission(requestID: asked.id, tool: found.tool, summary: found.summary, detail: found.detail,
                                          content: found.content, offersAlways: asked.warning == nil, since: date)
        permission.toolID = asked.id
        permission.inputKey = found.inputKey
        permission.diffs = found.diffs
        return permission
    }

    // MARK: Keys

    /// The keys that answer the CLI's dialog: Return takes Allow, picked
    /// first; Always Allow and Deny lie one and two rows down (one for Deny
    /// when Goose flagged the call and left Always Allow out).
    static func keys(_ decision: ClaudeHookMessage.Decision, _ asked: ClaudePermission) -> [ClaudeTypingStep]? {
        switch decision {
        case .allow: return [.enter]
        case .allowAlways: return asked.offersAlways ? [.keys([.down]), .enter] : nil
        case .deny: return [.keys(Array(repeating: .down, count: asked.offersAlways ? 2 : 1)), .enter]
        default: return nil
        }
    }
}

// MARK: Watching the store

/// Turns what Goose's store says into the events hooks would have told, for
/// the island's list of hook agents. Not thread-safe: the service uses it on
/// its queue.
final class AgentGooseWatcher {
    /// A turn the store shows open but that wrote nothing for this long, with
    /// no command running under Goose, was stopped by the person: Goose
    /// writes nothing then.
    static let stoppedAfter: TimeInterval = 5 * 60

    /// What was last told of a session.
    private struct Seen {
        var pid: Int32
        var turnOpen = false
        var promptRow: Int64 = 0
        var told: Set<String> = []
        var finished: Set<String> = []
        var asked: String?
        var elicitation: String?
        var model: String?
        var title: String?
        var client: String?
    }

    private var seen: [String: Seen] = [:]
    /// Each conversation's last reading, kept until a newer message lands.
    private var read: [String: AgentGoose.Transcript] = [:]

    var sessions: Set<String> { Set(seen.keys) }

    /// The events since the last scan. `owners` gives the process that runs
    /// each session and where it is answered; `newest` each session's newest
    /// message, read again only when it moved.
    func scan(_ records: [AgentGoose.Record], owners: [String: (pid: Int32, client: String)], newest: [String: Int64],
              now: Date, policy: ClaudeContentPolicy,
              alive: (Int32) -> Bool = AgentHookSessions.isAlive,
              messages: (String) -> [AgentGoose.Message],
              runsChild: (Int32, Date) -> Bool = AgentGoose.runsChild) -> [AgentHookEvent] {
        var events: [AgentHookEvent] = []
        var live: Set<String> = []
        for record in records {
            guard let owner = owners[record.id], owner.pid > 0, alive(owner.pid) else { continue }
            live.insert(record.id)
            let fresh = seen[record.id] == nil
            var state = seen[record.id] ?? Seen(pid: owner.pid)
            state.pid = owner.pid
            func add(_ kind: AgentHookEvent.Kind) {
                events.append(AgentHookEvent(provider: .goose, sessionID: record.id, pid: owner.pid,
                                             cwd: record.cwd.isEmpty ? nil : record.cwd, date: now, kind: kind))
            }
            var talk = read[record.id] ?? AgentGoose.Transcript()
            if read[record.id] == nil || (newest[record.id] ?? 0) != talk.newest {
                talk = AgentGoose.transcript(messages(record.id))
                read[record.id] = talk
            }
            // A turn that went quiet with nothing running was stopped.
            var turnOpen = talk.turnOpen
            var interrupted = false
            if turnOpen, talk.asked == nil, talk.elicitation == nil {
                let last = [talk.lastAt, record.updated].compactMap { $0 }.max() ?? now
                if now.timeIntervalSince(last) > Self.stoppedAfter, !runsChild(owner.pid, last) {
                    turnOpen = false
                    interrupted = true
                }
            }
            if fresh {
                add(.started)
                // What ended before the island looked isn't told again; a call still open is.
                state.told = Set(talk.calls.map(\.id)).intersection(talk.finished)
                state.finished = talk.finished
                state.promptRow = turnOpen ? 0 : talk.promptRow
            }
            if state.client != owner.client { state.client = owner.client; add(.client(owner.client)) }
            if let model = record.model, state.model != model { state.model = model; add(.model(model)) }
            if policy.previews, let title = record.title, state.title != title { state.title = title; add(.title(title)) }
            // A turn opens once the person wrote: while it runs, or when it
            // already ended between two readings.
            if talk.promptRow > state.promptRow {
                state.promptRow = talk.promptRow
                state.turnOpen = true
                add(.prompt(policy.previews ? talk.lastUser.flatMap { AgentHookMessage.preview($0) } : nil))
            } else if !state.turnOpen, turnOpen {
                state.turnOpen = true
                add(.prompt(nil))
            }
            for call in talk.calls where !state.told.contains(call.id) {
                state.told.insert(call.id)
                add(.toolStarted(AgentGoose.use(call, at: now, policy: policy)))
            }
            for call in talk.calls where talk.finished.contains(call.id) && !state.finished.contains(call.id) {
                state.finished.insert(call.id)
                let tool = AgentGoose.claudeTool(call.name, call.input)
                add(.toolFinished(id: call.id, name: tool.name, inputKey: ClaudeToolSummary.inputKey(name: tool.name, input: tool.input),
                                  failed: talk.failed.contains(call.id), started: call.at))
            }
            if let asked = talk.asked, state.asked != asked.id {
                if let before = state.asked { add(.permissionSettled(before)) }
                state.asked = asked.id
                add(.permission(AgentGoose.ask(asked, cwd: record.cwd, at: now)))
            } else if talk.asked == nil, let before = state.asked {
                state.asked = nil
                add(.permissionSettled(before))
            }
            if let elicitation = talk.elicitation, state.elicitation != elicitation {
                state.elicitation = elicitation
                add(.question)
            } else if talk.elicitation == nil {
                state.elicitation = nil
            }
            if !turnOpen, state.turnOpen {
                state.turnOpen = false
                // A turn the person stopped didn't finish: the row goes idle, with no "done".
                add(.stopped(lastText: interrupted ? nil : policy.previews ? talk.lastText.flatMap { AgentHookMessage.preview($0) } : nil,
                             failed: interrupted))
            }
            seen[record.id] = state
        }
        for (id, state) in seen where !live.contains(id) {
            events.append(AgentHookEvent(provider: .goose, sessionID: id, pid: state.pid, cwd: nil, date: now, kind: .ended))
            seen[id] = nil
        }
        read = read.filter { live.contains($0.key) }
        return events
    }

    /// Forgets the titles told, so they are told again once previews are back on.
    func forgetContent() {
        for id in seen.keys { seen[id]?.title = nil }
    }
}
