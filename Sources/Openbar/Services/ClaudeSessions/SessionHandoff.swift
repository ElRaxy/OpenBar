// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// What one turn left behind (#404): the files it changed, the checks its
/// shell commands ran and what is still open. Built on the Mac from tool
/// names, paths, commands and exit codes; no AI service is asked anything.
/// Paths, labels, open items' words and diffs appear only with previews on.
struct SessionHandoff: Equatable {
    /// What kind of check a shell command ran.
    enum CheckKind: String, Equatable, CaseIterable {
        case test, build, lint, typecheck, format
    }

    enum Outcome: String, Equatable {
        case passed, failed, unknown, running
    }

    struct File: Equatable {
        /// Relative to the session's folder; only with previews on.
        var path: String?
        var added = 0
        var removed = 0
    }

    struct Check: Equatable {
        var kind: CheckKind
        /// The command's first line; only with previews on.
        var label: String?
        var outcome: Outcome
        var exitCode: Int?
    }

    struct Open: Equatable {
        enum Source: String, Equatable { case task, check, reply }
        var source: Source
        /// What is open, in the agent's words; only with previews on.
        var text: String?
    }

    var changed: [File] = []
    /// Distinct files edited, previews on or off.
    var changedCount = 0
    var added = 0
    var removed = 0
    var checks: [Check] = []
    var open: [Open] = []
    var openCount: Int { open.count }
    /// False with previews off: the last reply was not read for open items.
    var replyRead = false
    /// The turn's changes as diffs, with previews on.
    var diffs: [ClaudeFileDiff] = []

    var failedChecks: Int { checks.filter { $0.outcome == .failed }.count }
}

/// What a tool call adds to its turn's handoff, read from its input as it
/// starts: the check a shell command runs, or the file an edit writes. The
/// command itself is never kept.
struct SessionHandoffMark: Equatable {
    var check: SessionHandoff.CheckKind?
    /// Tells runs of the same command apart without keeping it.
    var key: UInt64 = 0
    /// The command's first line, only with previews on.
    var label: String?
    /// A file the tool writes, for agents that tell no lines: its key, and
    /// its path only with previews on.
    var file: UInt64?
    var path: String?
    /// The lines that edit adds and takes out, read from its input alone.
    var added = 0
    var removed = 0
    /// The agent never tells how the command went: a command sent to the
    /// background, or an agent like Aider that reports no failure.
    var unknownOutcome = false

    static let shells: Set<String> = ["Bash", "PowerShell"]
    static let editors: Set<String> = ["Edit", "Write", "MultiEdit", "NotebookEdit"]

    /// The mark for a tool by the name Claude Code gives it. `files` marks
    /// the files edits write, for agents whose own facts don't count them.
    static func of(tool name: String, input: [String: Any], previews: Bool, files: Bool = true) -> SessionHandoffMark? {
        if shells.contains(name), let command = input["command"] as? String {
            var mark = check(command, previews: previews)
            if input["run_in_background"] as? Bool == true { mark?.unknownOutcome = true }
            return mark
        }
        guard files, editors.contains(name) else { return nil }
        for key in ["file_path", "notebook_path", "filePath", "absolute_path", "path"] {
            guard let path = input[key] as? String, !path.isEmpty else { continue }
            let lines = lines(name, input: input, path: path)
            return SessionHandoffMark(file: SessionHandoffLedger.key(path), path: previews ? path : nil,
                                      added: lines.added, removed: lines.removed)
        }
        return nil
    }

    /// The lines an edit's own input changes, matched line by line; no file
    /// is read. A whole file written counts every line it holds.
    static func lines(_ name: String, input: [String: Any], path: String) -> (added: Int, removed: Int) {
        var edits: [(old: String, new: String, all: Bool)] = []
        if let old = input["old_string"] as? String, let new = input["new_string"] as? String { edits.append((old, new, false)) }
        for case let edit as [String: Any] in input["edits"] as? [Any] ?? [] {
            if let old = edit["old_string"] as? String, let new = edit["new_string"] as? String { edits.append((old, new, false)) }
        }
        if !edits.isEmpty {
            let diff = ClaudeFileDiffs.edits(path: path, edits, file: nil)
            return (diff.added, diff.removed)
        }
        if let content = input["content"] as? String, !content.isEmpty {
            return (content.split(separator: "\n", omittingEmptySubsequences: false).count - (content.hasSuffix("\n") ? 1 : 0), 0)
        }
        return (0, 0)
    }

