// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Darwin
import Foundation

/// Aider (#314), the pair programmer in the terminal (`aider`). It has no
/// hooks and no plugins: its one outside command, `--notifications-command`,
/// runs only before the first input after the model answered and says
/// nothing of what Aider asks. So the island adds nothing to Aider and reads
/// what Aider shows anyway:
///
/// - the process, found by its command line (`aider`, the Python running
///   uv's or pipx's `aider` script, or `python -m aider`), and its folder;
/// - its terminal's mode: Aider reads input in raw mode (prompt_toolkit),
///   at its prompt and at every yes/no question, and leaves the terminal in
///   line mode while the model answers. A command Aider runs (`pexpect`)
///   puts the terminal in raw mode too, but runs as Aider's child;
/// - its chat history, `.aider.chat.history.md` at the repository's root,
///   which Aider writes as it goes: the person's messages (`#### `), the
///   model's replies, and Aider's own notes (`> `), the model and the tokens
///   among them;
/// - where it can, the terminal's screen, whose last line names the question
///   Aider asks and its choices, "Run shell command? (Y)es/(N)o/(D)on't ask
///   again [Yes]:". Aider writes a question to its history only once it is
///   answered, so the screen is the one place that tells which it asks now.
///
/// A question is answered by its letter and Return, typed into the terminal
/// once the screen was read again and still shows it.
enum AgentAider {
    /// Where its questions are answered: on the island, when the terminal's
    /// screen can be read and takes keys; in Aider otherwise.
    static let screenClient = "screen"
    static let terminalClient = "terminal"

    static let historyName = ".aider.chat.history.md"
    static let configName = ".aider.conf.yml"

    // MARK: Finding it

