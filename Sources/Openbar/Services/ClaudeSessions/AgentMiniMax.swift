// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import SQLite3

/// MiniMax Code CLI (`mcode`, #320). It runs command hooks in Claude Code's
/// shape from `hooks.json` in its data folder (`MINIMAX_DATA_DIR`, else
/// `MAVIS_DATA_DIR`, else `~/.minimax`), with the agent's own process as the
/// hooks' parent. The file only runs while its top-level `enabled` is true.
///
/// Its permission hook runs before its own dialog shows, and the dialog only
/// opens once the hook answered nothing; it gives a hook at most ten seconds.
/// So the island holds a tool's request for a few seconds, answers it when the
/// person does, and lets it go before MiniMax would give up on it: then the
/// dialog shows in the terminal and the island answers it with keys, or the
/// row says to answer it in MiniMax. A question (`ask_user`) and a plan
/// (`ExitPlanMode`) reach no permission hook: their tool hooks and `Stop` come
/// at once and MiniMax waits in its own dialog, answered by keys too.
enum AgentMiniMax {
    /// The events the island hears. MiniMax runs no `SessionEnd` when the
    /// person quits: a session leaves the list with its process.
    static let events = ["SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PermissionRequest",
                         "PostToolUse", "Stop"]

    static let questionTool = "ask_user"
    static let planTool = ClaudeToolSummary.planTool

    /// MiniMax gives a hook at most ten seconds.
    static let permissionTimeout = 10

    /// How long the island holds a request before it lets MiniMax ask in its
    /// own dialog: a little before MiniMax stops waiting on the hook.
    static let holdLimit: TimeInterval = 8

    // MARK: Places

    /// MiniMax's data folder: `MINIMAX_DATA_DIR`, then `MAVIS_DATA_DIR`, else `~/.minimax`.
    static func folder(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        for key in ["MINIMAX_DATA_DIR", "MAVIS_DATA_DIR"] {
            if let value = environment[key]?.trimmingCharacters(in: .whitespaces), !value.isEmpty {
                return URL(fileURLWithPath: value)
            }
        }
        return home.appending(path: ".minimax")
    }

    static func hooks(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        folder(home: home, environment: environment).appending(path: "hooks.json")
    }