    /// The mark for a shell command, or nil when it runs no check.
    static func check(_ command: String, previews: Bool) -> SessionHandoffMark? {
        guard let kind = SessionHandoffCommands.classify(command) else { return nil }
        return SessionHandoffMark(check: kind, key: SessionHandoffCommands.key(command),
                                  label: previews ? SessionHandoffCommands.label(command) : nil)
    }

    /// Without previews only the kind and the keys stay.
    func stripped() -> SessionHandoffMark {
        var mark = self
        mark.label = nil
        mark.path = nil
        return mark
    }
}

// MARK: Ledger

/// One turn's, or one session's, edits and checks as they happen. A turn's
/// ledger begins anew with each turn; a session's keeps every file and the
/// latest run of each check. Facts read again, as when previews are turned
/// on and transcripts are read from the start, count once.
struct SessionHandoffLedger: Equatable {
    struct FileEntry: Equatable {
        var key: UInt64
        var path: String?
        var added = 0
        var removed = 0
    }

    struct CheckEntry: Equatable {
        var tool: String
        var key: UInt64
        var kind: SessionHandoff.CheckKind
        var label: String?
        var outcome: SessionHandoff.Outcome = .running
        var exitCode: Int?
        var unknownOutcome = false
    }

    static let diffLimit = 30
    static let checkLimit = 40
    static let fileLimit = 400
    /// Clocks of hooks and transcripts differ a little.
    static let slack: TimeInterval = 5

    /// When the turn began; facts dated before it belong to the turns before.
    var since: Date?
    private(set) var files: [FileEntry] = []
    private(set) var checks: [CheckEntry] = []
    private(set) var diffs: [ClaudeFileDiff] = []
    /// Files of tools still running, written once they succeed.
    private var pendingFiles: [String: (key: UInt64, path: String?, added: Int, removed: Int)] = [:]
    private var tools: Set<String> = []
    private var edits: Set<Int> = []

    init(since: Date? = nil) { self.since = since }

    static func == (a: SessionHandoffLedger, b: SessionHandoffLedger) -> Bool {
        a.since == b.since && a.files == b.files && a.checks == b.checks && a.diffs == b.diffs
            && a.pendingFiles.mapValues(\.key) == b.pendingFiles.mapValues(\.key)
    }

    var isEmpty: Bool { files.isEmpty && checks.isEmpty }

    private func belongs(_ date: Date?) -> Bool {
        guard let since, let date else { return true }
        return date >= since.addingTimeInterval(-Self.slack)
    }

    /// A file written, with the lines it added and took out.
    mutating func edited(path: String, added: Int, removed: Int, at date: Date? = nil, previews: Bool) {
        guard belongs(date) else { return }
        var hasher = Hasher()
        hasher.combine(path)
        hasher.combine(added)
        hasher.combine(removed)
        hasher.combine(date)
        // The same line read twice is one edit.
        if date != nil, !edits.insert(hasher.finalize()).inserted { return }
        edited(key: Self.key(path), path: previews ? path : nil, added: added, removed: removed)
    }

    mutating func edited(key: UInt64, path: String?, added: Int, removed: Int) {
        if let index = files.firstIndex(where: { $0.key == key }) {
            files[index].added += max(0, added)
            files[index].removed += max(0, removed)
            if let path { files[index].path = path }
        } else if files.count < Self.fileLimit {
            files.append(FileEntry(key: key, path: path, added: max(0, added), removed: max(0, removed)))
        }
    }