    /// Whether a command line runs Aider: `aider` itself, the Python that
    /// runs its script (uv's and pipx's installs, Homebrew's), or
    /// `python -m aider`.
    static func isAider(_ arguments: [String]) -> Bool {
        guard let first = arguments.first else { return false }
        func base(_ text: String) -> String {
            let name = text.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? text
            return name.lowercased()
        }
        let program = base(first)
        if program == "aider" || program == "aider.exe" { return true }
        guard program.hasPrefix("python") else { return false }
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "-m" {
                return index + 1 < arguments.count && ["aider", "aider.main", "aider.__main__"].contains(arguments[index + 1])
            }
            if argument == "-c" { return false }
            // Python's options that take a value.
            if argument == "-X" || argument == "-W" || argument == "-Q" { index += 2; continue }
            if argument.hasPrefix("-") { index += 1; continue }
            return base(argument) == "aider" || base(argument) == "aider-script.py"
        }
        return false
    }

    /// The value of a long option, given as `--name value` or `--name=value`.
    static func option(_ name: String, in arguments: [String]) -> String? {
        var found: String?
        for (index, argument) in arguments.enumerated() {
            if argument == name, index + 1 < arguments.count { found = arguments[index + 1] }
            if argument.hasPrefix(name + "=") { found = String(argument.dropFirst(name.count + 1)) }
        }
        return found
    }

    /// The repository a folder is in: the first folder up from it with `.git`.
    static func gitRoot(_ cwd: String, exists: (String) -> Bool = FileManager.default.fileExists(atPath:)) -> String? {
        var url = URL(fileURLWithPath: cwd).standardizedFileURL
        for _ in 0..<64 {
            if exists(url.appending(path: ".git").path) { return url.path }
            let parent = url.deletingLastPathComponent()
            if parent.path == url.path { break }
            url = parent
        }
        return nil
    }

    /// The chat history a session writes: the one its command line, its
    /// environment or a config file names, else `.aider.chat.history.md` at
    /// the repository's root (or in its folder, outside one). Config files
    /// are read as Aider reads them, the folder's first, then the
    /// repository's, then the home folder's.
    static func historyFile(arguments: [String], cwd: String, environment: [String: String], home: URL,
                            read: (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) },
                            exists: (String) -> Bool = FileManager.default.fileExists(atPath:)) -> String {
        let root = arguments.contains("--no-git") ? nil : gitRoot(cwd, exists: exists)
        func resolve(_ path: String, against base: String) -> String {
            let expanded = path.hasPrefix("~/") ? home.appending(path: String(path.dropFirst(2))).path : path
            return expanded.hasPrefix("/") ? expanded : URL(fileURLWithPath: base).appending(path: expanded).standardizedFileURL.path
        }
        if let named = option("--chat-history-file", in: arguments), !named.isEmpty { return resolve(named, against: cwd) }
        if let named = environment["AIDER_CHAT_HISTORY_FILE"], !named.isEmpty { return resolve(named, against: cwd) }
        var configs: [String] = []
        if let config = option("--config", in: arguments) ?? option("-c", in: arguments) { configs.append(resolve(config, against: cwd)) }
        configs.append(URL(fileURLWithPath: cwd).appending(path: configName).path)
        if let root { configs.append(URL(fileURLWithPath: root).appending(path: configName).path) }
        configs.append(home.appending(path: configName).path)
        for config in configs {
            guard let text = read(config), let named = yamlValue("chat-history-file", in: text), !named.isEmpty else { continue }
            return resolve(named, against: cwd)
        }
        return URL(fileURLWithPath: root ?? cwd).appending(path: historyName).path
    }

    /// A top-level `key: value` of a YAML file, quotes and comments taken off.
    static func yamlValue(_ key: String, in text: String) -> String? {
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            guard line.hasPrefix(key + ":") else { continue }
            var value = line.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
            if let first = value.first, first == "\"" || first == "'", let end = value.dropFirst().firstIndex(of: first) {
                value = String(value[value.index(after: value.startIndex)..<end])
            } else if let hash = value.range(of: " #") {
                value = String(value[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            return value
        }
        return nil
    }

    /// A running Aider: its process, folder and command line.
    struct Running: Equatable {
        let pid: Int32
        let cwd: String
        let arguments: [String]
        let started: Date?
        let tty: String?

        /// One id per process, kept apart from a later process given the same number.
        var id: String { "aider-\(pid)-\(Int((started ?? .distantPast).timeIntervalSince1970))" }
    }

    /// The Aiders running on this Mac with a terminal of their own: the
    /// first of a chain only, when one Aider started another.
    static func running() -> [Running] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard filled > 0 else { return [] }
        var found: [Running] = []
        for pid in pids.prefix(Int(filled)) where pid > 1 {
            var name = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
            guard proc_name(pid, &name, UInt32(name.count)) > 0 else { continue }
            let short = String(cString: name).lowercased()
            guard short.hasPrefix("python") || short == "aider" else { continue }
            let arguments = self.arguments(of: pid)
            guard isAider(arguments), let tty = ClaudeSessionHosts.tty(of: pid), let cwd = ClaudeSessionHosts.cwd(of: pid) else { continue }
            found.append(Running(pid: pid, cwd: cwd, arguments: arguments, started: ClaudeSessionRegistryReader.processStart(pid), tty: tty))
        }
        let chained = AgentOpenClaw.firstOfChains(found.map(\.pid), parent: AgentHookProcess.parent(of:))
        return found.filter { chained.contains($0.pid) }
    }

    /// A process's arguments, from `KERN_PROCARGS2`.
    static func arguments(of pid: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [] }
        return arguments(Array(buffer.prefix(size)))
    }

    /// The arguments in `KERN_PROCARGS2`'s layout: the argument count, the
    /// executable's path and its padding, then the arguments.
    static func arguments(_ bytes: [UInt8]) -> [String] {
        let countSize = MemoryLayout<Int32>.size
        guard bytes.count > countSize else { return [] }
        let argc = bytes.prefix(countSize).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var index = countSize
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        while index < bytes.count, bytes[index] == 0 { index += 1 }
        var out: [String] = []
        for _ in 0..<max(0, min(Int(argc), 4096)) {
            let start = index
            while index < bytes.count, bytes[index] != 0 { index += 1 }
            guard index <= bytes.count, start < bytes.count else { break }
            out.append(String(decoding: bytes[start..<index], as: UTF8.self))
            index += 1
        }
        return out
    }

    // MARK: Its terminal

    /// What the terminal's mode says Aider does.
    enum Input: Equatable {
        /// Raw mode: Aider (or a command it runs) reads keys.
        case reading
        /// Line mode: Aider works, the model answers.
        case working
        /// The terminal can't be read.
        case unknown
    }

    /// The mode of a terminal device, read without taking it over.
    static func input(tty: String?) -> Input {
        guard let tty else { return .unknown }
        let fd = open(tty, O_RDONLY | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { return .unknown }
        defer { close(fd) }
        var attributes = termios()
        guard tcgetattr(fd, &attributes) == 0 else { return .unknown }
        return attributes.c_lflag & tcflag_t(ICANON) == 0 ? .reading : .working
    }

    /// Whether Aider runs a command now (a shell command it was allowed, a
    /// linter, a test): the command reads the terminal itself.
    static func runsCommand(_ pid: Int32) -> Bool {
        var children = [Int32](repeating: 0, count: 64)
        let filled = proc_listchildpids(pid, &children, Int32(children.count * MemoryLayout<Int32>.size))
        return filled > 0 && children.prefix(Int(filled)).contains { $0 > 0 && AgentHookSessions.isAlive($0) }
    }

    /// Terminals whose screen the island reads: the ones it also types into.
    static func readsScreen(_ host: ClaudeSessionHost) -> Bool {
        switch host {
        case .terminal, .iterm, .tmux, .wezterm: return true
        case .kitty(_, let socket): return socket != nil
        default: return false
        }
    }

    /// The text on the terminal's screen, nil where it can't be read. `ask`
    /// lets Terminal and iTerm2 ask the person for Automation consent; a
    /// reading in the background never does.
    static func screen(_ host: ClaudeSessionHost, pid: Int32, ask: Bool = false) -> [String]? {
        let text: String?
        switch host {
        case .terminal(let tty):
            guard AppleScriptRunner.consentToAutomate(bundleID: ClaudeSessionHosts.terminal, ask: ask) else { return nil }
            let result = AppleScriptRunner.run(terminalScreenScript(tty: tty))
            text = result.ok && result.output != "missing" ? result.output : nil
        case .iterm(let tty):
            guard AppleScriptRunner.consentToAutomate(bundleID: ClaudeTerminalApps.iterm, ask: ask) else { return nil }
            let result = AppleScriptRunner.run(itermScreenScript(tty: tty))
            text = result.ok && result.output != "missing" ? result.output : nil
        case .tmux(let target):
            guard ClaudeTmux.holds(target, tty: ClaudeSessionHosts.tty(of: pid)) else { return nil }
            text = ClaudeTmux.run(target, ["capture-pane", "-p", "-J", "-t", target.pane])
        case .wezterm(let pane, let socket):
            guard ClaudeWezTerm.pane(pane, socket: socket, tty: ClaudeSessionHosts.tty(of: pid)) != nil else { return nil }
            text = ClaudeWezTerm.run(["get-text", "--pane-id", String(pane)], socket: socket)
        case .kitty(let window, let socket?):
            guard ClaudeKitty.holds(window: window, pid: pid, socket: socket) else { return nil }
            text = ClaudeKitty.run(["get-text", "--match", "id:\(window)"], socket: socket)
        default:
            text = nil
        }
        return text.map { $0.components(separatedBy: .newlines) }
    }

    /// Terminal's tab by its device. The tab is named by its indexes: of a
    /// loop variable, `contents` would only be the tab itself.
    static func terminalScreenScript(tty: String) -> String {
        """
        tell application "Terminal"
            repeat with w from 1 to count windows
                repeat with t from 1 to count tabs of window w
                    if tty of tab t of window w is \(AppleScriptRunner.literal(tty)) then return contents of tab t of window w
                end repeat
            end repeat
        end tell
        return "missing"
        """
    }

    /// iTerm2's session by its device, its visible text.
    static func itermScreenScript(tty: String) -> String {
        let short = tty.hasPrefix("/dev/") ? String(tty.dropFirst(5)) : tty
        return """
        set wanted to {\(AppleScriptRunner.literal("/dev/" + short)), \(AppleScriptRunner.literal(short))}
        tell application id "\(ClaudeTerminalApps.iterm)"
            repeat with w from 1 to count windows
                repeat with t from 1 to count tabs of window w
                    repeat with s from 1 to count sessions of tab t of window w
                        if wanted contains (tty of session s of tab t of window w) then return text of session s of tab t of window w
                    end repeat
                end repeat
            end repeat
        end tell
        return "missing"
        """
    }

    // MARK: Its questions

    /// A question Aider asks, as its terminal shows it.
    struct Question: Equatable {
        struct Choice: Equatable {
            let label: String
            let key: Character
        }

        let question: String
        let choices: [Choice]
        /// What the question is about: the command, file or address Aider
        /// prints over it, when it prints one.
        let subject: [String]

        var isShellCommand: Bool { question == "Run shell command?" || question == "Run shell commands?" }
    }

    /// The questions Aider prints a subject over, after an empty line.
    static let questionsWithSubject: Set<String> = [
        "Run shell command?", "Run shell commands?", "Create new file?",
        "Allow edits to file that has not been added to the chat?", "Add file to the chat?", "Add URL to the chat?",
        "Open documentation url for more info?", "Open URL for more info?", "Run pip install?",
    ]

    /// The question on the screen's last line, nil when its last line is
    /// none (Aider's prompt, a command's output). A long question may wrap
    /// over a few lines.
    static func question(onScreen screen: [String]) -> Question? {
        var lines = screen.map { $0.replacingOccurrences(of: "\u{00A0}", with: " ") }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        guard !lines.isEmpty else { return nil }
        for span in 1...min(3, lines.count) {
            let joined = lines.suffix(span).joined()
            guard let parsed = parse(joined) else { continue }
            let above = Array(lines.dropLast(span))
            var subject: [String] = []
            if questionsWithSubject.contains(parsed.question) {
                for line in above.reversed() {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty { break }
                    subject.insert(trimmed, at: 0)
                    if subject.count >= 12 { break }
                }
            }
            return Question(question: parsed.question, choices: parsed.choices, subject: subject)
        }
        return nil
    }

    /// A question line: "Run shell command? (Y)es/(N)o/(D)on't ask again
    /// [Yes]: " and whatever the person started typing after it.
    static func parse(_ line: String) -> (question: String, choices: [Question.Choice])? {
        guard let options = line.range(of: " (Y)es/(N)o"), let open = line.range(of: " [", range: options.upperBound..<line.endIndex),
              let close = line.range(of: "]:", range: open.upperBound..<line.endIndex) else { return nil }
        let question = line[..<options.lowerBound].trimmingCharacters(in: .whitespaces)
        guard !question.isEmpty else { return nil }
        let list = line[line.index(after: options.lowerBound)..<open.lowerBound].trimmingCharacters(in: .whitespaces)
        var choices: [Question.Choice] = []
        for part in list.split(separator: "/") {
            guard part.first == "(", let shut = part.firstIndex(of: ")"),
                  let key = part.dropFirst().first, part.index(after: part.startIndex) < shut else { return nil }
            let label = String(key) + part[part.index(after: shut)...]
            choices.append(Question.Choice(label: label, key: Character(key.lowercased())))
        }
        // After the colon only what the person started typing: an answer, never
        // what Aider drew next (its prompt, a rule) once the question went.
        let typed = line[close.upperBound...].trimmingCharacters(in: .whitespaces)
        guard typed.count <= 16, typed.allSatisfy({ $0.isLetter || $0 == "'" || $0 == " " }) else { return nil }
        guard choices.count >= 2 else { return nil }
        return (question, choices)
    }

    /// Whether the screen's last line is Aider's own prompt ("> ", "diff> ",
    /// "architect multi> "), with whatever the person started typing.
    static func atPrompt(_ screen: [String]) -> Bool {
        guard let last = screen.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return false }
        guard let mark = last.range(of: "> ") ?? (last.hasSuffix(">") ? last.range(of: ">", options: .backwards) : nil) else { return false }
        let head = last[..<mark.lowerBound]
        return head.allSatisfy { $0.isLetter || $0 == "-" || $0 == " " } && head.count <= 24
    }

    /// The card for a question: a shell command is a permission, with the
    /// command; any other question offers its own choices.
    static func ask(_ asked: Question, id: String, cwd: String?, at date: Date) -> ClaudePermission {
        if asked.isShellCommand, !asked.subject.isEmpty {
            let permission = AgentHookMessage.grokAsk("Bash", input: ["command": asked.subject.joined(separator: "\n")], cwd: cwd, at: date)
            return permission.renewed(requestID: id, since: date)
        }
        let text = ([asked.question] + asked.subject).joined(separator: "\n")
        let question = ClaudeQuestion(question: text, options: asked.choices.map { ClaudeQuestion.Option(label: $0.label) })
        var permission = ClaudePermission(requestID: id, tool: ClaudeQuestion.tool,
                                          summary: ClaudeToolSummary.clip(([asked.question] + asked.subject.prefix(1)).joined(separator: " ")),
                                          offersAlways: false, since: date)
        permission.questions = [question]
        return permission
    }

    /// Whether the question on the screen is the one a card was made from:
    /// the same question, when the card names it, about the same thing,
    /// whatever the terminal's wrapping.
    static func same(_ screen: Question, _ card: Question) -> Bool {
        func flat(_ lines: [String]) -> String { lines.joined().filter { !$0.isWhitespace } }
        if !card.question.isEmpty, screen.question != card.question { return false }
        return card.subject.isEmpty || flat(screen.subject) == flat(card.subject)
    }

    /// The keys that answer a question: its choice's letter, then Return.
    /// Allow is Yes, Deny is No; a typed answer counts when Aider takes it.
    static func keys(_ decision: ClaudeHookMessage.Decision, _ asked: ClaudePermission) -> [ClaudeTypingStep]? {
        let letter: Character
        switch decision {
        case .allow: letter = "y"
        case .deny: letter = "n"
        case .answer(let answers):
            guard let question = asked.questions.first else { return nil }
            let given = (answers[question.question] ?? (answers.count == 1 ? answers.values.first : nil))?
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } ?? []
            guard given.count == 1, let answer = given.first?.lowercased() else { return nil }
            if let option = question.options.first(where: { $0.label.lowercased() == answer }), let first = option.label.lowercased().first {
                letter = first
            } else if let first = answer.first, question.options.contains(where: { $0.label.lowercased().hasPrefix(answer) }) {
                letter = first
            } else {
                return nil
            }
        default: return nil
        }
        return [.keys([.letter(letter)]), .enter]
    }

    // MARK: Its history

    /// What a session's part of the chat history says.
    struct History: Equatable {
        /// The messages the person sent, its commands among them.
        var prompts = 0
        var lastPrompt: String?
        /// The model's last reply.
        var lastReply: String?
        var model: String?
        var tokens = AgentTokens()
        /// The session's cost so far, as Aider sums it up.
        var cost: Double?
        /// Aider's notes since the person last wrote, without their `> `.
        var notes: [String] = []
        /// Commands and edits since the session started, in order.
        var tools: [Tool] = []
        /// Commands from the shell blocks of the last reply.
        var replyCommands: [String] = []

        struct Tool: Equatable {
            let name: String
            let input: String
        }
    }

    /// The history's part a session wrote: from the header of the chat Aider
    /// started when the process did ("# aider chat started at …"), or the
    /// last one when none is close.
    static func history(_ text: String, started: Date?) -> History {
        let lines = text.components(separatedBy: "\n")
        var headers: [(index: Int, date: Date?)] = []
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        for (index, line) in lines.enumerated() where line.hasPrefix("# aider chat started at ") {
            headers.append((index, format.date(from: String(line.dropFirst("# aider chat started at ".count)).trimmingCharacters(in: .whitespaces))))
        }
        var start = headers.last?.index ?? 0
        if let started, let close = headers.min(by: { abs(($0.date ?? .distantPast).timeIntervalSince(started)) < abs(($1.date ?? .distantPast).timeIntervalSince(started)) }),
           let date = close.date, abs(date.timeIntervalSince(started)) < 30 {
            start = close.index
        }
        // A chat another Aider started later in the same repository writes
        // after its own header: what comes after it is that one's.
        let end = headers.first { $0.index > start }?.index ?? lines.count
        return parse(Array(lines[start..<end]))
    }

    static func parse(_ lines: [String]) -> History {
        var out = History()
        var reply: [String] = []
        var prompt: [String] = []
        var inPrompt = false
        var fence: String?
        var block: [String] = []
        var blocks: [String] = []
        func endPrompt() {
            guard inPrompt else { return }
            inPrompt = false
            out.prompts += 1
            out.lastPrompt = prompt.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            prompt = []
            reply = []
            blocks = []
            out.notes = []
        }
        for raw in lines {
            let line = raw.hasSuffix("  ") ? String(raw.dropLast(2)) : raw
            if line.hasPrefix("####") {
                if !inPrompt { inPrompt = true; prompt = [] }
                let text = line.dropFirst(4)
                prompt.append(String(text.hasPrefix(" ") ? text.dropFirst() : text))
                continue
            }
            endPrompt()
            if fence != nil {
                if line.trimmingCharacters(in: .whitespaces) == "```" {
                    if fence == "sh" { blocks.append(contentsOf: block) }
                    fence = nil
                    block = []
                } else {
                    block.append(line)
                }
                reply.append(line)
                out.lastReply = reply.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                continue
            }
            if line.hasPrefix("> ") || line == ">" {
                let text = String(line.dropFirst(line == ">" ? 1 : 2))
                out.notes.append(text)
                note(text, into: &out)
                continue
            }
            if line.hasPrefix("# aider chat started at ") { continue }
            if line.hasPrefix("```") {
                let language = line.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
                fence = ["bash", "sh", "shell", "zsh", "console", "cmd", "powershell", "ps1"].contains(language) ? "sh" : "other"
                block = []
            }
            reply.append(line)
            // Empty lines come between notes too: only words make a reply.
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            out.lastReply = reply.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            out.notes = []
        }
        endPrompt()
        out.replyCommands = blocks.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        return out
    }

    /// What one of Aider's notes tells: the model, the tokens, a command run or an edit.
    private static func note(_ note: String, into out: inout History) {
        if note.hasPrefix("Model: ") || note.hasPrefix("Main model: ") {
            let rest = note.drop { $0 != ":" }.dropFirst().trimmingCharacters(in: .whitespaces)
            let model = rest.range(of: " with ").map { String(rest[..<$0.lowerBound]) } ?? rest
            if !model.isEmpty { out.model = model }
        } else if note.hasPrefix("Tokens: ") || note.hasPrefix("Cost: ") {
            add(tokens: note, into: &out)
        } else if note.hasPrefix("Running ") {
            out.tools.append(History.Tool(name: "Bash", input: String(note.dropFirst("Running ".count))))
        } else if note.hasPrefix("Applied edit to ") {
            out.tools.append(History.Tool(name: "Edit", input: String(note.dropFirst("Applied edit to ".count))))
        }
    }

    /// "Tokens: 4.9k sent, 1.2k cache write, 3.4k cache hit, 120 received.
    /// Cost: $0.01 message, $0.04 session." The cost may come on a line of
    /// its own. What was sent counts the cache already, as Aider sums it up.
    static func add(tokens note: String, into out: inout History) {
        var cost: Substring?
        if note.hasPrefix("Tokens: ") {
            let sentences = note.dropFirst("Tokens: ".count).components(separatedBy: ". ")
            for part in sentences.first?.components(separatedBy: ", ") ?? [] {
                let words = part.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).split(separator: " ", maxSplits: 1)
                guard words.count == 2, let count = amount(String(words[0])) else { continue }
                switch words[1] {
                case "sent": out.tokens.input += count
                case "received": out.tokens.output += count
                default: break
                }
            }
            cost = sentences.dropFirst().first(where: { $0.hasPrefix("Cost: ") }).map { Substring($0) }
        } else {
            cost = Substring(note)
        }
        guard let cost else { return }
        for part in cost.dropFirst("Cost: ".count).components(separatedBy: ", ") where part.contains("session") {
            let figure = part.replacingOccurrences(of: "$", with: "").split(separator: " ").first.map(String.init) ?? ""
            if let value = Double(figure) { out.cost = value }
        }
    }

    /// "2.5k", "1.2M", "120".
    static func amount(_ text: String) -> Int? {
        let lower = text.lowercased()
        let scale: Double = lower.hasSuffix("k") ? 1_000 : lower.hasSuffix("m") ? 1_000_000 : 1
        let digits = scale == 1 ? lower : String(lower.dropLast())
        guard let value = Double(digits.replacingOccurrences(of: ",", with: "")) else { return nil }
        return Int((value * scale).rounded())
    }

    /// What the history says Aider waits on once it reads keys, where the
    /// screen can't be read: a question when its last notes are what Aider
    /// prints over one (a command or file of the last reply, "Running …"
    /// before "Add command output to the chat?"), else its prompt.
    static func waitsOn(_ history: History) -> Question? {
        guard let last = history.notes.last?.trimmingCharacters(in: .whitespaces), !last.isEmpty else { return nil }
        if last.hasPrefix("Running ") {
            return Question(question: "Add command output to the chat?", choices: yesNo, subject: [])
        }
        var subject: [String] = []
        for note in history.notes.reversed() {
            let text = note.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, history.replyCommands.contains(text) || (history.lastReply?.contains(text) == true) else { break }
            subject.insert(text, at: 0)
        }
        guard !subject.isEmpty else { return nil }
        if subject.allSatisfy({ history.replyCommands.contains($0) }) {
            return Question(question: subject.count == 1 ? "Run shell command?" : "Run shell commands?", choices: yesNo, subject: subject)
        }
        return Question(question: "", choices: yesNo, subject: subject)
    }

    static let yesNo = [Question.Choice(label: "Yes", key: "y"), Question.Choice(label: "No", key: "n")]
}

