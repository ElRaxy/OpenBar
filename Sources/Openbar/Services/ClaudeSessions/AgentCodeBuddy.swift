// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Tencent's CodeBuddy (#319): CodeBuddy Code (`codebuddy`, `cbc`) and the
/// agent of the CodeBuddy IDE. Both run hooks in Claude Code's format from
/// `~/.codebuddy/settings.json` (`CODEBUDDY_CONFIG_DIR` moves the folder;
/// CodeBuddy CN keeps the same one), with the agent's own process as the
/// hooks' parent.
///
/// CodeBuddy Code's permission hook runs before its own dialog shows, and
/// the dialog only opens once the hook answered nothing: the island holds a
/// tool's request and answers it, and lets it go when the person opens the
/// session to answer in CodeBuddy. A question (`AskUserQuestion`) and a plan
/// (`ExitPlanMode`) never reach that hook: CodeBuddy only tells of them with
/// a `permission_prompt` note, so the island reads what they ask from the
/// session's transcript and answers CodeBuddy's dialog with keys. The IDE
/// runs no permission hook: what it asks is answered in the IDE.
enum AgentCodeBuddy {
    /// Every event the island hears. `Notification` carries
    /// `permission_prompt`; `StopFailure` ends a turn an error ended.
    static let events = ["SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                         "PostToolUseFailure", "PermissionRequest", "Notification", "Stop", "StopFailure"]

    static let questionTool = ClaudeQuestion.tool
    static let planTool = ClaudeToolSummary.planTool

    /// The tools CodeBuddy asks about in its own dialog, never through the hook.
    static let askedInDialog: Set<String> = [questionTool, planTool]

    /// What CodeBuddy Code's hooks name as their client; the IDE's agent
    /// names itself `CodeBuddyIDE`.
    static let cliClient = "CLI"

    /// The IDE agent's question tool. It shows the question and returns at
    /// once, both its tool hooks with it, and the IDE then waits: the answer
    /// comes as the next prompt, with no `Stop` between.
    static let ideQuestionTools: Set<String> = ["ask_followup_question", ClaudeQuestion.tool]

    /// The IDE, built on VS Code: its integrated terminal runs `codebuddy` too.
    static let ide = ClaudeIDE(bundle: "com.tencent.codebuddy", name: "CodeBuddy")
    /// What a session of CodeBuddy's agent in an editor is shown as running
    /// in: the editor itself (the CodeBuddy IDE, or VS Code or a JetBrains
    /// IDE with CodeBuddy's plugin), CodeBuddy when it can't be told.
    static let ideName = "CodeBuddy"

    static func editorName(_ host: ClaudeSessionHost) -> String {
        switch host {
        case .jetbrains(let bundle, let ide): return ClaudeJetBrains.name(bundle: bundle, ide: ide)
        case .ide, .app: return AgentCline.editorName(host)
        default: return ideName
        }
    }

    /// The model as CodeBuddy shows it: its "Auto" choice is named
    /// `default-model` in its hooks.
    static func modelName(_ id: String) -> String {
        id == "default-model" ? "Auto" : id
    }

    // MARK: Places

    /// CodeBuddy's folder: `CODEBUDDY_CONFIG_DIR`, or `~/.codebuddy`.
    static func folder(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        environment["CODEBUDDY_CONFIG_DIR"].flatMap { value in
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : URL(fileURLWithPath: trimmed)
        } ?? home.appending(path: ".codebuddy")
    }

    static func settings(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        folder(home: home, environment: environment).appending(path: "settings.json")
    }

    // MARK: Hooks

    /// The hook for one event. CodeBuddy reads a command hook's timeout in
    /// seconds and waits that long for the permission hook, with no cap of
    /// its own.
    static func entry(_ event: String, socket: String, bundle: String) -> [String: Any] {
        let timeout = event == "PermissionRequest" ? ClaudeHookInstaller.permissionTimeout : AgentHookInstaller.eventTimeout
        return ["type": "command", "timeout": timeout,
                "command": AgentHookInstaller.command(.codebuddy, event: event, socket: socket, bundle: bundle)]
    }

    /// What the permission hook prints: allow or deny. CodeBuddy takes no
    /// rule from a hook, so Always is never offered.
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

    /// How long the island holds a request before it lets CodeBuddy ask in
    /// its own dialog: a little before the hook's own timeout.
    static let holdLimit = TimeInterval(ClaudeHookInstaller.permissionTimeout - 15)

    // MARK: Dialogs

    /// The tool a `permission_prompt` note asks about: "needs your
    /// permission to use AskUserQuestion".
    static func notedTool(_ message: String?) -> String? {
        guard let message, let range = message.range(of: "permission to use ", options: .backwards) else { return nil }
        let tool = message[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return tool.isEmpty ? nil : tool
    }

    /// The question or plan CodeBuddy's dialog shows, read from the last call
    /// of `tool` in the session's transcript, where CodeBuddy writes it before
    /// asking. Only the transcript's end is read, and only that call is kept.
    static func asked(_ tool: String, transcript path: String, cwd: String?, at now: Date) -> ClaudePermission? {
        guard askedInDialog.contains(tool), let call = lastCall(tool, transcript: path) else { return nil }
        let input = call.input
        if tool == questionTool {
            guard let questions = ClaudeQuestion.questions(in: input) else { return nil }
            let full = ClaudeToolSummary.permissionDetail(name: tool, input: input)
            let content = PermissionContent(full: full, complete: true, originalLength: full.unicodeScalars.count)
            var permission = ClaudePermission(
                requestID: call.id, tool: tool, summary: questions.first.map { ClaudeToolSummary.clip($0.question) },
                detail: content.preview, content: content, offersAlways: false, since: now,
                inputKey: ClaudeToolSummary.inputKey(name: tool, input: input), questions: questions)
            permission.inAgentDialog = true
            return permission
        }
        var plan = input
        if (plan["plan"] as? String)?.isEmpty ?? true, let text = planText(folder: URL(fileURLWithPath: path)) { plan["plan"] = text }
        let full = ClaudeToolSummary.permissionDetail(name: tool, input: plan)
        let content = PermissionContent(full: full, complete: true, originalLength: full.unicodeScalars.count)
        var permission = ClaudePermission(
            requestID: call.id, tool: tool, summary: ClaudeToolSummary.summary(name: tool, input: plan),
            detail: content.preview, content: content, offersAlways: false, since: now,
            inputKey: ClaudeToolSummary.inputKey(name: tool, input: plan),
            diffs: ClaudeFileDiffs.diffs(tool: tool, input: plan, cwd: cwd))
        permission.inAgentDialog = true
        return permission
    }

    /// The plan CodeBuddy wrote for a session in plan mode, which its
    /// `ExitPlanMode` call doesn't carry: the newest file in the `plans`
    /// folder beside `projects`, written within the last hour.
    static func planText(folder transcript: URL, now: Date = Date()) -> String? {
        // <folder>/projects/<project>/<session>.jsonl → <folder>/plans
        let plans = transcript.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "plans")
        let files = (try? FileManager.default.contentsOfDirectory(at: plans, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let newest = files.filter { $0.pathExtension == "md" }
            .compactMap { url -> (URL, Date)? in
                guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                      now.timeIntervalSince(date) < 3600 else { return nil }
                return (url, date)
            }
            .max { $0.1 < $1.1 }
        guard let newest, let text = try? String(contentsOf: newest.0, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    /// Whether the request is answered in CodeBuddy's own dialog, by keys:
    /// a question or a plan, or a tool's once its hook was let go.
    static func answeredByKeys(_ asked: ClaudePermission) -> Bool {
        asked.asksQuestions || asked.tool == planTool || asked.inAgentDialog
    }

    /// Whether the island can answer the request with keys at all. Not in
    /// a terminal that sends its keys in one burst with a return after them
    /// (Terminal's `do script`): CodeBuddy takes no number or arrow from a
    /// burst, only the Return, which would only ever say yes. There a
    /// request the hook no longer holds is answered in CodeBuddy.
    static func keyable(_ asked: ClaudePermission, oneBurst: Bool) -> Bool {
        answeredByKeys(asked) && !oneBurst
    }

    /// The keys that answer CodeBuddy's own dialog.
    ///
    /// A tool's dialog takes its choice's number at once: 1 allows, 2 allows
    /// for the session, 3 says no. A plan's takes 1 to go ahead and 2 to keep
    /// planning. A question's dialog opens on its first choice: arrows down
    /// to the one picked, Return takes it and moves to the next question;
    /// in a multiple choice Return ticks the choice under the cursor and
    /// "Submit", two below the last choice, moves on. A typed answer goes on
    /// "Type something", after the choices. Every question ends on a review
    /// tab whose "Submit answers" is picked: one more Return. CodeBuddy reads
    /// one key from each burst a terminal sends, so every key goes on its
    /// own, a moment apart. Nil for an answer its dialog can't take.
    static func keys(_ decision: ClaudeHookMessage.Decision, _ asked: ClaudePermission,
                     oneBurst: Bool = false) -> [ClaudeTypingStep]? {
        guard !oneBurst else { return nil }
        if asked.tool == planTool {
            switch decision {
            case .allow, .allowAlways, .approvePlan: return [.keys([.digit(1)])]
            case .deny: return [.keys([.digit(2)])]
            case .answer: return nil
            }
        }
        if asked.asksQuestions {
            switch decision {
            case .deny: return apart([.escape])
            case .answer(let answers): return questionKeys(answers, asked.questions)
            default: return nil
            }
        }
        guard asked.inAgentDialog else { return nil }
        switch decision {
        case .allow: return [.keys([.digit(1)])]
        case .allowAlways: return [.keys([.digit(2)])]
        case .deny: return [.keys([.digit(3)])]
        default: return nil
        }
    }

    static let keyGap = 0.08

    /// Keys pressed one by one, a moment apart; nil stands for Return.
    private static func apart(_ keys: [ClaudeKey?]) -> [ClaudeTypingStep] {
        keys.flatMap { key -> [ClaudeTypingStep] in [key.map { .keys([$0]) } ?? .enter, .wait(keyGap)] }
    }

    /// Each question's answer as keys, in the dialog's order, and the review's Submit.
    static func questionKeys(_ answers: [String: [String]], _ questions: [ClaudeQuestion]) -> [ClaudeTypingStep]? {
        guard !questions.isEmpty else { return nil }
        var steps: [ClaudeTypingStep] = []
        for question in questions {
            let picked = (answers[question.question] ?? (questions.count == 1 && answers.count == 1 ? answers.values.first : nil))?
                .filter { !$0.isEmpty } ?? []
            guard !picked.isEmpty else { return nil }
            let labels = question.options.map(\.label)
            if question.multiSelect {
                // Only its choices: a typed answer beside ticks isn't one the keys can give.
                var indices: [Int] = []
                for label in picked {
                    guard let index = labels.firstIndex(of: label) else { return nil }
                    indices.append(index)
                }
                var keys: [ClaudeKey?] = []
                var at = 0
                for index in Set(indices).sorted() {
                    keys += Array(repeating: .down, count: index - at) + [nil]
                    at = index
                }
                // "Submit" sits under "Type something", which follows the choices.
                keys += Array(repeating: .down, count: labels.count + 1 - at) + [nil]
                steps += apart(keys)
            } else if let index = labels.firstIndex(of: picked[0]) {
                steps += apart(Array(repeating: .down, count: index) + [nil])
            } else {
                // Typed on "Type something", which follows the choices.
                steps += apart(Array(repeating: .down, count: labels.count))
                steps += [.paste(picked[0]), .wait(0.15), .enter]
            }
            steps.append(.wait(0.3))
        }
        // The review's "Submit answers", already picked.
        steps.append(.enter)
        return steps
    }

    // MARK: Transcript

    /// One call in a transcript: its id and input.
    struct Call {
        let id: String
        let input: [String: Any]
    }

    /// The transcript's last records, newest last, at most 256 KB of its end.
    static func tail(_ path: String, limit: UInt64 = 262_144) -> [[String: Any]] {
        guard let handle = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > limit ? size - limit : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd(), let text = String(data: data, encoding: .utf8) else { return [] }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        // A cut first line isn't a record.
        if start > 0, !lines.isEmpty { lines.removeFirst() }
        return lines.compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
    }

    /// The last call of `tool` in the transcript, with its arguments.
    static func lastCall(_ tool: String, transcript path: String) -> Call? {
        for record in tail(path).reversed() where record["type"] as? String == "function_call" && record["name"] as? String == tool {
            let id = record["callId"] as? String ?? record["id"] as? String ?? UUID().uuidString
            let raw = record["arguments"]
            let input: [String: Any]
            if let text = raw as? String, let parsed = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] {
                input = parsed
            } else {
                input = raw as? [String: Any] ?? [:]
            }
            return Call(id: id, input: input)
        }
        return nil
    }

    /// Whether the session's last call ended unanswered: the person said no
    /// in CodeBuddy's dialog (Escape, or its No), or cancelled a question or
    /// a plan. CodeBuddy runs no hook for that; its transcript records the
    /// call's result as incomplete, and nothing after it.
    static func declined(transcript path: String) -> Bool {
        for record in tail(path, limit: 65_536).reversed() {
            switch record["type"] as? String {
            case "file-history-snapshot", "session-meta", "summary": continue
            case "function_call_result": return record["status"] as? String == "incomplete"
            default: return false
            }
        }
        return false
    }

    /// The transcript of a session in a CodeBuddy folder: CodeBuddy names it
    /// in every hook; this finds it again by the session's id.
    static func transcript(_ session: String, folder: URL) -> String? {
        let projects = folder.appending(path: "projects")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: projects.path) else { return nil }
        for name in names {
            let file = projects.appending(path: name).appending(path: "\(session).jsonl")
            if FileManager.default.fileExists(atPath: file.path) { return file.path }
        }
        return nil
    }
}