    /// Diffs of the turn's changes, with previews on; the latest ones stay.
    mutating func add(diffs new: [ClaudeFileDiff], at date: Date? = nil) {
        guard belongs(date), !new.isEmpty else { return }
        diffs += new
        if diffs.count > Self.diffLimit { diffs.removeFirst(diffs.count - Self.diffLimit) }
    }

    /// A tool began: a check runs, or a file is about to be written.
    mutating func started(tool id: String, _ mark: SessionHandoffMark?, at date: Date? = nil) {
        guard let mark, belongs(date), tools.insert(id).inserted else { return }
        if let file = mark.file { pendingFiles[id] = (file, mark.path, mark.added, mark.removed) }
        guard let kind = mark.check else { return }
        // The latest run of a command stands, in its own place.
        checks.removeAll { $0.key == mark.key }
        checks.append(CheckEntry(tool: id, key: mark.key, kind: kind, label: mark.label,
                                 unknownOutcome: mark.unknownOutcome))
        if checks.count > Self.checkLimit { checks.removeFirst(checks.count - Self.checkLimit) }
    }

    /// A tool ended, failed or not; a Codex command tells its exit code.
    /// `unknown`: it ended without saying how, as a command declined.
    mutating func finished(tool id: String, failed: Bool, exitCode: Int? = nil, unknown: Bool = false) {
        if let file = pendingFiles.removeValue(forKey: id), !failed, !unknown {
            edited(key: file.key, path: file.path, added: file.added, removed: file.removed)
        }
        guard let index = checks.firstIndex(where: { $0.tool == id }) else { return }
        checks[index].exitCode = exitCode ?? checks[index].exitCode
        checks[index].outcome = failed ? .failed : unknown || checks[index].unknownOutcome ? .unknown : .passed
    }

    /// Previews went off: paths, labels and diffs go.
    mutating func purge() {
        for index in files.indices { files[index].path = nil }
        for index in checks.indices { checks[index].label = nil }
        pendingFiles = pendingFiles.mapValues { ($0.key, nil, $0.added, $0.removed) }
        diffs = []
    }

    /// FNV-1a, 64 bits, of the text with its runs of whitespace made one
    /// space: the same on every system Openbar runs on.
    static func key(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }
}

extension SessionHandoff {
    /// The handoff of a turn that ended, and of the whole session, or nil
    /// for each where nothing was changed, checked or left open. `tasks` and
    /// `lastText` come as the session shows them: without previews, counts
    /// only and no reply.
    static func build(turn: SessionHandoffLedger, session: SessionHandoffLedger?, tasks: ClaudeTaskProgress?,
                      lastText: String?, previews: Bool, cwd: String) -> (turn: SessionHandoff?, session: SessionHandoff?) {
        let open = openItems(tasks: tasks, checks: turn.checks, lastText: lastText, previews: previews)
        return (handoff(turn, open: open, previews: previews, cwd: cwd),
                session.flatMap { handoff($0, open: open, previews: previews, cwd: cwd) })
    }

    private static func handoff(_ ledger: SessionHandoffLedger, open: [Open], previews: Bool, cwd: String) -> SessionHandoff? {
        guard !ledger.isEmpty || !open.isEmpty else { return nil }
        var handoff = SessionHandoff()
        handoff.changed = ledger.files.map { File(path: previews ? $0.path.map { relative($0, to: cwd) } : nil,
                                                  added: $0.added, removed: $0.removed) }
        handoff.changedCount = ledger.files.count
        handoff.added = ledger.files.reduce(0) { $0 + $1.added }
        handoff.removed = ledger.files.reduce(0) { $0 + $1.removed }
        // The turn ended: a check nobody told the end of went unknown.
        handoff.checks = ledger.checks.map {
            Check(kind: $0.kind, label: previews ? $0.label : nil, outcome: $0.outcome == .running ? .unknown : $0.outcome,
                  exitCode: $0.exitCode)
        }
        handoff.open = open
        handoff.replyRead = previews
        if previews {
            handoff.diffs = ledger.diffs.map { diff in
                var diff = diff
                diff.path = relative(diff.path, to: cwd)
                return diff
            }
        }
        return handoff
    }