// MARK: Watching

/// Turns what Aider's processes, terminals and histories show into the
/// events hooks would have told, for the island's list of hook agents.
/// Not thread-safe: the service uses it on its queue.
final class AgentAiderWatcher {
    /// What the island sees of a session at one reading.
    struct Look {
        var input: AgentAider.Input
        var runsCommand: Bool
    }

    private struct Seen {
        var pid: Int32
        var cwd: String
        var turnOpen = false
        var prompts = 0
        var tools = 0
        var asked: (id: String, question: AgentAider.Question)?
        var asking = false
        var model: String?
        var usage: AgentTokens?
        var client: String?
        /// What the last reading of the screen was taken on.
        var screenAt: [AnyHashable] = []
        var readAt: Date = .distantPast
        var onScreen: AgentAider.Question?
        var atPrompt = false
        var serial = 0
    }

    /// How often a question on the screen is looked at again.
    static let questionReadEvery: TimeInterval = 1.5

    private var seen: [String: Seen] = [:]
    private var read: [String: (path: String, stamp: [AnyHashable], history: AgentAider.History)] = [:]

    var sessions: Set<String> { Set(seen.keys) }

    /// The question a session's card was made from, to check against the screen before answering.
    func asked(_ id: String) -> (id: String, question: AgentAider.Question)? { seen[id]?.asked }

