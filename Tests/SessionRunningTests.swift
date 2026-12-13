// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Darwin
import Foundation

/// What a session left running, with its ports and Stop (#440).
enum SessionRunningTests {
    static func run(_ suite: TestSuite) {
        suite.run("a shell counts only when it runs a command") { shells(suite) }
        suite.run("a program is named by its script") { labels(suite) }
        suite.run("Claude Code's wrapped command reads as typed") { wrapped(suite) }
        suite.run("the agent's commands are found and its helpers left out") { found(suite) }
        suite.run("a Codex command goes to the thread of its folder") { folders(suite) }
        suite.run("a real server is found with its port and stopped") { realServer(suite) }
        suite.run("the row's mark: a lone server's port, else how many run") { marks(suite) }
        suite.run("a server sent off with nohup is a guess by its folder and start") { strays(suite) }
        suite.run("a session whose agent exited rests, ended, with nothing to answer") { ended(suite) }
        suite.run("what an agent left stays after it exits; a guess alone keeps nothing") { afterExit(suite) }
        suite.run("Port Manager names the session behind a port") { origins(suite) }
    }

    /// An agent (10, in /w/app, started at 100) and what launchd took in.
    static func strays(_ suite: TestSuite) {
        let table = SessionRunning.Table([
            proc(10, 1, "claude", 100),
            proc(30, 1, "python3", 150),
            proc(31, 1, "node", 90),
            proc(32, 1, "node", 160),
            proc(33, 1, "node", 198.5),
            proc(34, 1, "node", 100.5),
            proc(35, 1, "sh", 170), proc(36, 35, "nc", 170.1),
            proc(37, 40, "node", 175), proc(40, 1, "zsh", 50),
            proc(50, 1, "claude", 120),
            proc(60, 1, "node", 180),
            proc(70, 1, "tmux", 181),
        ])
        let folders: [Int32: String] = [30: "/w/app", 31: "/w/app", 32: "/elsewhere", 33: "/w/app", 34: "/w/app/",
                                        35: "/w/app", 37: "/w/app", 50: "/w/app", 60: "/w/app",
                                        70: "/w/app"]
        let ours = { (pid: Int32) in pid == 36 }
        let agents = [(id: "a", pid: Int32(10), cwd: "/w/app")]
        let found = SessionRunning.strays(table, agents: agents, now: 200, ours: ours, cwd: { folders[$0] })
        suite.expect(found.map(\.root) == [50, 30, 60], "only orphans of its folder, started after it and old enough, oldest first: \(found.map(\.root))")
        suite.expect(found.first { $0.root == 30 }.map { $0.members == [30] && $0.session == "a" } == true, "its tree, for the session")
        // A second session in the folder, started later, takes what started after it.
        let two = agents + [(id: "b", pid: Int32(50), cwd: "/w/app/")]
        let shared = SessionRunning.strays(table, agents: two, now: 200, ours: ours, cwd: { folders[$0] })
        suite.expect(shared.map { "\($0.root):\($0.session)" } == ["30:b", "60:b"],
                     "the one that started last: \(shared.map { "\($0.root):\($0.session)" })")
        suite.expect(!shared.contains { $0.root == 50 }, "an agent that is an orphan itself is never one")
        suite.expect(SessionRunning.strays(table, agents: [(id: "c", pid: 99, cwd: "/w/app")], now: 200, ours: ours,
                                           cwd: { folders[$0] }).isEmpty, "an agent that is gone")
        // The home folder is where the Dock's apps keep theirs: no guesses there.
        let home = NSHomeDirectory()
        suite.expect(SessionRunning.strays(table, agents: [(id: "h", pid: 10, cwd: home)], now: 200, ours: ours,
                                           cwd: { _ in home }).isEmpty, "a session in the home folder guesses nothing")
    }

    static func session(_ id: String, pid: Int32, cwd: String) -> ClaudeSession {
        ClaudeSession(id: id, pid: pid, cwd: cwd, project: "app", name: "app", host: .unknown, phase: .idle,
                      phaseSince: Date(timeIntervalSince1970: 1), timeline: [], subagents: [], tokens: AgentTokens(),
                      cost: 0, hooked: true)
    }