    /// Unfinished tasks, then failed checks, then what the reply says is
    /// left, without the tasks it names again.
    static func openItems(tasks: ClaudeTaskProgress?, checks: [SessionHandoffLedger.CheckEntry], lastText: String?,
                          previews: Bool) -> [Open] {
        var open: [Open] = []
        var titles: Set<String> = []
        if let tasks, tasks.total > 0 {
            if previews, !tasks.items.isEmpty {
                for item in tasks.items where item.state != .done {
                    open.append(Open(source: .task, text: item.title))
                    titles.insert(item.title.lowercased())
                }
                for item in tasks.items { titles.insert(item.title.lowercased()) }
            } else {
                open += Array(repeating: Open(source: .task), count: max(0, tasks.total - tasks.done))
            }
        }
        for check in checks where check.outcome == .failed {
            open.append(Open(source: .check, text: previews ? check.label : nil))
        }
        if previews, let lastText {
            for item in SessionHandoffReplies.openItems(lastText) where !titles.contains(item.lowercased()) {
                open.append(Open(source: .reply, text: item))
            }
        }
        return open
    }

    /// A path inside the session's folder, from that folder.
    static func relative(_ path: String, to cwd: String) -> String {
        guard !cwd.isEmpty else { return path }
        let folder = cwd.hasSuffix("/") ? cwd : cwd + "/"
        return path.hasPrefix(folder) ? String(path.dropFirst(folder.count)) : path
    }

    /// Claude Code's structured patch for one file, as a diff to show.
    static func claudeDiff(_ outcome: [String: Any]) -> [ClaudeFileDiff] {
        guard let path = outcome["filePath"] as? String, !path.isEmpty else { return [] }
        if let hunks = outcome["structuredPatch"] as? [[String: Any]], !hunks.isEmpty {
            var text = ""
            for hunk in hunks {
                func number(_ key: String) -> Int { (hunk[key] as? NSNumber)?.intValue ?? 0 }
                text += "@@ -\(number("oldStart")),\(number("oldLines")) +\(number("newStart")),\(number("newLines")) @@\n"
                for line in hunk["lines"] as? [String] ?? [] { text += line + "\n" }
            }
            return ClaudeFileDiffs.limited(ClaudeFileDiffs.patch(path: path, text))
        }
        if outcome["type"] as? String == "create", let content = outcome["content"] as? String {
            return ClaudeFileDiffs.limited([ClaudeFileDiffs.write(path: path, content: content, exists: false, file: nil)])
        }
        return []
    }
}

// MARK: Commands

/// Which check a shell command runs, from its words alone: test, build,
/// lint, typecheck or format, or none. Shared with Windows and Linux
/// through Tests/Fixtures/handoff-commands.json.
enum SessionHandoffCommands {
    static let labelLimit = 80

    /// What tells runs of one command apart: its words, spaced alike.
    static func key(_ command: String) -> UInt64 {
        SessionHandoffLedger.key(command.split(whereSeparator: \.isWhitespace).joined(separator: " "))
    }

    /// The command's first line, clipped.
    static func label(_ command: String) -> String? {
        let line = command.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard !line.isEmpty else { return nil }
        return line.count > labelLimit ? String(line.prefix(labelLimit - 1)) + "…" : line
    }

    static func classify(_ command: String) -> SessionHandoff.CheckKind? {
        var text = command.replacingOccurrences(of: "&&", with: "\n").replacingOccurrences(of: "||", with: "\n")
        text = text.replacingOccurrences(of: ";", with: "\n").replacingOccurrences(of: "|", with: "\n")
        for segment in text.split(whereSeparator: \.isNewline) {
            if let kind = kind(of: String(segment)) { return kind }
        }
        return nil
    }