    /// The events since the last scan. `history` gives each session's chat
    /// history file, `look` its terminal, `readable` whether its screen can
    /// be read, and `screen` the screen itself, read only when the terminal
    /// reads keys and something changed since the last reading.
    func scan(_ running: [AgentAider.Running], now: Date, policy: ClaudeContentPolicy,
              historyFile: (AgentAider.Running) -> String,
              look: (AgentAider.Running) -> Look,
              readable: (AgentAider.Running) -> Bool,
              screen: (AgentAider.Running) -> [String]?,
              text: (String) -> (stamp: [AnyHashable], text: String)? = AgentAiderWatcher.contents) -> [AgentHookEvent] {
        var events: [AgentHookEvent] = []
        var live: Set<String> = []
        for process in running {
            let id = process.id
            live.insert(id)
            let fresh = seen[id] == nil
            var state = seen[id] ?? Seen(pid: process.pid, cwd: process.cwd)
            state.pid = process.pid
            func add(_ kind: AgentHookEvent.Kind) {
                events.append(AgentHookEvent(provider: .aider, sessionID: id, pid: process.pid,
                                             cwd: process.cwd.isEmpty ? nil : process.cwd, date: now, kind: kind))
            }
            let path = historyFile(process)
            let stamp: [AnyHashable]
            let history: AgentAider.History
            if let got = text(path) {
                stamp = got.stamp
                // Each session reads its own part: two Aiders may share one history.
                if let known = read[id], known.path == path, known.stamp == got.stamp {
                    history = known.history
                } else {
                    history = AgentAider.history(got.text, started: process.started)
                    read[id] = (path, got.stamp, history)
                }
            } else {
                stamp = []
                history = AgentAider.History()
            }
            if fresh {
                add(.started)
                // What happened before the island looked isn't told again.
                state.prompts = history.prompts
                state.tools = history.tools.count
            }
            let readsScreen = readable(process)
            let place = readsScreen ? AgentAider.screenClient : AgentAider.terminalClient
            if state.client != place { state.client = place; add(.client(place)) }
            if let model = history.model, state.model != model { state.model = model; add(.model(model)) }
            if history.tokens != AgentTokens(), state.usage != history.tokens {
                state.usage = history.tokens
                add(.usage(key: "aider", tokens: history.tokens, cost: history.cost ?? 0))
            }
            // The person wrote: a turn opens.
            if history.prompts > state.prompts {
                state.prompts = history.prompts
                if !state.turnOpen {
                    state.turnOpen = true
                    add(.prompt(policy.previews ? history.lastPrompt.flatMap { AgentHookMessage.preview($0) } : nil))
                }
            }
            if history.tools.count > state.tools {
                for (offset, tool) in history.tools.enumerated().dropFirst(state.tools) {
                    let input: [String: Any] = tool.name == "Bash" ? ["command": tool.input] : ["file_path": tool.input]
                    var use = AgentHookMessage.toolUse(tool.name, input: input, at: now, policy: policy)
                    use = ClaudeToolUse(id: "\(id)-tool-\(offset)", name: use.name, summary: use.summary, started: use.started,
                                        inputKey: use.inputKey)
                    if !state.turnOpen, state.prompts > 0 { state.turnOpen = true; add(.working) }
                    add(.toolStarted(use))
                    // An edit is told once made; a command once the next thing came.
                    if tool.name == "Edit" || offset < history.tools.count - 1 {
                        add(.toolFinished(id: use.id, name: use.name, inputKey: use.inputKey, failed: false, started: now))
                    }
                }
                state.tools = history.tools.count
            }
            let seenNow = look(process)
            let reading = seenNow.input == .reading && !seenNow.runsCommand
            var waits: AgentAider.Question?
            var done = false
            switch seenNow.input {
            case .working:
                break
            case .reading where seenNow.runsCommand:
                break
            case .reading:
                if readsScreen {
                    // The screen is read again when the history or the mode changed
                    // since, and every moment while it shows a question: Aider writes
                    // an answer to its history a moment before it draws what comes next.
                    let at: [AnyHashable] = stamp + [reading]
                    if state.screenAt != at || (state.onScreen != nil && now.timeIntervalSince(state.readAt) >= Self.questionReadEvery) {
                        state.screenAt = at
                        state.readAt = now
                        if let lines = screen(process) {
                            state.onScreen = AgentAider.question(onScreen: lines)
                            state.atPrompt = state.onScreen == nil && AgentAider.atPrompt(lines)
                        } else {
                            state.onScreen = nil
                            state.atPrompt = false
                            state.screenAt = []
                        }
                    }
                }
                if let shown = state.onScreen {
                    waits = shown
                } else if readsScreen, state.atPrompt {
                    done = true
                } else if let inferred = AgentAider.waitsOn(history) {
                    waits = inferred
                } else {
                    done = true
                }
            case .unknown:
                // No terminal to read: the history alone, a turn ends with its reply.
                done = history.lastReply != nil || !history.notes.isEmpty
            }
            if seenNow.input != .reading { state.screenAt = [] }
            if let waits {
                if state.asked?.question != waits {
                    if let before = state.asked { add(.permissionSettled(before.id)) }
                    state.serial += 1
                    let request = "\(id)-ask-\(state.serial)"
                    state.asked = (request, waits)
                    if waits.question.isEmpty {
                        // A question the island can't name: answered in Aider.
                        state.asking = true
                        add(.question)
                    } else {
                        add(.permission(AgentAider.ask(waits, id: request, cwd: process.cwd, at: now)))
                    }
                }
            } else if let before = state.asked {
                state.asked = nil
                state.asking = false
                add(.permissionSettled(before.id))
            }
            if done, state.turnOpen {
                state.turnOpen = false
                add(.stopped(lastText: policy.previews ? history.lastReply.flatMap { AgentHookMessage.preview($0) } : nil, failed: false))
            } else if seenNow.input == .working, !state.turnOpen, state.prompts > 0 {
                state.turnOpen = true
                add(.working)
            }
            seen[id] = state
        }
        for (id, state) in seen where !live.contains(id) {
            events.append(AgentHookEvent(provider: .aider, sessionID: id, pid: state.pid, cwd: nil, date: now, kind: .ended))
            seen[id] = nil
        }
        read = read.filter { live.contains($0.key) }
        return events
    }

    /// Forgets the screen read for a session, so the next scan reads it again.
    func lookAgain(_ id: String) {
        seen[id]?.screenAt = []
    }

    /// The end of a history file, at most its last half megabyte, with what
    /// tells a change: its date and size.
    static func contents(_ path: String) -> (stamp: [AnyHashable], text: String)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        let stamp: [AnyHashable] = [(attributes[.modificationDate] as? Date) ?? .distantPast, size]
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let limit = 512 * 1024
        if size > limit { try? handle.seek(toOffset: UInt64(size - limit)) }
        guard let data = try? handle.readToEnd() else { return (stamp, "") }
        var text = String(decoding: data, as: UTF8.self)
        // A cut at the start begins at the next line.
        if size > limit, let newline = text.firstIndex(of: "\n") { text = String(text[text.index(after: newline)...]) }
        return (stamp, text)
    }
}