    static func ended(_ suite: TestSuite) {
        var last = session("s", pid: 4242, cwd: "/w/app")
        last.phase = .waitingPermission
        last.canStop = true
        last.waitingFor = "Allow?"
        let at = Date(timeIntervalSince1970: 100)
        let ended = SessionRunning.ended(last, now: at)
        suite.expect(ended.ended == at && ended.phase == .idle && ended.phaseSince == at, "at rest since it ended")
        suite.expect(ended.pid == 0 && !ended.canStop && ended.waitingFor == nil && ended.permission == nil,
                     "nothing to stop or answer")
        suite.expect(SessionRunning.ended(ended, now: Date(timeIntervalSince1970: 200)).ended == at, "kept once more, it keeps when it ended")
        let text = NotchClaudeSessionStrings.enUS
        suite.expect(text.endedMark == "Ended", "called Ended")
        // Keys typed into its terminal would go to the shell left behind.
        var typed = last
        typed.phase = .idle
        typed.waitingFor = nil
        typed.host = .tmux(ClaudeTmuxPane(tmux: "/tmp/t,42,0", pane: "%1")!)
        suite.expect(NotchClaudeSessionsSupport.canReply(typed), "a live one in tmux takes a reply")
        let gone = SessionRunning.ended(typed, now: at)
        suite.expect(!NotchClaudeSessionsSupport.repliesReach(gone) && !NotchClaudeSessionsSupport.canReply(gone),
                     "an ended one takes none")
        for language in AppLanguage.allCases where language != .enUS {
            let words = FeatureStrings.notchClaudeSessions(language)
            suite.expect(words.endedMark != text.endedMark && words.endedReply != text.endedReply
                         && words.runningGuess != text.runningGuess, "\(language) says it in its own words")
        }
    }

    /// A stand-in agent leaves a server under it and one sent off with
    /// `nohup`, then is killed: the session stays, ended, with both, until
    /// the one it tracked is stopped.
    static func afterExit(_ suite: TestSuite) {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openbar-after-exit-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let agent = Process()
        agent.executableURL = URL(fileURLWithPath: "/bin/sh")
        agent.currentDirectoryURL = folder
        agent.arguments = ["-c", "sh -c '/usr/bin/python3 -m http.server --bind 127.0.0.1 0 >/dev/null 2>&1; true' & "
            + "sleep 1.5; sh -c 'nohup /usr/bin/python3 -m http.server --bind 127.0.0.1 0 >/dev/null 2>&1 &'; wait"]
        agent.standardInput = FileHandle.nullDevice
        do { try agent.run() } catch { return suite.expect(false, "the agent starts: \(error)") }
        defer { if agent.isRunning { agent.terminate() } }
        // The folder as the process table has it (`/private/var/…`).
        let real = realpath(folder.path, nil).map { path in defer { free(path) }; return String(cString: path) } ?? folder.path
        let live = session("after-exit-\(agent.processIdentifier)", pid: agent.processIdentifier, cwd: real)
        let later = { Date().addingTimeInterval(10) }
        var listed: [ClaudeSession] = []
        for _ in 0..<80 {
            SessionRunning.refreshSoon()
            listed = SessionRunning.decorate([live], now: later())
            let running = listed.first?.running ?? []
            if running.contains(where: \.guess), running.contains(where: { !$0.guess && !$0.ports.isEmpty }) { break }
            usleep(100_000)
        }
        let running = listed.first?.running ?? []
        let guess = running.first(where: \.guess)
        defer {
            // What it sent off, whatever happened, is ended.
            for orphan in SessionRunning.Platform.table().procs.values
                where orphan.parent == 1 && ClaudeSessionHosts.cwd(of: orphan.pid) == real {
                kill(orphan.pid, SIGTERM)
            }
        }
        suite.expect(guess != nil && running.contains { !$0.guess }, "found under the agent and as a guess: \(running)")
        suite.expect(guess?.command.contains("-m http.server") == true, "the guess is named by its program")
        kill(agent.processIdentifier, SIGKILL)
        agent.waitUntilExit()
        // The list can show the session a moment longer, its agent gone.
        SessionRunning.refreshSoon()
        let lagging = SessionRunning.decorate([live], now: later())
        suite.expect(lagging.first?.running.count == 2, "both kept while the session outlives its agent")
        // The agent's session leaves the list; it stays, ended, with both.
        let gone = SessionRunning.decorate([], now: later())
        suite.expect(gone.count == 1 && gone.first?.ended != nil && gone.first?.id == live.id, "listed as ended")
        suite.expect(gone.first?.running.count == 2, "with both: \(gone.first?.running ?? [])")
        guard let tracked = gone.first?.running.first(where: { !$0.guess }) else { return }
        suite.expect(SessionRunning.stop(session: live.id, task: guess?.id ?? "") == .guessed, "a guess has no Stop")
        suite.expect(SessionRunning.stop(session: live.id, task: tracked.id) == nil, "Stop ends the one it tracked")
        var left: [ClaudeSession] = gone
        for _ in 0..<60 where !left.isEmpty {
            usleep(100_000)
            SessionRunning.refreshSoon()
            left = SessionRunning.decorate([], now: later())
        }
        suite.expect(left.isEmpty, "the guess alone keeps nothing: \(left.map(\.running))")
    }