    private static let redirections: Set<String> = [">", ">>", "<", "<<", "2>", "2>>", "&>", "1>", "&>>"]
    private static let wrappers: Set<String> = ["sudo", "time", "nice", "env", "timeout", "npx", "bunx", "pnpx", "xvfb-run"]
    /// Two words that only run the next: `bundle exec`, `uv run`.
    private static let pairs: [String: Set<String>] = [
        "bundle": ["exec"], "pnpm": ["exec"], "yarn": ["exec"], "bun": ["x"],
        "uv": ["run"], "poetry": ["run"], "pipenv": ["run"], "pdm": ["run"],
    ]

    static func words(_ segment: String) -> [String] {
        var words: [String] = []
        var skipNext = false
        for word in segment.split(whereSeparator: \.isWhitespace).map(String.init) {
            if skipNext { skipNext = false; continue }
            if redirections.contains(word) { skipNext = true; continue }
            if word.hasPrefix(">") || word.hasPrefix("<") || word.hasPrefix("&>") { continue }
            if let first = word.first, first.isNumber, word.dropFirst().hasPrefix(">") { continue }
            words.append(word)
        }
        return words
    }

    private static func isAssignment(_ word: String) -> Bool {
        guard let equals = word.firstIndex(of: "="), equals != word.startIndex else { return false }
        let name = word[..<equals]
        return name.allSatisfy { $0 == "_" || $0.isLetter || $0.isNumber } && !(name.first?.isNumber ?? true)
    }

