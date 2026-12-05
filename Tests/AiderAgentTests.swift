// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Aider in the Sessions list (#314): its command lines, its chat history
/// and its questions as aider 0.86.2 writes and shows them (copied from a
/// live session), the sessions kept from them, the keys that answer it, and
/// that nothing is installed into it.
enum AiderAgentTests {
    static func run(_ suite: TestSuite) {
        suite.run("aider: finding it") { finding(suite) }
        suite.run("aider: history") { history(suite) }
        suite.run("aider: questions on screen") { screen(suite) }
        suite.run("aider: keys") { keys(suite) }
        suite.run("aider: watcher") { watcher(suite) }
        suite.run("aider: nothing installed") { installed(suite) }
    }

    typealias T = AgentHookSessionTests
    static var now: Date { T.now }

    // MARK: Fixtures

    static let header = "# aider chat started at 2026-12-02 01:30:37"
    static let started = """

        \(header)

        > Add .aider* to .gitignore (recommended)? (Y)es/(N)o [Yes]: n
        > /tmp/ob314/venv/bin/aider --edit-format diff
        > Aider v0.86.2
        > Model: openai/mock-coder with diff edit format
        > Git repo: .git with 1 files
        > Repo-map: using 1024 tokens, auto refresh

        """
    static let replied = started + """
        #### slow

        Slow answer finished.

        > Tokens: 2.5k sent, 4 received.

        """
    static let danger = replied + """
        #### danger

        I will clean up.

        ```bash
        rm -rf junk
        ```

        > Tokens: 2.5k sent, 15 received. Cost: $0.01 message, $0.03 session.
        > rm -rf junk

        """
    static let ran = danger + """
        > Run shell command? (Y)es/(N)o/(D)on't ask again [Yes]: y
        > Running rm -rf junk

        """

    static let shellScreen = [
        "diff> danger", "", "I will clean up.", "", "rm -rf junk", "", "Tokens: 2.5k sent, 15 received.", "",
        "rm -rf junk", "Run shell command? (Y)es/(N)o/(D)on't ask again [Yes]: ", "", "",
    ]
    static let outputScreen = [
        "ls -la", "Run shell command? (Y)es/(N)o/(S)kip all/(D)on't ask again [Yes]: y", "", "Running ls -la",
        "drwxr-xr-x  12 dawidbuszta  wheel   384 Dec  2 01:30 .git", "-rw-r--r--   1 dawidbuszta  wheel     3 Dec  2 01:30 a.txt",
        "Add command output to the chat? (Y)es/(N)o/(D)on't ask again [Yes]:",
    ]
    static let promptScreen = ["Tokens: 2.5k sent, 4 received.", "─────────────────────────", "diff> "]

    // MARK: Finding it