    static func marks(_ suite: TestSuite) {
        let at = Date(timeIntervalSince1970: 1)
        let dev = ClaudeRunningTask(id: "1:1", command: "npm run dev", ports: [3000, 24678], started: at)
        let watch = ClaudeRunningTask(id: "2:2", command: "vitest --watch", ports: [], started: at)
        suite.expect(SessionRunning.mark([]) == nil, "nothing running, no mark")
        suite.expect(SessionRunning.mark([dev]) == .port(3000), "one server: its first port")
        suite.expect(SessionRunning.mark([watch]) == .count(1), "one command with no port: the count")
        suite.expect(SessionRunning.mark([dev, watch]) == .count(2), "two: the count")
        suite.expect(SessionRunning.markHelp([dev, watch]) == "npm run dev :3000 :24678\nvitest --watch",
                     "the tooltip names each command with its ports")
        let text = NotchClaudeSessionStrings.enUS
        suite.expect(text.runningCount(2) == "2 running", "the count's words")
        for language in AppLanguage.allCases {
            let words = FeatureStrings.notchClaudeSessions(language).runningCount(3)
            suite.expect(words.contains("3") && !words.contains("%"), "\(language): \(words)")
        }
    }

    static func words(_ line: String) -> [String] { line.split(separator: " ").map(String.init) }

    static func shells(_ suite: TestSuite) {
        suite.expect(SessionRunning.runsCommand(words("bash -c ls")), "-c")
        suite.expect(SessionRunning.runsCommand(words("/bin/zsh -lc ls")), "-lc")
        suite.expect(SessionRunning.runsCommand(words("pwsh -NoProfile -Command npm run dev")), "-Command")
        suite.expect(!SessionRunning.runsCommand(words("bash --login")), "a login shell")
        suite.expect(!SessionRunning.runsCommand(words("bash script.sh")), "a script")
        suite.expect(!SessionRunning.runsCommand(words("zsh -i")), "an interactive shell")
    }

    static func labels(_ suite: TestSuite) {
        suite.expect(SessionRunning.label(words("node /work/app/node_modules/.bin/vite --port 5173")) == "vite --port 5173",
                     "vite under node")
        suite.expect(SessionRunning.label(words("/opt/homebrew/bin/node /opt/homebrew/lib/node_modules/npm/bin/npm-cli.js run dev"))
                     == "npm run dev", "npm's own script")
        suite.expect(SessionRunning.label(words("/usr/bin/python3 -m http.server 8000")) == "python3 -m http.server 8000",
                     "a module stays as typed")
        suite.expect(SessionRunning.label(words("server " + String(repeating: "x", count: 300)))?.count == 120,
                     "a long command is cut")
        suite.expect(SessionRunning.label([]) == nil, "no words")
    }

    static func wrapped(_ suite: TestSuite) {
        let args = ["/bin/zsh", "-c",
                    "source /Users/me/.claude/shell-snapshots/snapshot-zsh-1.sh 2>/dev/null || true && eval 'npm run dev' < /dev/null && pwd -P >| /tmp/claude-ab-cwd"]
        suite.expect(SessionRunning.shellCommand(args) == "npm run dev", "the part after eval")
        suite.expect(SessionRunning.shellCommand(words("sh -c sleep 30")) == "sleep 30", "a plain -c")
        suite.expect(SessionRunning.shellCommand(words("sh -c")) == nil, "-c with nothing after it")
    }