    static func kind(of segment: String) -> SessionHandoff.CheckKind? {
        var words = words(segment)
        while let first = words.first, isAssignment(first) { words.removeFirst() }
        // Wrappers that only run the command after them.
        var unwrapped = true
        while unwrapped, let first = words.first {
            unwrapped = false
            let tool = base(first)
            if wrappers.contains(tool) {
                words.removeFirst()
                switch tool {
                case "env":
                    while let next = words.first, isAssignment(next) || next.hasPrefix("-") { words.removeFirst() }
                case "timeout":
                    while let next = words.first, next.hasPrefix("-") { words.removeFirst() }
                    if let next = words.first, next.first?.isNumber == true { words.removeFirst() }
                case "nice":
                    if words.first == "-n" { words.removeFirst(min(2, words.count)) }
                    while let next = words.first, next.hasPrefix("-") { words.removeFirst() }
                default:
                    while let next = words.first, next.hasPrefix("-") { words.removeFirst() }
                }
                while let next = words.first, isAssignment(next) { words.removeFirst() }
                unwrapped = true
            } else if let seconds = pairs[tool], words.count > 1, seconds.contains(words[1]) {
                words.removeFirst(2)
                unwrapped = true
            } else if ["python", "python3", "py"].contains(tool) || tool.hasPrefix("python3."),
                      let flag = words.firstIndex(of: "-m"), flag + 1 < words.count {
                words = Array(words[(flag + 1)...])
                unwrapped = true
            }
        }
        guard let first = words.first else { return nil }
        let tool = base(first)
        let args = Array(words.dropFirst())
        let plain = args.filter { !$0.hasPrefix("-") && !$0.hasPrefix("+") }
        let sub = plain.first
        switch tool {
        case "npm", "yarn", "pnpm", "bun":
            var rest = plain
            let runs = rest.first == "run" || rest.first == "run-script"
            if runs { rest.removeFirst() }
            guard var script = rest.first else { return nil }
            if tool == "npm", script == "t" || script == "tst" { script = "test" }
            // `npm ci` installs; `yarn ci` and `npm run ci` run a script.
            if script == "ci", !runs, tool != "yarn" { return nil }
            return scriptKind(script)
        case "tsc", "vue-tsc", "mypy", "pyright": return .typecheck
        case "vitest", "jest", "mocha", "ava", "karma", "pytest", "py.test", "tox", "nox", "unittest",
             "rspec", "phpunit", "pest", "ctest", "test.sh":
            return .test
        case "playwright": return args.contains("test") ? .test : nil
        case "cypress": return args.contains("run") ? .test : nil
        case "eslint", "oxlint", "stylelint", "swiftlint", "flake8", "pylint", "rubocop", "golangci-lint": return .lint
        case "ruff":
            if sub == "format" { return args.contains("--check") ? .format : nil }
            return sub == nil || sub == "check" ? .lint : nil
        case "biome": return sub == "lint" || sub == "check" ? .lint : nil
        case "prettier": return args.contains("--check") || args.contains("-c") ? .format : nil
        case "black": return args.contains("--check") ? .format : nil
        case "gofmt": return args.contains("-l") ? .format : nil
        case "swift":
            return sub == "test" ? .test : sub == "build" ? .build : nil
        case "xcodebuild":
            return args.contains("test") || args.contains("test-without-building") ? .test : .build
        case "cargo":
            switch sub {
            case "test", "nextest": return .test
            case "build": return .build
            case "check": return .typecheck
            case "clippy": return .lint
            case "fmt": return args.contains("--check") ? .format : nil
            default: return nil
            }
        case "go":
            return sub == "test" ? .test : sub == "build" ? .build : sub == "vet" ? .lint : nil
        case "make", "just", "task":
            var target: String?
            var index = 0
            while index < args.count {
                let word = args[index]
                if ["-C", "-f", "--directory", "--file", "--justfile", "--working-directory"].contains(word) {
                    index += 2
                    continue
                }
                if !word.hasPrefix("-"), !isAssignment(word) { target = word; break }
                index += 1
            }
            switch target {
            case nil, "build", "all": return .build
            case "test", "tests", "check": return .test
            case "lint": return .lint
            case "typecheck": return .typecheck
            default: return nil
            }
        case "gradle", "gradlew", "gradlew.bat":
            // The first task that runs a check decides: `clean build` builds.
            return plain.lazy.compactMap { word -> SessionHandoff.CheckKind? in
                let task = String(word.split(separator: ":").last ?? "")
                if task == "test" || task == "check" { return .test }
                if task == "build" || task.hasPrefix("assemble") { return .build }
                return task == "lint" ? .lint : nil
            }.first
        case "mvn", "mvnw", "mvnw.cmd":
            return plain.lazy.compactMap { goal -> SessionHandoff.CheckKind? in
                switch goal {
                case "test", "verify": return .test
                case "package", "compile", "install": return .build
                default: return nil
                }
            }.first
        case "dotnet":
            return sub == "test" ? .test : sub == "build" ? .build : nil
        case "rake", "rails", "mix":
            return sub == "test" ? .test : nil
        case "deno":
            return sub == "test" ? .test : sub == "lint" ? .lint : sub == "check" ? .typecheck : nil
        case "cmake": return args.contains("--build") ? .build : nil
        case "bazel", "bazelisk":
            return sub == "test" ? .test : sub == "build" ? .build : nil
        case "build.sh", "build.ps1", "build":
            return args.contains { $0.lowercased().contains("test") } ? .test : .build
        default: return nil
        }
    }

    /// An npm script by its name, the part before its first colon deciding.
    static func scriptKind(_ script: String) -> SessionHandoff.CheckKind? {
        let name = script.lowercased()
        let head = name.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? name
        switch head {
        case "test", "tests", "e2e", "spec", "check", "verify", "ci": return .test
        case "typecheck", "type-check", "types", "check-types", "tsc": return .typecheck
        case "lint", "eslint": return .lint
        case "build", "compile": return .build
        case "format", "fmt", "prettier": return name.contains("check") ? .format : nil
        default: return nil
        }
    }

    /// The program's own name, without its folder.
    static func base(_ word: String) -> String {
        let trimmed = word.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        let name = trimmed.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? trimmed
        return name.lowercased()
    }
}

// MARK: Replies

/// What a reply says is still to do: the items under a heading like "Next
/// steps", unchecked task items anywhere, and sentences that say something
/// still needs doing. In fifteen languages; shared with Windows and Linux
/// through Tests/Fixtures/handoff-replies.json.
enum SessionHandoffReplies {
    static let itemLimit = 20
    static let sentenceLimit = 200
    static let headingLimit = 60