    /// Where MiniMax's installer keeps it, with its launcher in `bin`.
    static func installFolder(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        environment["MCODE_INSTALL_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? home.appending(path: ".minimax-code")
    }

    // MARK: Hooks

    /// The hook for one event, its timeout in seconds as MiniMax reads it.
    static func entry(_ event: String, socket: String, bundle: String) -> [String: Any] {
        let timeout = event == "PermissionRequest" ? permissionTimeout : AgentHookInstaller.eventTimeout
        return ["type": "command", "timeout": timeout,
                "command": AgentHookInstaller.command(.minimax, event: event, socket: socket, bundle: bundle)]
    }

    /// The island's hooks after the person's own. MiniMax runs none of the
    /// file while its `enabled` isn't true; when the island turns it on, the
    /// person's own hooks, which were off with it, are each turned off by
    /// their own `enabled`, as MiniMax's own hook editor does.
    static func installing(into document: [String: Any], socket: String, bundle: String) -> [String: Any] {
        var document = ClaudeHookInstaller.removing(from: document, bundle: bundle)
        var hooks = document["hooks"] as? [String: Any] ?? [:]
        if document["enabled"] as? Bool != true {
            for (event, value) in hooks {
                guard let groups = value as? [[String: Any]] else { continue }
                hooks[event] = groups.map { group -> [String: Any] in
                    guard let entries = group["hooks"] as? [[String: Any]] else { return group }
                    var group = group
                    group["hooks"] = entries.map { entry -> [String: Any] in
                        var entry = entry
                        entry["enabled"] = false
                        return entry
                    }
                    return group
                }
            }
            document["enabled"] = true
        }
        for event in events {
            var group: [String: Any] = ["hooks": [entry(event, socket: socket, bundle: bundle)]]
            if AgentHookInstaller.claudeToolEvents.contains(event) { group["matcher"] = "*" }
            hooks[event] = (hooks[event] as? [[String: Any]] ?? []) + [group]
        }
        document["hooks"] = hooks
        return document
    }

    /// The file without the island's hooks. MiniMax refuses a file with no
    /// `hooks` object, so an empty one stays; `enabled` is left as it is.
    static func removing(from document: [String: Any], bundle: String) -> [String: Any] {
        var document = ClaudeHookInstaller.removing(from: document, bundle: bundle)
        if document["hooks"] == nil { document["hooks"] = [String: Any]() }
        return document
    }

    /// Installed when the file runs and every event holds the current hook;
    /// outdated when some other hook of the island's is there.
    static func state(_ document: [String: Any], socket: String, bundle: String) -> AgentHookInstaller.State {
        let hooks = document["hooks"] as? [String: Any] ?? [:]
        let current = document["enabled"] as? Bool == true && events.allSatisfy { event in
            (hooks[event] as? [[String: Any]] ?? []).contains { group in
                (group["hooks"] as? [[String: Any]] ?? []).contains {
                    NSDictionary(dictionary: $0).isEqual(to: entry(event, socket: socket, bundle: bundle))
                }
            }
        }
        if current { return .installed }
        return ClaudeHookInstaller.hasAny(in: document, bundle: bundle) ? .outdated : .missing
    }

    /// What the permission hook prints: allow or deny. MiniMax takes no rule
    /// from a hook, so Always is only offered in its own dialog.
    static func reply(_ decision: ClaudeHookMessage.Decision) -> Data? {
        let body: [String: Any]
        switch decision {
        case .allow, .allowAlways: body = ["behavior": "allow"]
        case .deny: body = ["behavior": "deny", "message": ClaudeHookMessage.denyMessage]
        case .approvePlan, .answer: return nil
        }
        let output: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": body]]
        return try? JSONSerialization.data(withJSONObject: output, options: [.sortedKeys])
    }

    // MARK: Tools

    /// MiniMax's tools by Claude Code's names. With programmatic tool calls
    /// on (its terminal's default) the model writes a `run_code` program,
    /// and each tool the program calls has hooks of its own.
    static func claudeInput(_ raw: String, _ input: [String: Any]) -> [String: Any] {
        var out = input
        if let path = input["path"] as? String, input["file_path"] == nil, raw == "read" || raw == "write" {
            out["file_path"] = path
        }
        return out
    }

    // MARK: Questions and plans

    /// The questions of an `ask_user` call: one to four steps, each with two
    /// to four options, single or multiple choice.
    static func questions(in input: [String: Any]) -> [ClaudeQuestion]? {
        guard let steps = input["steps"] as? [[String: Any]] else { return nil }
        let list = steps.map { step -> [String: Any] in
            var item: [String: Any] = ["question": step["question"] as? String ?? "",
                                       "options": step["options"] as? [[String: Any]] ?? [],
                                       "multiSelect": step["selectionMode"] as? String == "multiple"]
            if let header = step["header"] as? String { item["header"] = header }
            return item
        }
        guard let questions = ClaudeQuestion.questions(in: ["questions": list]), !questions.isEmpty else { return nil }
        return questions
    }

    /// The id MiniMax gives a question or a plan it waits on, from its tool's result.
    static func waitID(_ response: Any?) -> String? {
        guard let details = (response as? [String: Any])?["details"] as? [String: Any],
              details["waiting_for_user"] as? Bool == true else { return nil }
        let id = details["request_id"] as? String ?? details["requestId"] as? String
        return id.flatMap { isRequestID($0) ? $0 : nil }
    }

    /// MiniMax's request ids: `ask_` and hex digits, which can sit in a query as they are.
    static func isRequestID(_ id: String) -> Bool {
        id.hasPrefix("ask_") && id.count <= 64 && id.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "_"
        }
    }