    /// A session's shell (12) runs npm, whose vite listens; a stranger (40)
    /// listens too, and a pid reused after the shell (50 under 51) is not it.
    static func origins(_ suite: TestSuite) {
        let table = SessionRunning.Table([
            proc(10, 1, "claude", 100), proc(12, 10, "zsh", 150), proc(13, 12, "npm", 150.5), proc(15, 13, "node", 151.2),
            proc(40, 1, "postgres", 20),
            proc(51, 1, "zsh", 300), proc(52, 51, "node", 301),
            proc(60, 1, "node", 160),
        ])
        let app = SessionRunning.Origin(agent: "Claude Code", project: "my-app")
        let roots = [(shell: Int32(12), started: 150.0, origin: app), (shell: Int32(51), started: 200.0, origin: app)]
        let found = SessionRunning.origins(of: [15, 13, 12, 40, 52, 60, 99], table: table, roots: roots)
        suite.expect(found[15] == app && found[13] == app && found[12] == app, "the shell and everything under it")
        suite.expect(found[40] == nil && found[60] == nil, "a process outside the session's commands is not named")
        suite.expect(found[52] == nil, "a shell pid reused by a stranger is not the session's")
        suite.expect(found[99] == nil, "a pid gone from the table is not named")

        let entry = PortManagerEntry(port: 5173, protocolName: "TCP", address: "127.0.0.1:5173", pid: 15,
                                     processName: "node", startedAt: nil, origin: app)
        let en = FeatureStrings.portManager(.enUS)
        suite.expect(PortManagerSupport.originText(entry, strings: en) == "from Claude Code · my-app", "the row's words")
        var bare = entry
        bare.origin = SessionRunning.Origin(agent: "Codex", project: "")
        suite.expect(PortManagerSupport.originText(bare, strings: en) == "Codex", "no project: the agent alone")
        bare.origin = nil
        suite.expect(PortManagerSupport.originText(bare, strings: en) == nil, "no session, no words")
        for language in AppLanguage.allCases {
            let text = PortManagerSupport.originText(entry, strings: FeatureStrings.portManager(language)) ?? ""
            suite.expect(text.contains("Claude Code") && text.contains("my-app") && !text.contains("%"),
                         "the words name the agent and the project in \(language)")
        }
    }

    static func proc(_ pid: Int32, _ parent: Int32, _ name: String, _ started: Double) -> SessionRunning.Proc {
        SessionRunning.Proc(pid: pid, parent: parent, name: name, started: started)
    }

    /// An agent (10) with an MCP server, a shell running `npm run dev`
    /// under vite, a sandboxed http.server, a shell of a second ago, the
    /// island's hook, a stranger that reused a pid, a shell that handed
    /// itself to its program, and a late MCP server.
    static func found(_ suite: TestSuite) {
        let table = SessionRunning.Table([
            proc(10, 1, "claude", 100), proc(11, 10, "node", 101),
            proc(12, 10, "zsh", 150), proc(13, 12, "node", 150.5), proc(14, 13, "sh", 151), proc(15, 14, "node", 151.2),
            proc(16, 10, "sandbox-exec", 160), proc(17, 16, "bash", 160.1), proc(18, 17, "python3", 160.2),
            proc(19, 10, "zsh", 199), proc(20, 19, "sleep", 199.1),
            proc(21, 10, "sh", 170), proc(22, 21, "nc", 170.1),
            proc(23, 10, "bash", 90),
            proc(24, 10, "npm", 180), proc(25, 24, "node", 180.3),
            proc(26, 10, "node", 185), proc(27, 10, "caffeinate", 186),
        ])
        let args: [Int32: [String]] = [
            11: words("node /Users/me/.npm/_npx/1/mcp-server-trello"),
            12: words("/bin/zsh -c npm run dev"), 13: words("npm run dev"), 14: words("sh -c vite"),
            15: words("node /work/app/node_modules/.bin/vite"),
            16: words("sandbox-exec -p x bash -lc python3 -m http.server 8000"),
            17: words("bash -lc python3 -m http.server 8000"), 18: words("python3 -m http.server 8000"),
            19: words("/bin/zsh -c sleep 30"), 20: words("sleep 30"),
            21: ["/bin/sh", "-c", "/usr/bin/nc -U '/tmp/x.sock' 2>/dev/null; exit 0 # openbar-hook com.openbar.app"],
            22: words("/usr/bin/nc -U /tmp/x.sock"),
            23: words("bash -c whoami"),
            24: words("npm run storybook"), 25: words("node /work/app/node_modules/.bin/storybook dev -p 6006"),
            26: words("node /Users/me/servers/github-mcp-server/index.js"),
            27: words("caffeinate -i -t 300"),
        ]
        let argsOf = { (pid: Int32) in args[pid] ?? [] }
        let ours = { (pid: Int32) in argsOf(pid).contains { $0.contains("openbar-hook") } }
        let ports = { (members: [Int32]) -> [Int] in
            members.flatMap { pid -> [Int] in
                switch pid {
                case 15: return [5173, 5173, 24678]
                case 18: return [8000]
                case 25: return [6006]
                case 11: return [9999]
                default: return []
                }
            }
        }
        let found = SessionRunning.find(table, owner: 10, now: 200, args: argsOf, ours: ours, ports: ports)
        suite.expect(found.map(\.task.command) == ["npm run dev", "python3 -m http.server 8000", "npm run storybook"],
                     "the three commands, oldest first: \(found.map(\.task.command))")
        suite.expect(found.map(\.task.ports) == [[5173, 24678], [8000], [6006]], "ports once each, lowest first")
        suite.expect(found.first?.members == [12, 13, 14, 15], "the shell and everything under it")
        suite.expect(found.first?.task.id == "12:150", "named by its shell's pid and start")
        let later = SessionRunning.find(table, owner: 10, now: 210, args: argsOf, ours: ours, ports: ports)
        suite.expect(later.count == 4 && later.last?.task.command == "sleep 30", "a young shell, once old enough")
        suite.expect(SessionRunning.find(table, owner: 99, now: 200, args: argsOf, ours: ours, ports: ports).isEmpty,
                     "an owner that is gone")
    }