    static let phrases: [String] = [
        // en
        "next steps", "next step", "still to do", "to do", "todo", "remaining", "remaining work", "remaining tasks",
        "follow-ups", "follow ups", "follow-up", "followups", "what's left", "what is left", "open items", "outstanding",
        "left to do", "not done yet", "pending",
        // pt-BR
        "próximos passos", "ainda falta", "pendências", "pendente", "a fazer", "o que falta", "tarefas restantes",
        // es
        "próximos pasos", "siguientes pasos", "pendiente", "pendientes", "por hacer", "queda por hacer", "lo que falta",
        "tareas pendientes",
        // fr
        "prochaines étapes", "étapes suivantes", "reste à faire", "à faire", "ce qui reste", "points restants", "en attente",
        // de
        "nächste schritte", "noch zu tun", "offen", "offene punkte", "ausstehend", "was noch fehlt", "verbleibend",
        // it
        "prossimi passi", "passi successivi", "da fare", "ancora da fare", "cosa manca", "in sospeso",
        // ru
        "следующие шаги", "дальнейшие шаги", "осталось сделать", "что осталось", "нужно сделать",
        // uk
        "наступні кроки", "подальші кроки", "залишилось зробити", "що залишилось", "потрібно зробити",
        // sk
        "ďalšie kroky", "zostáva urobiť", "čo zostáva", "treba urobiť",
        // tr
        "sonraki adımlar", "yapılacaklar", "kalan işler", "eksikler",
        // pl
        "następne kroki", "kolejne kroki", "do zrobienia", "zostało do zrobienia", "pozostało", "co zostało",
    ]

    /// Phrases matched without a word's end after them.
    static let cjkPhrases: [String] = [
        "次のステップ", "次の手順", "残タスク", "残作業", "未対応", "今後の作業", "やること",
        "다음 단계", "남은 작업", "할 일", "후속 작업",
        "下一步", "后续步骤", "待办", "待办事项", "剩余工作", "未完成",
        "後續步驟", "待辦", "待辦事項", "剩餘工作",
    ]

