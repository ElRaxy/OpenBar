// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Gemini CLI's and Copilot CLI's permission dialogs, answered from the
/// island (#417).
///
/// Gemini CLI runs `BeforeTool` before its policy check, and an `allow`
/// there only lets the call go on to the check, which still asks (checked in
/// 0.72.1's scheduler: only `deny` and `ask` change anything). Copilot CLI's
/// `preToolUse` and `permissionRequest` can allow, but run before its own
/// rules, its approvals for a folder and its read-only commands, so a hook
/// held there would ask for calls Copilot allows by itself, and its own
/// dialog would not show until the island let go. So the island waits for the dialog itself: Gemini's
/// `Notification` (`ToolPermission`) and Copilot's `notification`
/// (`permission_prompt`) come as it opens, and the island answers it the way
/// the person would, with the dialog's keys in the session's terminal, while
/// the dialog stays usable there. Whichever answers first wins: the call
/// running (`AfterTool`, `postToolUse`) or the session's log saying the
/// dialog was turned down closes the island's card.
///
/// Both dialogs pick a choice by its number at once and turn the call down
/// with Escape: 1 allows once, 2 allows the same again (Gemini: for the
/// session; Copilot: the command in this folder, kept in its
/// permissions-config.json), Escape says no and ends the turn. The second
/// choice isn't always there, so Always is offered only where it is.
enum AgentTerminalApprovals {
    /// The oldest releases whose dialog was checked to take these keys and
    /// whose hooks tell of it; an older one, or one whose version isn't
    /// known, keeps its prompts in its terminal, as before.
    static let geminiMinimum = "0.66.0"
    static let copilotMinimum = "1.0.105"

    static func minimum(_ provider: ClaudeSessionProvider) -> String? {
        switch provider {
        case .gemini: return geminiMinimum
        case .copilot: return copilotMinimum
        default: return nil
        }
    }

    /// Whether the island answers this release's dialog.
    static func supports(_ provider: ClaudeSessionProvider, version: String?) -> Bool {
        guard let minimum = minimum(provider), let version else { return false }
        return atLeast(version, minimum)
    }

    /// Compares the dotted numbers a version starts with: `1.0.122-3` reads
    /// as 1.0.122. A version with no number at its start is never enough.
    static func atLeast(_ version: String, _ minimum: String) -> Bool {
        guard let have = numbers(version), let need = numbers(minimum) else { return false }
        for index in 0..<max(have.count, need.count) {
            let a = index < have.count ? have[index] : 0, b = index < need.count ? need[index] : 0
            if a != b { return a > b }
        }
        return true
    }