    static func folders(_ suite: TestSuite) {
        let threads = [(id: "a", cwd: "/w/app"), (id: "b", cwd: "/w/app/web"), (id: "c", cwd: "/w/api"), (id: "d", cwd: "/w/api/")]
        suite.expect(SessionRunning.owner(of: "/w/app", among: threads) == "a", "its own folder")
        suite.expect(SessionRunning.owner(of: "/w/app/docs", among: threads) == "a", "a folder inside it")
        suite.expect(SessionRunning.owner(of: "/w/app/web/src", among: threads) == "b", "the deepest thread holding it")
        suite.expect(SessionRunning.owner(of: "/w/api", among: threads) == nil, "two threads in one folder: none")
        suite.expect(SessionRunning.owner(of: "/w/app-two", among: threads) == nil, "a sibling folder is not inside")
        suite.expect(SessionRunning.owner(of: "/elsewhere", among: threads) == nil, "nobody's folder")
        // Two threads in one folder (an older one still loaded): the one whose call ran the shell.
        let timed = [(id: "c", cwd: "/w/api", calls: [100.0]), (id: "d", cwd: "/w/api/", calls: [500.0])]
        suite.expect(SessionRunning.owner(of: "/w/api", started: 501, among: timed) == "d", "the newer call ran it")
        suite.expect(SessionRunning.owner(of: "/w/api", started: 99, among: timed) == "c", "a clock a little behind")
        suite.expect(SessionRunning.owner(of: "/w/api", started: 300, among: timed) == nil, "no call near it: none")
        suite.expect(SessionRunning.owner(of: "/w/api", started: 506, among: timed) == nil, "too long after the call")
        let both = [(id: "c", cwd: "/w/api", calls: [500.0]), (id: "d", cwd: "/w/api", calls: [501.0])]
        suite.expect(SessionRunning.owner(of: "/w/api", started: 502, among: both) == nil, "two calls near it: none")
        suite.expect(SessionRunning.owner(of: "/w/app/web/src", started: 0, among: timed + [(id: "b", cwd: "/w/app/web", calls: [])]) == "b",
                     "one thread in the deepest folder needs no call")
    }

    /// A real server under a real shell, as an agent would leave it: found
    /// with its port, then stopped with everything under the shell.
    static func realServer(_ suite: TestSuite) {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else { return }
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "/usr/bin/python3 -m http.server --bind 127.0.0.1 0 >/dev/null 2>&1; true"]
        shell.standardInput = FileHandle.nullDevice
        do { try shell.run() } catch { return suite.expect(false, "the shell starts: \(error)") }
        defer { if shell.isRunning { shell.terminate() } }
        let me = getpid()
        var item: SessionRunning.Found?
        for _ in 0..<80 {
            usleep(100_000)
            let table = SessionRunning.Platform.table()
            item = SessionRunning.find(table, owner: me, now: Date().timeIntervalSince1970 + 10,
                                       args: SessionRunning.Platform.arguments, ours: { _ in false },
                                       ports: { $0.flatMap(SessionRunning.Platform.listening) })
                .first { $0.shell == shell.processIdentifier }
            if item?.task.ports.isEmpty == false { break }
        }
        guard let item, let port = item.task.ports.first else { return suite.expect(false, "the shell is found with a port") }
        suite.expect(item.task.command.contains(" -m http.server"), "named by its program (the Mac's python3 runs as python): \(item.task.command)")
        suite.expect(connects(port), "the port answers")
        let table = SessionRunning.Platform.table()
        SessionRunning.Platform.terminate(item.members.compactMap { table.procs[$0] }.map { ($0.pid, $0.started) }, force: false)
        shell.waitUntilExit()
        var freed = false
        for _ in 0..<50 where !freed {
            freed = !connects(port)
            if !freed { usleep(100_000) }
        }
        suite.expect(freed, "Stop frees the port")
    }

    static func connects(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
    }
}
