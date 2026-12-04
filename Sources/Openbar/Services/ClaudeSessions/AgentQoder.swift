// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Alibaba's Qoder (#318): Qoder CLI (`qodercli`) and the agent of the Qoder
/// IDE, which read the same hooks, in Claude Code's format with Claude Code's
/// tools, from `~/.qoder/settings.json` (`QODER_CONFIG_DIR` moves the
/// folder), with the agent's own process as the hooks' parent. Qoder CN
/// keeps its own `~/.qoder-cn` and QoderWork its `~/.qoderwork`, which the
/// person can add on the Hooks page.
///
/// Its permission hook runs while its own dialog is up, as Claude Code's
/// does: the island's answer, printed by the hook, wins if it comes first,
/// and Qoder stops the hook once the person answered in it. A question
/// (`AskUserQuestion`) is a permission request too, answered with the
/// question's input and the answers in it; a plan (`ExitPlanMode`) is
/// approved through the same hook, its text read from the plan file Qoder
/// wrote. Always adds the rule Qoder suggested.
///
/// The Qoder IDE's agent runs the same hooks from its language server, and
/// waits for the permission hook too, but takes no decision from it: its own
/// dialog only shows once the hook is done. So the island never holds what
/// the IDE asks; it shows the session waiting, answered in the IDE.
enum AgentQoder {
    /// Every event the island hears. `StopFailure` ends a turn an error ended.
    static let events = ["SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                         "PostToolUseFailure", "PermissionRequest", "Stop", "StopFailure"]

    static let questionTool = ClaudeQuestion.tool
    static let planTool = ClaudeToolSummary.planTool

    /// The client the island names the IDE's agent by.
    static let ideClient = "ide"

    /// The Qoder IDE, built on VS Code: its integrated terminal runs `qodercli` too.
    static let ide = ClaudeIDE(bundle: "com.qoder.ide", name: "Qoder")

    /// Whether an event comes from the IDE's agent: it adds an `extra` block
    /// (the signed-in account, which the island never reads) and keeps its
    /// transcripts in a `transcript` folder of the project's.
    static func fromIDE(_ json: [String: Any]) -> Bool {
        json["extra"] is [String: Any] || (json["transcript_path"] as? String)?.contains("/transcript/") == true
    }

    /// What an IDE session is shown as running in: the editor whose
    /// window the session is in, Qoder when it can't be told.
    static func editorName(_ host: ClaudeSessionHost) -> String {
        switch host {
        case .ide, .app: return AgentCline.editorName(host)
        default: return ide.name
        }
    }

    /// The model as Qoder shows it: its "Auto" choice is `auto` in places.
    static func modelName(_ id: String) -> String {
        id.lowercased() == "auto" ? "Auto" : id
    }

    // MARK: Places

    /// Qoder's folder: `QODER_CONFIG_DIR`, or `~/.qoder`.
    static func folder(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        environment["QODER_CONFIG_DIR"].flatMap { value in
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : URL(fileURLWithPath: trimmed)
        } ?? home.appending(path: ".qoder")
    }

    static func settings(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        folder(home: home, environment: environment).appending(path: "settings.json")
    }

    // MARK: Hooks

    /// The hook for one event. Qoder reads a command hook's timeout in
    /// seconds and waits that long for the permission hook.
    static func entry(_ event: String, socket: String, bundle: String) -> [String: Any] {
        let timeout = event == "PermissionRequest" ? ClaudeHookInstaller.permissionTimeout : AgentHookInstaller.eventTimeout
        return ["type": "command", "timeout": timeout,
                "command": AgentHookInstaller.command(.qoder, event: event, socket: socket, bundle: bundle)]
    }

    /// What the permission hook prints for the person's decision, as Claude
    /// Code's does. Always adds the rules Qoder suggested; answers go back in
    /// the question's own input; a plan is approved in the mode the session
    /// runs in, as Qoder's own "Yes, start executing" does.
    static func reply(_ decision: ClaudeHookMessage.Decision, input: [String: Any]? = nil, suggestions: Any? = nil,
                      plan: Bool = false) -> Data? {
        var body: [String: Any]
        switch decision {
        case .allow, .approvePlan: body = ["behavior": "allow"]
        case .allowAlways:
            body = ["behavior": "allow"]
            if let suggestions, (suggestions as? [Any])?.isEmpty == false { body["updatedPermissions"] = suggestions }
        case .deny:
            body = ["behavior": "deny",
                    "message": input != nil ? ClaudeHookMessage.skipMessage
                        : plan ? ClaudeHookMessage.planDenyMessage : ClaudeHookMessage.denyMessage]
        case .answer(let answers):
            guard var updated = input else { return nil }
            // One answer goes as text; several, for a question that takes
            // more than one, as one text, as Qoder shows them.
            updated["answers"] = answers.mapValues { $0.joined(separator: ", ") }
            body = ["behavior": "allow", "updatedInput": updated]
        }
        let output: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": body]]
        return try? JSONSerialization.data(withJSONObject: output, options: [.sortedKeys])
    }

    /// The plan Qoder wrote for the session, which its `ExitPlanMode` call
    /// doesn't carry: the newest file in the `plans` folder beside
    /// `projects`, as CodeBuddy keeps them.
    static func planText(transcript path: String?, now: Date = Date()) -> String? {
        guard let path, !path.isEmpty else { return nil }
        return AgentCodeBuddy.planText(folder: URL(fileURLWithPath: path), now: now)
    }
}