    static func finding(_ suite: TestSuite) {
        suite.expect(AgentAider.isAider(["/private/tmp/ob314/venv/bin/python", "/tmp/ob314/venv/bin/aider", "--edit-format", "diff"]),
                     "the Python running uv's or pipx's aider script")
        suite.expect(AgentAider.isAider(["aider"]) && AgentAider.isAider(["C:\\Users\\me\\.local\\bin\\aider.exe", "--model", "x"]),
                     "aider itself, or its Windows launcher")
        suite.expect(AgentAider.isAider(["python3", "-m", "aider", "--yes"]) && AgentAider.isAider(["python3.12", "-X", "utf8", "-m", "aider"]),
                     "python -m aider, Python's own options before it")
        suite.expect(!AgentAider.isAider(["python3", "-m", "http.server"]) && !AgentAider.isAider(["python3", "aider_helper.py"])
                     && !AgentAider.isAider(["python3", "-c", "import aider"]) && !AgentAider.isAider(["node", "aider"]),
                     "other Python programs aren't Aider")
        suite.expect(AgentAider.option("--chat-history-file", in: ["aider", "--chat-history-file", "h.md"]) == "h.md"
                     && AgentAider.option("--chat-history-file", in: ["aider", "--chat-history-file=x/h.md"]) == "x/h.md",
                     "an option's value in both forms")
        let home = URL(fileURLWithPath: "/Users/me")
        let repo: Set<String> = ["/work/app/.git"]
        let exists = { (path: String) in repo.contains(path) }
        let none = { (_: String) -> String? in nil }
        suite.expect(AgentAider.historyFile(arguments: ["aider"], cwd: "/work/app/src", environment: [:], home: home, read: none, exists: exists)
                     == "/work/app/.aider.chat.history.md", "at the repository's root by default")
        suite.expect(AgentAider.historyFile(arguments: ["aider", "--no-git"], cwd: "/work/app/src", environment: [:], home: home,
                                            read: none, exists: exists) == "/work/app/src/.aider.chat.history.md",
                     "in its folder outside git")
        suite.expect(AgentAider.historyFile(arguments: ["aider", "--chat-history-file", "notes/chat.md"], cwd: "/work/app", environment: [:],
                                            home: home, read: none, exists: exists) == "/work/app/notes/chat.md",
                     "the one its command line names")
        suite.expect(AgentAider.historyFile(arguments: ["aider"], cwd: "/work/app", environment: ["AIDER_CHAT_HISTORY_FILE": "/tmp/h.md"],
                                            home: home, read: none, exists: exists) == "/tmp/h.md", "or its environment")
        let config = { (path: String) -> String? in
            path == "/Users/me/.aider.conf.yml" ? "model: sonnet\nchat-history-file: \"~/aider/history.md\" # mine\n" : nil
        }
        suite.expect(AgentAider.historyFile(arguments: ["aider"], cwd: "/work/app", environment: [:], home: home, read: config, exists: exists)
                     == "/Users/me/aider/history.md", "or a config file")
        var procargs: [UInt8] = [2, 0, 0, 0]
        for (text, padding) in [("/usr/bin/python3", 3), ("python3", 1), ("/x/aider", 1), ("HOME=/", 1)] {
            procargs += Array(text.utf8)
            procargs += [UInt8](repeating: 0, count: padding)
        }
        suite.expect(AgentAider.arguments(procargs) == ["python3", "/x/aider"],
                     "arguments from KERN_PROCARGS2, the environment left out")
        let running = AgentAider.Running(pid: 42, cwd: "/w", arguments: [], started: Date(timeIntervalSince1970: 100), tty: nil)
        suite.expect(running.id == "aider-42-100", "one id per process and start")
    }

    // MARK: History

    static func history(_ suite: TestSuite) {
        let first = AgentAider.history(started, started: nil)
        suite.expect(first.prompts == 0 && first.model == "openai/mock-coder" && first.lastReply == nil,
                     "a new chat: the model, nothing sent yet")
        let second = AgentAider.history(replied, started: nil)
        suite.expect(second.prompts == 1 && second.lastPrompt == "slow" && second.lastReply == "Slow answer finished."
                     && second.tokens.input == 2500 && second.tokens.output == 4, "a message, its reply and its tokens")
        let third = AgentAider.history(danger, started: nil)
        suite.expect(third.prompts == 2 && third.replyCommands == ["rm -rf junk"] && third.cost == 0.03
                     && third.tokens.input == 5000 && third.notes.last == "rm -rf junk", "the reply's command, the session's cost")
        let fourth = AgentAider.history(ran, started: nil)
        suite.expect(fourth.tools == [AgentAider.History.Tool(name: "Bash", input: "rm -rf junk")], "the command Aider ran")
        let two = "#### one  \n#### two  \n\nok\n"
        suite.expect(AgentAider.history(two, started: nil).lastPrompt == "one\ntwo" && AgentAider.history(two, started: nil).prompts == 1,
                     "a message over several lines is one")
        let older = "# aider chat started at 2026-12-01 09:00:00\n\n#### old  \n\nold reply\n\n" + replied
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let start = format.date(from: "2026-12-02 01:30:36")!
        suite.expect(AgentAider.history(older, started: start).prompts == 1, "only the chat the process started")
        suite.expect(AgentAider.history(older, started: format.date(from: "2026-12-01 09:00:01")!).prompts == 1
                     && AgentAider.history(older, started: format.date(from: "2026-12-01 09:00:01")!).lastReply == "old reply",
                     "an earlier process's chat ends where a later Aider in the same repository began its own")
        var out = AgentAider.History()
        AgentAider.add(tokens: "Tokens: 4.9k sent, 1.2k cache write, 3.4k cache hit, 120 received.", into: &out)
        AgentAider.add(tokens: "Cost: $0.01 message, $0.04 session.", into: &out)
        suite.expect(out.tokens.input == 4900 && out.tokens.output == 120 && out.cost == 0.04, "a cost on a line of its own")
        suite.expect(AgentAider.amount("1.2M") == 1_200_000 && AgentAider.amount("15") == 15 && AgentAider.amount("x") == nil, "amounts")
        suite.expect(AgentAider.waitsOn(third)?.question == "Run shell command?" && AgentAider.waitsOn(third)?.subject == ["rm -rf junk"],
                     "the history alone: a command of the reply printed last is asked about")
        suite.expect(AgentAider.waitsOn(fourth)?.question == "Add command output to the chat?", "after Running, its output may be asked about")
        suite.expect(AgentAider.waitsOn(second) == nil, "after the tokens, the prompt")
        suite.expect(AgentAider.waitsOn(first) == nil, "a new chat waits at its prompt")
    }