    static let cues: [NSRegularExpression] = [
        #"still needs? to"#, #"still ha(ve|s) to"#, #"not yet (deployed|tested|verified|run|pushed|merged|released|checked)"#,
        #"remains? to be (done|deployed|tested)"#, #"(is|are) still (pending|missing|required|open)"#,
        #"muss noch"#, #"müssen noch"#, #"noch nicht (deployt|getestet|geprüft|veröffentlicht)"#,
        #"il reste à"#, #"il faut encore"#, #"pas encore (déployé|testé|vérifié)"#,
        #"todavía hay que"#, #"aún falta"#, #"falta (desplegar|probar)"#,
        #"ainda falta"#, #"ainda precisa"#,
        #"bisogna ancora"#, #"resta da"#, #"non ancora (testato|distribuito|verificato)"#,
        #"ещё нужно"#, #"еще нужно"#, #"ещё не"#, #"еще не"#, #"ще потрібно"#, #"ще не"#,
        #"ešte treba"#, #"ešte nie je"#, #"hâlâ gerek"#, #"henüz (test|dağıtıl)"#,
        #"まだ.*必要"#, #"未(テスト|デプロイ)"#, #"아직.*필요"#, #"还需要"#, #"還需要"#, #"尚未"#,
        #"trzeba jeszcze"#, #"jeszcze nie (wdrożon|przetestowan|sprawdzon)"#,
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    private static let listItem = try! NSRegularExpression(pattern: #"^([ \t]*)(?:[-*+•]|\d+[.)])[ \t]+(.*)$"#)
    private static let checkbox = try! NSRegularExpression(pattern: #"^\[([ xX])\][ \t]+(.*)$"#)
    private static let hashHeading = try! NSRegularExpression(pattern: #"^[ \t]{0,3}#{1,6}[ \t]+(.+?)[ \t#]*$"#)
    private static let boldHeading = try! NSRegularExpression(pattern: #"^[ \t]*(\*\*|__)(.+?)\1[ \t]*:?[ \t]*$"#)

    private static func groups(_ regex: NSRegularExpression, _ text: String) -> [String]? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        return (1..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    /// The heading a line is, normalized, or nil.
    static func heading(_ line: String) -> String? {
        if let found = groups(hashHeading, line) { return normalized(found[0]) }
        if let found = groups(boldHeading, line) { return normalized(found[1]) }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix(":"), trimmed.count <= headingLimit, groups(listItem, line) == nil, !trimmed.isEmpty {
            return normalized(trimmed)
        }
        return nil
    }

    static func normalized(_ text: String) -> String {
        var words = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
        words = words.trimmingCharacters(in: CharacterSet(charactersIn: "*_` \t"))
        while let last = words.unicodeScalars.last,
              CharacterSet.punctuationCharacters.union(.whitespaces).union(CharacterSet(charactersIn: "*_")).contains(last),
              !"'’)".unicodeScalars.contains(last) {
            words.unicodeScalars.removeLast()
        }
        return words.lowercased()
    }

    static func opensTodo(_ heading: String) -> Bool {
        if cjkPhrases.contains(where: { heading.hasPrefix($0) }) { return true }
        return phrases.contains { phrase in
            guard heading.hasPrefix(phrase) else { return false }
            guard let next = heading.dropFirst(phrase.count).unicodeScalars.first else { return true }
            return CharacterSet.whitespaces.union(.punctuationCharacters).contains(next)
        }
    }

    /// The last replies read, since every snapshot asks again.
    private static let cache: NSCache<NSString, NSArray> = {
        let cache = NSCache<NSString, NSArray>()
        cache.countLimit = 64
        return cache
    }()

    static func openItems(_ reply: String) -> [String] {
        if let known = cache.object(forKey: reply as NSString) as? [String] { return known }
        let items = read(reply)
        cache.setObject(items as NSArray, forKey: reply as NSString)
        return items
    }

    private static func read(_ reply: String) -> [String] {
        var items: [String] = []
        var seen: Set<String> = []
        func add(_ raw: String) {
            let text = raw.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
                .trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, items.count < itemLimit, seen.insert(text.lowercased()).inserted else { return }
            items.append(text)
        }
        // Code shows what to type, never what is left.
        var lines: [String] = []
        var fence: String?
        for line in reply.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix(3))
                continue
            }
            lines.append(line)
        }
        var inTodo = false
        var itemIndent: Int?
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            let item = groups(listItem, line)
            if item == nil, let heading = heading(line) {
                inTodo = opensTodo(heading)
                itemIndent = nil
                continue
            }
            if let item {
                let indent = item[0].replacingOccurrences(of: "\t", with: "    ").count
                var body = item[1]
                var checked: Bool?
                if let box = groups(checkbox, body) {
                    checked = box[0] != " "
                    body = box[1]
                }
                if inTodo {
                    if itemIndent == nil { itemIndent = indent }
                    if indent <= itemIndent!, checked != true { add(body) }
                } else if checked == false {
                    add(body)
                }
                continue
            }
            // Words carried on under an item stay with it.
            if inTodo, line.first == " " || line.first == "\t" { continue }
            inTodo = false
            itemIndent = nil
            for sentence in sentences(trimmed) where cues.contains(where: { regex in
                regex.firstMatch(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)) != nil
            }) {
                add(sentence.count > sentenceLimit ? String(sentence.prefix(sentenceLimit - 1)) + "…" : sentence)
            }
        }
        return items
    }

    /// A line's sentences, each with its stop.
    static func sentences(_ line: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        let characters = Array(line)
        for (index, character) in characters.enumerated() {
            current.append(character)
            let ends = ".!?".contains(character) ? index + 1 == characters.count || characters[index + 1].isWhitespace
                : "。！？".contains(character)
            if ends {
                let sentence = current.trimmingCharacters(in: .whitespaces)
                if !sentence.isEmpty { sentences.append(sentence) }
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { sentences.append(rest) }
        return sentences
    }
}