    static func numbers(_ version: String) -> [Int]? {
        var trimmed = Substring(version.trimmingCharacters(in: .whitespacesAndNewlines))
        if trimmed.hasPrefix("v") { trimmed = trimmed.dropFirst() }
        let core = trimmed.prefix { $0.isNumber || $0 == "." }
        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 4 else { return nil }
        var values: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 9, let value = Int(part) else { return nil }
            values.append(value)
        }
        return values
    }

    /// The keys that answer the dialog: its first choice, its second where
    /// it offers one that allows again, or Escape.
    static func keys(_ decision: ClaudeHookMessage.Decision, _ asked: ClaudePermission) -> [ClaudeTypingStep]? {
        guard !asked.asksQuestions else { return nil }
        switch decision {
        case .allow: return [.keys([.digit(1)])]
        case .allowAlways where asked.offersAlways: return [.keys([.digit(2)])]
        case .deny: return [.keys([.escape])]
        default: return nil
        }
    }

    /// Whether the dialog the keys answer is on the terminal's screen, read
    /// just before they are pressed, and for Always whether its second
    /// choice allows again: a dialog answered meanwhile, in the terminal,
    /// never gets keys meant for it (Escape would cancel Gemini's running
    /// turn, a digit would land in its prompt).
    /// Nil when the text read shows nothing of the agent at all, as a
    /// console's main buffer while a full-screen program draws on another
    /// (Copilot CLI on Windows): then the session's log is the check.
    /// `subject` is what the card asks about: the dialog must name it too,
    /// so a card never answers another call's dialog that opened meanwhile.
    static func dialogShows(_ provider: ClaudeSessionProvider, always: Bool, lines: [String], subject: String = "") -> Bool? {
        let bottom = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.suffix(30)
        func has(_ choice: String) -> Bool { bottom.contains { $0.contains(choice) } }
        let needle = screenNeedle(subject)
        let named = needle.isEmpty || has(needle)
        switch provider {
        case .gemini:
            let shown = named && has("1. Allow once") && (!always || has("2. Allow"))
            return shown || ["1. Allow once", "Type your message", "workspace (/directory)", "? for shortcuts", "esc to cancel"].contains(where: has)
                ? shown : nil
        case .copilot:
            let shown = named && has("1. Yes") && (!always || has("2. Yes, and"))
            return shown || ["1. Yes", "Do you want", "esc to cancel", "/ commands", "ctrl+e", "Copilot"].contains(where: has) ? shown : nil
        default: return false
        }
    }

    /// The part of a card's subject a dialog shows whole on one line, however
    /// narrow the terminal: a file's name, or a command's first 20 characters.
    static func screenNeedle(_ subject: String) -> String {
        let line = subject.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        let name = !line.contains(" ") && (line.contains("/") || line.contains("\\"))
            ? String(line.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last ?? Substring(line)) : line
        return String(name.prefix(20))
    }

    // MARK: Gemini CLI

    /// Whether Gemini's dialog for these details has "Allow for this
    /// session" second (its ToolConfirmationMessage): a shell command, a
    /// file edit or a fetch, but not an edit of a build file, which Gemini
    /// won't let be allowed for good. Its hooks don't say which commands
    /// carry flags Gemini doesn't trust: where the terminal's screen can be
    /// read, the island checks the second choice before pressing it
    /// (`dialogShows`); elsewhere "2" there answers no, which runs nothing.
    static func geminiOffersAlways(_ details: [String: Any]) -> Bool {
        let type = details["type"] as? String
        guard type == "exec" || type == "edit" || type == "info" else { return false }
        if details["isModifying"] as? Bool == true || details["isBuildFile"] as? Bool == true { return false }
        for flag in ["untrustedFlags", "modifiedBuildFiles"] {
            if let list = details[flag] as? [Any], !list.isEmpty { return false }
        }
        if type == "edit", let path = (details["filePath"] as? String) ?? (details["fileName"] as? String),
           isGeminiBuildFile(path) { return false }
        return true
    }

    /// Gemini's build files (`isBuildFile` in its core): an edit of one
    /// is never allowed for the session.
    static let geminiBuildFiles: Set<String> = [
        "BUILD", "BUILD.bazel", "WORKSPACE", "WORKSPACE.bazel", "MODULE.bazel", ".bazelrc", ".blazerc",
        "Makefile", "makefile", "GNUmakefile", "CMakeLists.txt", "package.json", "package-lock.json",
        "pnpm-lock.yaml", "yarn.lock", "bun.lockb", "setup.py", "setup.cfg", "pyproject.toml", "go.mod", "go.sum",
        "Cargo.toml", "Cargo.lock", "pom.xml", "build.gradle", "build.gradle.kts", "settings.gradle",
        "settings.gradle.kts", "Dockerfile", "Containerfile",
    ]

    static func isGeminiBuildFile(_ path: String) -> Bool {
        let name = String(path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last ?? Substring(path))
        if geminiBuildFiles.contains(name) || name.hasPrefix("Dockerfile.") || name.hasPrefix("Containerfile.") { return true }
        let ext = (name as NSString).pathExtension.lowercased()
        return ["bzl", "bazel", "bzlmod", "mk", "cmake"].contains(ext)
    }

    /// Gemini's settings.json for a session, from its transcript path
    /// (`<home>/.gemini/tmp/<project>/chats/session-….jsonl`).
    static func geminiSettings(transcript: String) -> URL? {
        let url = URL(fileURLWithPath: transcript)
        let chats = url.deletingLastPathComponent()
        guard chats.lastPathComponent == "chats" else { return nil }
        let tmp = chats.deletingLastPathComponent().deletingLastPathComponent()
        guard tmp.lastPathComponent == "tmp" else { return nil }
        return tmp.deletingLastPathComponent().appending(path: "settings.json")
    }

    /// Whether Gemini offers "Allow for this session" in `folder` at all:
    /// not with `security.disableAlwaysAllow` or `admin.secureModeEnabled`
    /// on, and with folder trust on (Gemini's default) only in a folder its
    /// `trustedFolders.json` trusts. Settings it can't read offer nothing.
    static func geminiAllowsAlways(settings: URL, folder: String) -> Bool {
        var json: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: settings.path) {
            guard let data = try? Data(contentsOf: settings),
                  let read = (try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed])) as? [String: Any]
            else { return false }
            json = read
        }
        let security = json["security"] as? [String: Any]
        if security?["disableAlwaysAllow"] as? Bool == true { return false }
        if (json["admin"] as? [String: Any])?["secureModeEnabled"] as? Bool == true { return false }
        let trust = (security?["folderTrust"] as? [String: Any])?["enabled"] as? Bool ?? true
        guard trust else { return true }
        let file = settings.deletingLastPathComponent().appending(path: "trustedFolders.json")
        guard let data = try? Data(contentsOf: file),
              let rules = (try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed])) as? [String: String]
        else { return false }
        return geminiTrusts(rules, folder: folder)
    }

    /// Gemini's `isPathTrusted`: the longest rule whose folder holds this
    /// one decides; `TRUST_PARENT` trusts the folder above its path.
    static func geminiTrusts(_ rules: [String: String], folder: String) -> Bool {
        func clean(_ path: String) -> String {
            let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            return real.count > 1 && real.hasSuffix("/") ? String(real.dropLast()) : real
        }
        let target = clean(folder)
        var best: (length: Int, level: String)?
        for (path, level) in rules {
            let effective = clean(level == "TRUST_PARENT" ? (path as NSString).deletingLastPathComponent : path)
            guard target == effective || target.hasPrefix(effective == "/" ? "/" : effective + "/") else { continue }
            if best.map({ path.count > $0.length }) ?? true { best = (path.count, level) }
        }
        return best?.level == "TRUST_FOLDER" || best?.level == "TRUST_PARENT"
    }

    /// The version of the Gemini CLI a process runs, read from the
    /// package.json above its script (`node …/@google/gemini-cli/…`).
    static func geminiVersion(arguments: [String]) -> String? {
        for argument in arguments.dropFirst() where argument.hasPrefix("/") && argument.contains("gemini") {
            if let version = packageVersion(above: argument, name: geminiPackage) { return version }
        }
        return nil
    }

    static let geminiPackage = "@google/gemini-cli"

    /// The version in the nearest package.json named `name` above `path`,
    /// links followed: npm's and Homebrew's `gemini` are links into it.
    static func packageVersion(above path: String, name: String) -> String? {
        var url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        for _ in 0..<8 {
            url = url.deletingLastPathComponent()
            guard url.path != "/" else { return nil }
            let manifest = url.appending(path: "package.json")
            guard let data = try? Data(contentsOf: manifest),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            if json["name"] as? String == name { return json["version"] as? String }
        }
        return nil
    }

    // MARK: Copilot CLI

    /// The session's log, which tells of its permission prompts.
    static func copilotEvents(folder: URL, session: String) -> URL? {
        guard !session.isEmpty, !session.contains("/"), !session.contains(".."), session.count <= 128 else { return nil }
        return folder.appending(path: "session-state/\(session)/events.jsonl")
    }

    /// What Copilot's last `permission.requested` says of the dialog it
    /// opens: its id and whether its second choice approves the command for
    /// this folder (a shell command's prompt that can offer it).
    struct CopilotAsk: Equatable {
        let request: String
        let offersAlways: Bool
    }

    /// Copilot may write the line a moment after its notification ran, so
    /// one from before the card (`since`) is another prompt's.
    static func copilotAsk(lines: [Substring], since: Date? = nil) -> CopilotAsk? {
        for line in lines.reversed() where line.contains("\"permission.requested\"") {
            guard let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  json["type"] as? String == "permission.requested", let data = json["data"] as? [String: Any],
                  let request = data["requestId"] as? String else { continue }
            if let since {
                guard let stamp = (json["timestamp"] as? String).flatMap(date), stamp >= since.addingTimeInterval(-1) else { return nil }
            }
            let prompt = data["promptRequest"] as? [String: Any]
            let always = prompt?["kind"] as? String == "commands" && prompt?["canOfferSessionApproval"] as? Bool == true
            return CopilotAsk(request: request, offersAlways: always)
        }
        return nil
    }

    // MARK: Answered in the agent

    /// How the agent's own dialog was answered, as its log tells.
    enum Settled: Equatable {
        case allowed
        case denied
    }

    /// Whether the session's log says the dialog shown since `since` was
    /// answered there: Gemini writes "Request cancelled." when it's turned
    /// down (no hook runs then); Copilot writes `permission.completed`.
    static func settled(_ provider: ClaudeSessionProvider, lines: [Substring], since: Date, request: String? = nil) -> Settled? {
        let earliest = since.addingTimeInterval(-1)
        for line in lines.reversed() {
            switch provider {
            case .gemini:
                guard line.contains("Request cancelled.") || line.contains("\"cancelled\""),
                      let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                      let stamp = (json["timestamp"] as? String).flatMap(date), stamp >= earliest else { continue }
                if json["type"] as? String == "info", json["content"] as? String == "Request cancelled." { return .denied }
            case .copilot:
                guard line.contains("\"permission.completed\""),
                      let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                      json["type"] as? String == "permission.completed",
                      let stamp = (json["timestamp"] as? String).flatMap(date), stamp >= earliest,
                      let data = json["data"] as? [String: Any] else { continue }
                if let request, let id = data["requestId"] as? String, id != request { continue }
                let kind = (data["result"] as? [String: Any])?["kind"] as? String ?? ""
                return kind.hasPrefix("denied") || kind == "cancelled" || kind == "reject" ? .denied : .allowed
            default: return nil
            }
        }
        return nil
    }

    /// The last lines of a log, at most `limit` bytes of it.
    static func tail(_ url: URL, limit: Int = 256 * 1024) -> [Substring] {
        // The path comes from a hook: only a plain file is read, and only its end.
        guard let kind = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType,
              kind == .typeRegular, let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return [] }
        let start = size > UInt64(limit) ? size - UInt64(limit) : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.read(upToCount: limit), let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1) else { return [] }
        var lines = text.split(separator: "\n")
        // A cut first line is no whole record.
        if start > 0, !lines.isEmpty { lines.removeFirst() }
        return lines
    }

    private static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}

extension ClaudePermission {
    /// This request with the marks another one carries: its call, input
    /// and diffs (Copilot's PowerShell, read as Bash).
    func renewing(from other: ClaudePermission) -> ClaudePermission {
        var copy = self
        copy.toolID = other.toolID
        copy.inputKey = other.inputKey
        copy.diffs = other.diffs
        return copy
    }

    /// The same request, offering Always or not.
    func offering(always: Bool) -> ClaudePermission {
        var copy = ClaudePermission(requestID: requestID, tool: tool, summary: summary, detail: detail, content: content,
                                    offersAlways: always, since: since)
        copy.toolID = toolID
        copy.inputKey = inputKey
        copy.questions = questions
        copy.diffs = diffs
        copy.planModes = planModes
        copy.inAgentDialog = inAgentDialog
        copy.risk = risk
        return copy
    }
}