    // MARK: Screen

    static func screen(_ suite: TestSuite) {
        let shell = AgentAider.question(onScreen: shellScreen)
        suite.expect(shell?.question == "Run shell command?" && shell?.subject == ["rm -rf junk"]
                     && shell?.choices.map(\.label) == ["Yes", "No", "Don't ask again"] && shell?.choices.map(\.key) == ["y", "n", "d"],
                     "a shell command's question, its command and choices")
        let output = AgentAider.question(onScreen: outputScreen)
        suite.expect(output?.question == "Add command output to the chat?" && output?.subject == [],
                     "a question printed over a command's output takes none of it")
        suite.expect(AgentAider.question(onScreen: promptScreen) == nil && AgentAider.atPrompt(promptScreen), "Aider's own prompt")
        let answered = ["echo second", "Run shell command? (Y)es/(N)o/(S)kip all/(D)on't ask again [Yes]: n", "─────────", "diff>"]
        suite.expect(AgentAider.question(onScreen: answered) == nil && AgentAider.atPrompt(answered),
                     "an answered question over the prompt is no longer asked")
        suite.expect(AgentAider.question(onScreen: ["", "x.py", "Create new file? (Y)es/(N)o [Yes]: ye"])?.question == "Create new file?",
                     "a question with an answer being typed still is")
        suite.expect(AgentAider.atPrompt(["> fix the bug"]) && AgentAider.atPrompt(["architect multi> "]) && !AgentAider.atPrompt(["Running ls"]),
                     "its prompt with what's typed, in any mode")
        let wrapped = ["", "src/new_module_with_a_long_name.py", "Allow edits to file that has not been added to the chat? (Y)e",
                       "s/(N)o [Yes]: "]
        suite.expect(AgentAider.question(onScreen: wrapped)?.question == "Allow edits to file that has not been added to the chat?"
                     && AgentAider.question(onScreen: wrapped)?.subject == ["src/new_module_with_a_long_name.py"],
                     "a question wrapped over two lines")
        let group = AgentAider.question(onScreen: ["", "src/a.py", "Add file to the chat? (Y)es/(N)o/(A)ll/(S)kip all/(D)on't ask again [Yes]: "])
        suite.expect(group?.choices.map(\.label) == ["Yes", "No", "All", "Skip all", "Don't ask again"], "a group's choices")
        suite.expect(AgentAider.same(shell!, AgentAider.Question(question: "Run shell command?", choices: AgentAider.yesNo, subject: ["rm -rf  junk"]))
                     && !AgentAider.same(shell!, AgentAider.Question(question: "Create new file?", choices: AgentAider.yesNo, subject: ["rm -rf junk"]))
                     && !AgentAider.same(shell!, AgentAider.Question(question: "Run shell command?", choices: AgentAider.yesNo, subject: ["ls"])),
                     "the card's question is the one on screen, whatever the wrapping")
        let card = AgentAider.ask(shell!, id: "a-1", cwd: "/w", at: now)
        suite.expect(card.tool == "Bash" && card.requestID == "a-1" && card.content?.full.contains("rm -rf junk") == true && !card.asksQuestions,
                     "a shell command asks as a command")
        let other = AgentAider.ask(group!, id: "a-2", cwd: "/w", at: now)
        suite.expect(other.asksQuestions && other.questions.first?.question == "Add file to the chat?\nsrc/a.py"
                     && other.questions.first?.options.count == 5, "another question offers its own choices")
    }