    /// The question an `ask_user` call asks, once MiniMax waits on it.
    static func asked(questions input: [String: Any], request: String, at now: Date) -> ClaudePermission? {
        guard let questions = questions(in: input) else { return nil }
        let claude: [String: Any] = ["questions": questions.map { question -> [String: Any] in
            ["question": question.question, "header": question.header ?? "", "multiSelect": question.multiSelect,
             "options": question.options.map { ["label": $0.label, "description": $0.description ?? ""] }]
        }]
        let full = ClaudeToolSummary.permissionDetail(name: ClaudeQuestion.tool, input: claude)
        let content = PermissionContent(full: full, complete: true, originalLength: full.unicodeScalars.count)
        var permission = ClaudePermission(
            requestID: request, tool: ClaudeQuestion.tool, summary: questions.first.map { ClaudeToolSummary.clip($0.question) },
            detail: content.preview, content: content, offersAlways: false, since: now,
            inputKey: ClaudeToolSummary.inputKey(name: ClaudeQuestion.tool, input: claude), questions: questions)
        permission.inAgentDialog = true
        return permission
    }

    /// The plan MiniMax asks the person to review, read from the file its
    /// result names (`artifacts/plan.md` in the session's folder).
    static func asked(plan path: String?, request: String, cwd: String?, at now: Date) -> ClaudePermission {
        var input: [String: Any] = [:]
        if let text = path.flatMap(planText) { input["plan"] = text }
        let full = ClaudeToolSummary.permissionDetail(name: planTool, input: input)
        let content = PermissionContent(full: full, complete: true, originalLength: full.unicodeScalars.count)
        var permission = ClaudePermission(
            requestID: request, tool: planTool, summary: ClaudeToolSummary.summary(name: planTool, input: input),
            detail: content.preview, content: content, offersAlways: false, since: now,
            inputKey: ClaudeToolSummary.inputKey(name: planTool, input: input),
            diffs: ClaudeFileDiffs.diffs(tool: planTool, input: input, cwd: cwd))
        permission.inAgentDialog = true
        return permission
    }

