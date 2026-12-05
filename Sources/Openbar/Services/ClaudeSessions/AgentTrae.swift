// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CryptoKit
import Foundation

/// ByteDance's TRAE (#317), two agents with hooks in Claude Code's shape.
///
/// The TRAE IDE runs one agent in its editor panel, its SOLO layout and its
/// Agent window alike, and reads `~/.trae/hooks.json` (`~/.trae-cn` for
/// TRAE CN) once its global hooks are switched on in Trae, a switch kept in
/// Trae's own encrypted store that only the person can flip. Its hooks run
/// in Trae's sandbox, from a short-lived shell under its helper process, and
/// carry no transcript, no model and no permission request: Trae asks in its
/// own window, and a hook only hears that it waits (`Notification`). So the
/// island never holds anything from the IDE; the row waits, answered in Trae.
///
/// TRAE CLI 2.0 (`traecli`) reads `~/.trae/cli/hooks.json` (`TRAECLI_HOME`,
/// else `$TRAE_HOME/cli`) and, like Codex, runs a hook only once the person
/// trusted it: it keeps each hook's hash in `traecli.toml` beside the `cli`
/// folder. Its permission hook runs before its own dialog shows, which only
/// opens once the hook answered nothing, so the island holds a tool's
/// request and answers it, and lets it go when the person opens the session.
/// Its questions and plans reach no permission hook: they are shown from the
/// tool's input and answered in its terminal.
enum AgentTrae {
    /// What the IDE's hooks tell. `Notification` says Trae waits on the person.
    static let ideEvents = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "Notification"]

    /// What TRAE CLI's hooks tell. `Interrupt` ends a turn the person stopped.
    static let cliEvents = ["SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PermissionRequest",
                            "PostToolUse", "PostToolUseFailure", "Stop", "Interrupt"]

    static func events(_ provider: ClaudeSessionProvider) -> [String] { provider == .traecli ? cliEvents : ideEvents }

    static let questionTool = ClaudeQuestion.tool
    static let planTool = ClaudeToolSummary.planTool

    /// The TRAE IDE, built on VS Code.
    static let ide = ClaudeIDE(bundle: "com.trae.app", name: "Trae")

    /// The IDE apps whose agent reads `~/.trae/hooks.json`, or TRAE CN's folder.
    static let apps = ["Trae.app", "TRAE.app", "Trae CN.app", "TRAE CN.app"]

    /// What an IDE session is shown as running in: Trae, or the editor it
    /// was told apart as.
    static func editorName(_ host: ClaudeSessionHost) -> String {
        switch host {
        case .ide, .app: return AgentCline.editorName(host)
        default: return ide.name
        }
    }

    // MARK: Places

    /// Trae's folder, which the IDE keeps its hooks in: `~/.trae`.
    static func ideFolder(home: URL) -> URL { home.appending(path: ".trae") }

    static func ideHooks(home: URL) -> URL { ideFolder(home: home).appending(path: "hooks.json") }

    /// TRAE CLI's home folder: `TRAE_HOME`, else `~/.trae`.
    static func home(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        value("TRAE_HOME", environment).map { URL(fileURLWithPath: $0) } ?? ideFolder(home: home)
    }

    /// TRAE CLI's own folder: `TRAECLI_HOME`, else `cli` in its home folder.
    static func cliFolder(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        value("TRAECLI_HOME", environment).map { URL(fileURLWithPath: $0) }
            ?? self.home(home: home, environment: environment).appending(path: "cli")
    }

    static func cliHooks(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        cliFolder(home: home, environment: environment).appending(path: "hooks.json")
    }

    /// The config that holds what the person trusted for the hooks of a
    /// TRAE CLI folder: `traecli.toml` in the folder above it.
    static func cliConfig(folder: URL) -> URL {
        folder.deletingLastPathComponent().appending(path: "traecli.toml")
    }

    private static func value(_ key: String, _ environment: [String: String]) -> String? {
        guard let value = environment[key]?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        return value
    }

    // MARK: Hooks

    /// The hook for one event, its timeout in seconds as Trae reads it. TRAE
    /// CLI waits as long as the permission hook asks and holds `Interrupt` to
    /// three seconds, as its trust hash counts it.
    static func entry(_ provider: ClaudeSessionProvider, event: String, socket: String, bundle: String) -> [String: Any] {
        let timeout = event == "PermissionRequest" ? ClaudeHookInstaller.permissionTimeout
            : event == "Interrupt" ? 3 : AgentHookInstaller.eventTimeout
        return ["type": "command", "timeout": timeout,
                "command": AgentHookInstaller.command(provider, event: event, socket: socket, bundle: bundle)]
    }

    /// The island's groups after the person's own, tool events matching
    /// every tool. Trae's own keys stay as they were; a new IDE file gets the
    /// version Trae writes into its own.
    static func installing(_ provider: ClaudeSessionProvider, into document: [String: Any], socket: String,
                           bundle: String) -> [String: Any] {
        var document = AgentHookInstaller.installingGroups(into: document, events: events(provider), bundle: bundle,
                                                           matched: AgentHookInstaller.claudeToolEvents) {
            entry(provider, event: $0, socket: socket, bundle: bundle)
        }
        if provider == .trae, document["version"] == nil { document["version"] = 1 }
        return document
    }

    /// The file without the island's hooks. Trae's editor writes an empty
    /// `hooks` object into a file it made, so one stays.
    static func removing(from document: [String: Any], bundle: String) -> [String: Any] {
        var document = ClaudeHookInstaller.removing(from: document, bundle: bundle)
        if document["hooks"] == nil, document["version"] != nil { document["hooks"] = [String: Any]() }
        return document
    }

    /// Installed when every event holds the current hook; outdated when some
    /// other hook of the island's is there.
    static func state(_ provider: ClaudeSessionProvider, _ document: [String: Any], socket: String,
                      bundle: String) -> AgentHookInstaller.State {
        let hooks = document["hooks"] as? [String: Any] ?? [:]
        let current = events(provider).allSatisfy { event in
            (hooks[event] as? [[String: Any]] ?? []).contains { group in
                (group["hooks"] as? [[String: Any]] ?? []).contains {
                    NSDictionary(dictionary: $0).isEqual(to: entry(provider, event: event, socket: socket, bundle: bundle))
                }
            }
        }
        if current { return .installed }
        return ClaudeHookInstaller.hasAny(in: document, bundle: bundle) ? .outdated : .missing
    }

    // MARK: TRAE CLI's trust

    /// TRAE CLI's timeout as it hashes it: `Interrupt` held to 3 seconds (1
    /// when unset), every other event 600 when unset. Unlike Codex it doesn't
    /// hold `SessionEnd`.
    static func trustTimeout(_ event: String, _ value: Int?) -> Int {
        if event == "Interrupt" { return min(max(value ?? 1, 1), 3) }
        return max(value ?? 600, 1)
    }

    /// The hash TRAE CLI trusts one command hook by: Codex's, over the
    /// timeout as TRAE CLI holds it.
    static func trustHash(event: String, matcher: String?, command: String, timeout: Int?, async: Bool = false) -> String {
        let json = CodexHookTrust.json
        let handler = "{\"async\":\(async),\"command\":\(json(command)),\"timeout\":\(trustTimeout(event, timeout)),\"type\":\"command\"}"
        var text = "{\"event_name\":\(json(CodexHookTrust.snake(event))),\"hooks\":[\(handler)]"
        if let matcher { text += ",\"matcher\":\(json(matcher))" }
        text += "}"
        return "sha256:" + SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The island's hooks in a TRAE CLI `hooks.json`, by TRAE CLI's key for
    /// each (`<file>:<event>:<group>:<handler>`, the file as its path names
    /// it), with the hash each must be trusted by.
    static func expectedTrust(_ hooksFile: URL, settings: [String: Any], marker: String) -> [String: String] {
        var expected: [String: String] = [:]
        let hooks = settings["hooks"] as? [String: Any] ?? [:]
        for (event, value) in hooks {
            for (groupIndex, group) in (value as? [[String: Any]] ?? []).enumerated() {
                for (handlerIndex, handler) in (group["hooks"] as? [[String: Any]] ?? []).enumerated() {
                    guard let command = handler["command"] as? String, command.contains(marker) else { continue }
                    let timeout = (handler["timeout"] as? NSNumber)?.intValue
                    let key = "\(CodexHookTrust.snake(event)):\(groupIndex):\(handlerIndex)"
                    expected[key] = trustHash(event: event, matcher: group["matcher"] as? String, command: command,
                                              timeout: timeout, async: handler["async"] as? Bool ?? false)
                }
            }
        }
        return expected
    }

    /// Whether TRAE CLI trusts every hook of the island's in the folder; nil
    /// when it holds none or can't be read. Its key names the file by the
    /// path TRAE CLI was given, links unresolved, or resolved: either counts.
    static func trusted(folder: URL, bundle: String) -> Bool? {
        let file = folder.appending(path: "hooks.json")
        guard let settings = try? ClaudeHookInstaller.read(file) else { return nil }
        let expected = expectedTrust(file, settings: settings, marker: ClaudeHookInstaller.marker(bundle: bundle))
        guard !expected.isEmpty else { return nil }
        let config = (try? String(contentsOf: cliConfig(folder: folder), encoding: .utf8)) ?? ""
        let state = CodexHookTrust.trustedHashes(config)
        let paths = Set([file.path, CodexHookTrust.realPath(file)])
        return expected.allSatisfy { key, hash in paths.contains { state["\($0):\(key)"] == hash } }
    }

    // MARK: Answers

    /// What TRAE CLI's permission hook prints: allow or deny. It takes no
    /// rule from a hook, so Always stays in its own dialog.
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

    /// How long the island holds a request before it lets TRAE CLI ask in
    /// its own dialog: a little before the hook's own timeout.
    static let holdLimit = TimeInterval(ClaudeHookInstaller.permissionTimeout - 15)

    /// A TRAE CLI question or plan, shown from its tool's input and answered
    /// in its terminal: no hook can answer either.
    static func dialog(_ tool: String, input: [String: Any], call: String?, cwd: String?, at now: Date) -> ClaudePermission? {
        let id = call ?? UUID().uuidString
        let questions = tool == questionTool ? ClaudeQuestion.questions(in: input) ?? [] : []
        guard tool == planTool || !questions.isEmpty else { return nil }
        let full = ClaudeToolSummary.permissionDetail(name: tool, input: input)
        let content = PermissionContent(full: full, complete: true, originalLength: full.unicodeScalars.count)
        var permission = ClaudePermission(
            requestID: id, tool: tool,
            summary: questions.first.map { ClaudeToolSummary.clip($0.question) } ?? ClaudeToolSummary.summary(name: tool, input: input),
            detail: content.preview, content: content, offersAlways: false, since: now,
            inputKey: ClaudeToolSummary.inputKey(name: tool, input: input), questions: questions,
            diffs: tool == planTool ? ClaudeFileDiffs.diffs(tool: tool, input: input, cwd: cwd) : [])
        permission.inAgentDialog = true
        return permission
    }
}