    // MARK: Keys

    static func keys(_ suite: TestSuite) {
        let shell = AgentAider.ask(AgentAider.question(onScreen: shellScreen)!, id: "a", cwd: nil, at: now)
        suite.expect(AgentAider.keys(.allow, shell) == [.keys([.letter("y")]), .enter], "y and Return allow")
        suite.expect(AgentAider.keys(.deny, shell) == [.keys([.letter("n")]), .enter], "n and Return deny")
        suite.expect(AgentAider.keys(.allowAlways, shell) == nil, "no Always: Aider's \"Don't ask again\" means no")
        let group = AgentAider.ask(AgentAider.question(onScreen: ["", "src/a.py",
                                                                  "Add file to the chat? (Y)es/(N)o/(A)ll/(S)kip all/(D)on't ask again [Yes]: "])!,
                                   id: "b", cwd: nil, at: now)
        let text = group.questions[0].question
        suite.expect(AgentAider.keys(.answer([text: ["Skip all"]]), group) == [.keys([.letter("s")]), .enter], "a choice by its letter")
        suite.expect(AgentAider.keys(.answer([text: ["Don't ask again"]]), group) == [.keys([.letter("d")]), .enter], "the last choice too")
        suite.expect(AgentAider.keys(.answer([text: ["ye"]]), group) == [.keys([.letter("y")]), .enter], "a typed answer Aider takes")
        suite.expect(AgentAider.keys(.answer([text: ["maybe"]]), group) == nil, "one it wouldn't, never")
        suite.expect(ClaudeTyping.enterDelay(.aider) == nil, "a reply sends on one Return: a second would take the next question's Yes")
    }

    // MARK: Watcher