    /// A plan file's text, at most 256 KB of it; only a `plan.md` is read.
    static func planText(_ path: String) -> String? {
        guard (path as NSString).lastPathComponent == "plan.md", let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 262_144), let text = String(data: data, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    /// Whether the request is answered in MiniMax's own dialog, by keys: a
    /// question or a plan, or a tool's once its hook was let go.
    static func answeredByKeys(_ asked: ClaudePermission) -> Bool {
        asked.asksQuestions || asked.tool == planTool || asked.inAgentDialog
    }

    /// Whether MiniMax waits in a dialog its tool hooks and `Stop` came before:
    /// a question's or a plan's.
    static func waitsAfterStop(_ asked: ClaudePermission?) -> Bool {
        guard let asked else { return false }
        return asked.asksQuestions || asked.tool == planTool
    }

    /// Whether the island can answer the request with keys at all. In a
    /// terminal that sends its keys in one burst with a return after them
    /// (Terminal's `do script`), only a number: a tool's Allow, Always, or a
    /// single question's choice. Anything else is answered in MiniMax.
    static func keyable(_ asked: ClaudePermission, oneBurst: Bool) -> Bool {
        guard answeredByKeys(asked) else { return false }
        guard oneBurst else { return true }
        if asked.asksQuestions {
            return asked.questions.count == 1 && !asked.questions[0].multiSelect
        }
        return asked.tool != planTool
    }

    /// The keys that answer MiniMax's own dialog.
    ///
    /// A tool's dialog takes a number at once: 1 allows, 2 allows from now on;
    /// Escape says no (its 3 opens a field for guidance first). A question's
    /// dialog takes a choice's number at once and moves to the next question,
    /// or sends on the last; in a multiple choice a number ticks it and
    /// Return sends. A typed answer goes on "Other…", the number after the
    /// choices. Escape asks whether to cancel, and Return says yes. A plan's
    /// review opens on "Agree and start implementation": Return takes it,
    /// Escape skips. Each key goes on its own, a moment apart. Nil for an
    /// answer the dialog can't be given by keys.
    static func keys(_ decision: ClaudeHookMessage.Decision, _ asked: ClaudePermission,
                     oneBurst: Bool = false) -> [ClaudeTypingStep]? {
        if asked.tool == planTool {
            guard !oneBurst else { return nil }
            switch decision {
            case .allow, .allowAlways, .approvePlan: return [.enter]
            case .deny: return apart([.escape])
            case .answer: return nil
            }
        }
        if asked.asksQuestions {
            switch decision {
            case .deny: return oneBurst ? nil : apart([.escape, nil])
            case .answer(let answers): return questionKeys(answers, asked.questions, oneBurst: oneBurst)
            default: return nil
            }
        }
        guard asked.inAgentDialog else { return nil }
        switch decision {
        case .allow: return [.keys([.digit(1)])]
        case .allowAlways: return [.keys([.digit(2)])]
        case .deny: return oneBurst ? nil : apart([.escape])
        default: return nil
        }
    }

    static let keyGap = 0.08

    /// Keys pressed one by one, a moment apart; nil stands for Return.
    private static func apart(_ keys: [ClaudeKey?]) -> [ClaudeTypingStep] {
        keys.flatMap { key -> [ClaudeTypingStep] in [key.map { .keys([$0]) } ?? .enter, .wait(keyGap)] }
    }

    /// Each question's answer as keys, in the dialog's order.
    static func questionKeys(_ answers: [String: [String]], _ questions: [ClaudeQuestion],
                             oneBurst: Bool = false) -> [ClaudeTypingStep]? {
        guard !questions.isEmpty else { return nil }
        var steps: [ClaudeTypingStep] = []
        for question in questions {
            let picked = (answers[question.question] ?? (questions.count == 1 && answers.count == 1 ? answers.values.first : nil))?
                .filter { !$0.isEmpty } ?? []
            guard !picked.isEmpty else { return nil }
            let labels = question.options.map(\.label)
            guard labels.count < 9 else { return nil }
            if question.multiSelect {
                // Only its choices: a typed answer beside ticks isn't one the keys can give.
                var digits: [ClaudeKey?] = []
                for label in Set(picked) {
                    guard let index = labels.firstIndex(of: label) else { return nil }
                    digits.append(.digit(index + 1))
                }
                steps += apart(digits.sorted { ($0?.bytes ?? "") < ($1?.bytes ?? "") } + [nil])
            } else if let index = labels.firstIndex(of: picked[0]) {
                steps += apart([.digit(index + 1)])
            } else {
                // Typed on "Other…", the number after the choices.
                guard !oneBurst else { return nil }
                steps += apart([.digit(labels.count + 1)])
                steps += [.paste(picked[0]), .wait(0.15), .enter]
            }
            steps.append(.wait(0.3))
        }
        if oneBurst {
            // One digit, sent alone: Terminal's return after it lands in the empty composer.
            return steps.count == 3 ? [steps[0]] : nil
        }
        return steps
    }

    // MARK: Store

    /// MiniMax's store, where it keeps what each question and plan review
    /// became.
    static func store(folder: URL) -> URL {
        folder.appending(path: "v2/sqlite/runtime-state.sqlite")
    }

    /// Whether MiniMax no longer waits on its question or plan review: the
    /// person answered, skipped or dismissed it in MiniMax. A dismissed
    /// question and a skipped plan run no hook, so only its store tells;
    /// anything but `pending` there is closed. Only that request's status is read.
    static func closed(_ request: String, folder: URL) -> Bool {
        guard isRequestID(request) else { return false }
        let path = store(folder: folder).path
        guard FileManager.default.fileExists(atPath: path) else { return false }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let db else { return false }
        sqlite3_busy_timeout(db, 300)
        var stmt: OpaquePointer?
        let sql = "SELECT status FROM questionnaire_requests WHERE request_id = '\(request)' LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW, let raw = sqlite3_column_text(stmt, 0) else { return false }
        return String(cString: raw) != "pending"
    }
}

extension AgentMiniMax {
    /// The tool that runs a program of other tools, each heard on its own.
    static let programTool = "run_code"

    /// Whether a tool's result says it failed: MiniMax marks `isError`, or a
    /// command's run that didn't succeed.
    static func failed(_ response: Any?) -> Bool {
        guard let response = response as? [String: Any] else { return false }
        if response["isError"] as? Bool == true { return true }
        let execution = ((response["details"] as? [String: Any])?["execution"] as? [String: Any])?["status"] as? String
        return execution != nil && execution != "succeeded"
    }
}