    static func watcher(_ suite: TestSuite) {
        let watcher = AgentAiderWatcher()
        let process = AgentAider.Running(pid: 4242, cwd: "/w/app", arguments: ["aider"], started: nil, tty: "/dev/ttys1")
        var file = started
        var size = 0
        var input = AgentAider.Input.reading
        var command = false
        var lines = promptScreen
        var reads = 0
        func scan(readable: Bool = true) -> [AgentHookEvent] {
            size += 1
            return watcher.scan([process], now: now, policy: ClaudeContentPolicy(previews: true),
                                historyFile: { _ in "/w/app/.aider.chat.history.md" },
                                look: { _ in .init(input: input, runsCommand: command) },
                                readable: { _ in readable },
                                screen: { _ in reads += 1; return lines },
                                text: { [file, size] _ in ([size], file) })
        }
        func kinds(_ events: [AgentHookEvent]) -> [String] { events.map { DiagnosticsJournal.label($0.kind).name } }
        let first = scan()
        suite.expect(first.contains { if case .started = $0.kind { return true }; return false }
                     && first.contains { if case .model("openai/mock-coder") = $0.kind { return true }; return false }
                     && !first.contains { if case .stopped = $0.kind { return true }; return false },
                     "found at its prompt: listed with its model, nothing ended")
        file = replied.replacingOccurrences(of: "Slow answer finished.\n\n> Tokens: 2.5k sent, 4 received.  \n", with: "")
        input = .working
        let working = scan()
        suite.expect(working.contains { if case .prompt("slow") = $0.kind { return true }; return false }, "a message opens a turn")
        file = replied
        input = .reading
        lines = promptScreen
        let done = scan()
        suite.expect(done.contains { if case .stopped("Slow answer finished.", false) = $0.kind { return true }; return false },
                     "back at its prompt: the turn ends with its reply")
        file = danger
        input = .working
        _ = scan()
        input = .reading
        lines = shellScreen
        let asked = scan()
        guard case .permission(let card)? = asked.first(where: { if case .permission = $0.kind { return true }; return false })?.kind else {
            return suite.expect(false, "a shell command is asked about: \(kinds(asked))")
        }
        suite.expect(card.tool == "Bash" && watcher.asked(process.id)?.id == card.requestID, "a card for the command on screen")
        let before = reads
        _ = scan()
        suite.expect(reads == before + 1, "read again when the history changed")
        let again = watcher.scan([process], now: now, policy: ClaudeContentPolicy(previews: true),
                                 historyFile: { _ in "/w/app/.aider.chat.history.md" },
                                 look: { _ in .init(input: .reading, runsCommand: false) }, readable: { _ in true },
                                 screen: { _ in reads += 1; return shellScreen }, text: { [file, size] _ in ([size], file) })
        suite.expect(reads == before + 1 && !again.contains { if case .permission = $0.kind { return true }; return false },
                     "nothing changed: the screen isn't read again, the card stays")
        _ = watcher.scan([process], now: now.addingTimeInterval(2), policy: ClaudeContentPolicy(previews: true),
                         historyFile: { _ in "/w/app/.aider.chat.history.md" },
                         look: { _ in .init(input: .reading, runsCommand: false) }, readable: { _ in true },
                         screen: { _ in reads += 1; return shellScreen }, text: { [file, size] _ in ([size], file) })
        suite.expect(reads == before + 2, "a question on screen is looked at again a moment later: its answer may not be drawn yet")
        file = ran
        command = true
        let running = scan()
        suite.expect(running.contains { if case .permissionSettled(card.requestID) = $0.kind { return true }; return false }
                     && running.contains { if case .toolStarted(let use) = $0.kind { return use.name == "Bash" }; return false },
                     "answered: the card goes, the command runs")
        command = false
        lines = outputScreen
        let output = scan()
        suite.expect(output.contains { if case .permission(let next) = $0.kind { return next.asksQuestions }; return false },
                     "the next question, about the command's output")
        lines = promptScreen
        file = ran + "> Add command output to the chat? (Y)es/(N)o/(D)on't ask again [Yes]: n  \n"
        let back = scan()
        suite.expect(back.contains { if case .stopped = $0.kind { return true }; return false }, "answered, back at the prompt")
        // Where the screen can't be read, the history says what it can.
        let blind = AgentAiderWatcher()
        file = danger
        input = .reading
        let unread = blind.scan([process], now: now, policy: ClaudeContentPolicy(previews: true),
                                historyFile: { _ in "x" }, look: { _ in .init(input: input, runsCommand: false) }, readable: { _ in false },
                                screen: { _ in suite.expect(false, "never read where it can't be"); return nil },
                                text: { [file] _ in ([1], file) })
        suite.expect(unread.contains { if case .client(AgentAider.terminalClient) = $0.kind { return true }; return false }
                     && unread.contains { if case .permission(let ask) = $0.kind { return ask.tool == "Bash" }; return false },
                     "a command the reply named, asked about in Aider")
        let gone = watcher.scan([], now: now, policy: ClaudeContentPolicy(previews: true), historyFile: { _ in "" },
                                look: { _ in .init(input: .unknown, runsCommand: false) }, readable: { _ in false }, screen: { _ in nil })
        suite.expect(gone.contains { if case .ended = $0.kind { return $0.sessionID == process.id }; return false } && watcher.sessions.isEmpty,
                     "quitting takes the row away")
        // Two Aiders in one repository share its history; each reads its own chat.
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let shared = AgentAiderWatcher()
        let older = AgentAider.Running(pid: 1, cwd: "/w", arguments: [], started: format.date(from: "2026-12-02 01:30:36"), tty: "/dev/ttys2")
        let newer = AgentAider.Running(pid: 2, cwd: "/w", arguments: [], started: format.date(from: "2026-12-02 02:03:16"), tty: "/dev/ttys3")
        let both = replied + "\n# aider chat started at 2026-12-02 02:03:16\n\n"
        func scanBoth(_ text: String, _ stamp: Int) -> [AgentHookEvent] {
            shared.scan([older, newer], now: now, policy: ClaudeContentPolicy(previews: true), historyFile: { _ in "/w/h.md" },
                        look: { _ in .init(input: .reading, runsCommand: false) }, readable: { _ in true }, screen: { _ in promptScreen },
                        text: { _ in ([stamp], text) })
        }
        _ = scanBoth(both, 1)
        let other = scanBoth(both + "#### only the newer one  \n\nok\n", 2)
        suite.expect(other.contains { if case .prompt = $0.kind { return $0.pid == 2 }; return false }
                     && !other.contains { if case .prompt = $0.kind { return $0.pid == 1 }; return false },
                     "a message in the newer chat opens no turn in the older one")
        // Previews off: no prompt or reply text.
        let quiet = AgentAiderWatcher()
        file = started
        input = .reading
        lines = promptScreen
        _ = quiet.scan([process], now: now, policy: ClaudeContentPolicy(previews: false), historyFile: { _ in "x" },
                       look: { _ in .init(input: .reading, runsCommand: false) }, readable: { _ in true }, screen: { _ in promptScreen },
                       text: { [file] _ in ([1], file) })
        let private_ = quiet.scan([process], now: now, policy: ClaudeContentPolicy(previews: false), historyFile: { _ in "x" },
                                  look: { _ in .init(input: .working, runsCommand: false) }, readable: { _ in true }, screen: { _ in nil },
                                  text: { _ in ([2], replied) })
        suite.expect(private_.contains { if case .prompt(nil) = $0.kind { return true }; return false }, "previews off: the turn, not its text")
    }

    // MARK: Installed

    static func installed(_ suite: TestSuite) {
        suite.expect(ClaudeSessionProvider.hookAgents.contains(.aider), "Aider has a switch, a mark and rows")
        suite.expect(!ClaudeSessionProvider.installedAgents.contains(.aider) && !ClaudeSessionProvider.aider.installsHooks,
                     "nothing is installed into Aider")
        suite.expect(ClaudeSessionProvider.aider.displayName == "Aider" && ClaudeSessionProvider.aider.answersPermissions,
                     "named Aider, answered where its screen is read")
        let home = URL(fileURLWithPath: "/tmp/ob-aider-none")
        suite.expect(AgentHookInstaller.file(.aider, home: home, bundle: "com.openbar.app") == nil, "no hook file")
        suite.expect(AgentHookInstaller.hookFile(.aider, home: home, bundle: "com.openbar.app") == nil, "no hook record")
        suite.expect(NotchClaudeSessionsSupport.agentKey(.aider) == DefaultsKey.notchSessionsAgentAider, "its own switch")
        suite.expect(AgentCLI.command(.aider) == "aider" && !AgentCLI.startsWithPrompt(.aider) && AgentCLI.startArguments(.aider, prompt: "hi") == [],
                     "New session starts aider; --message would send the prompt and quit")
        suite.expect(ClaudeSessionProvider.aider.character == .aider, "its own figure")
        suite.expect(AgentAider.readsScreen(.terminal(tty: "/dev/ttys1")) && AgentAider.readsScreen(.kitty(window: 1, socket: "unix:/k"))
                     && !AgentAider.readsScreen(.kitty(window: 1, socket: nil)) && !AgentAider.readsScreen(.ghostty(tty: "/dev/ttys1")),
                     "screens read where the island types")
    }
}
