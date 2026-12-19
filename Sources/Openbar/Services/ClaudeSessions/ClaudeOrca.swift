// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import AppKit
import Darwin
import Foundation

/// A terminal of Orca a session runs in (#570): the handle Orca names in the
/// environment of every terminal it starts, and the data folder of the Orca
/// that runs it, whose `orca-runtime.json` names the socket Orca answers on.
struct ClaudeOrcaTerminal: Equatable {
    /// The terminal (`ORCA_TERMINAL_HANDLE`, `term_…`).
    let handle: String
    /// Orca's data folder (`ORCA_USER_DATA_PATH`), Orca's default one when
    /// the terminal names none.
    let userData: String

    /// The variables a session's environment is read for.
    static let keys = ["TERM_PROGRAM", "ORCA_TERMINAL_HANDLE", "ORCA_USER_DATA_PATH"]

    init?(environment: [String: String], defaultUserData: () -> String? = ClaudeOrca.defaultUserData) {
        guard environment["TERM_PROGRAM"] == ClaudeOrca.program,
              let handle = environment["ORCA_TERMINAL_HANDLE"]?.trimmingCharacters(in: .whitespaces),
              ClaudeOrca.isHandle(handle) else { return nil }
        let named = environment["ORCA_USER_DATA_PATH"]?.trimmingCharacters(in: .whitespaces) ?? ""
        guard let userData = named.hasPrefix("/") && !named.contains("\n") ? named : defaultUserData() else { return nil }
        self.handle = handle
        self.userData = userData
    }

    init(handle: String, userData: String) {
        self.handle = handle
        self.userData = userData
    }
}

/// Reaches a session in Orca (stablyai/orca), a desktop app that runs coding
/// agents side by side, each in a git worktree of its own, in terminal tabs
/// it splits into panes.
///
/// Orca runs its terminals from a daemon of its own that launchd keeps, so
/// they outlive a restart of the app: the app is no ancestor of the session.
/// The terminal's variables, a process tree with no other app or
/// multiplexer above the session, and Orca's own answer about the handle
/// make the terminal the session's.
///
/// Orca is reached through the API its own `orca` CLI uses: one JSON request
/// per line with the token from `orca-runtime.json`, one answer line per
/// request, keep-alive lines aside. `terminal.send` writes into the terminal
/// as typed without moving the focus; `terminal.focus` switches Orca's
/// window to the terminal's worktree, tab and pane.
enum ClaudeOrca {
    static let bundle = "com.stablyai.orca"
    /// Orca's `TERM_PROGRAM`.
    static let program = "Orca"

    static func isBundle(_ id: String?) -> Bool {
        guard let id else { return false }
        return id == bundle || id.hasPrefix(bundle + ".")
    }

    /// `term_` and Orca's id for the terminal (a UUID, or hex).
    static func isHandle(_ handle: String) -> Bool {
        guard handle.hasPrefix("term_") else { return false }
        let id = handle.dropFirst(5)
        return (1...128).contains(id.count)
            && id.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
    }

    static func defaultUserData() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return home.hasPrefix("/") ? home + "/Library/Application Support/orca" : nil
    }

    // MARK: Which process is in Orca

    /// Whether nothing but Orca holds the session: going up from it, no app
    /// in the Dock (an editor or another terminal started from an Orca tab,
    /// which keeps the tab's variables) other than Orca, no tmux, zellij or
    /// Herdr server, and the session on the terminal device of the topmost
    /// process that has one, the shell Orca started (GNU screen and the like
    /// run it on a device of their own).
    static func holds(pid: Int32,
                      parent: (Int32) -> Int32? = ClaudeCmux.parent(of:),
                      app: (Int32) -> (bundle: String, regular: Bool)? = ClaudeCmux.runningApp,
                      isServer: (Int32) -> Bool = ClaudeCmux.isMultiplexerServer,
                      device: (Int32) -> Int32? = ClaudeCmux.device(of:)) -> Bool {
        guard let own = device(pid) else { return false }
        var top = own
        var current = pid
        for _ in 0..<32 {
            guard let next = parent(current), next > 1 else { break }
            if let found = app(next) {
                if isBundle(found.bundle) { break }
                if found.regular { return false }
            }
            if isServer(next) { return false }
            if let shown = device(next) { top = shown }
            current = next
        }
        return top == own
    }

    // MARK: The socket

    /// The running Orca, as its `orca-runtime.json` names it.
    struct Runtime: Equatable {
        let socket: String
        let token: String
        /// The app's process, which serves the socket and owns its windows.
        let pid: Int32
    }

    /// Reads `orca-runtime.json`: a unix socket among its transports (or the
    /// single `transport` of an older Orca), with a token.
    static func runtime(json: Data) -> Runtime? {
        guard let metadata = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let token = metadata["authToken"] as? String, !token.isEmpty,
              let pid = (metadata["pid"] as? NSNumber)?.int32Value, pid > 1 else { return nil }
        let transports = metadata["transports"] as? [[String: Any]]
            ?? (metadata["transport"] as? [String: Any]).map { [$0] } ?? []
        guard let socket = transports.first(where: { $0["kind"] as? String == "unix" })?["endpoint"] as? String,
              socket.hasPrefix("/"), !socket.contains("\n"),
              socket.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) else { return nil }
        return Runtime(socket: socket, token: token, pid: pid)
    }

    /// The Orca that runs the terminal: its file, a plain one of this user's.
    static func runtime(_ target: ClaudeOrcaTerminal) -> Runtime? {
        let path = (target.userData as NSString).appendingPathComponent("orca-runtime.json")
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_size < 64 << 10, let json = FileManager.default.contents(atPath: path) else { return nil }
        return runtime(json: json)
    }

    /// The Orca app, once the process the file names is Orca.
    static func runningApp(_ runtime: Runtime) -> NSRunningApplication? {
        guard let app = NSRunningApplication(processIdentifier: runtime.pid), !app.isTerminated,
              isBundle(app.bundleIdentifier) else { return nil }
        return app
    }

    /// What one answer line says for request `id`.
    enum Line: Equatable {
        case keepAlive
        case done([String: Any])
        case refused

        static func == (a: Line, b: Line) -> Bool {
            switch (a, b) {
            case (.keepAlive, .keepAlive), (.refused, .refused): return true
            case (.done(let x), .done(let y)): return NSDictionary(dictionary: x).isEqual(to: y)
            default: return false
            }
        }
    }

    static func line(_ data: Data, id: String) -> Line {
        guard let frame = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .refused }
        if frame["_keepalive"] as? Bool == true { return .keepAlive }
        guard frame["id"] as? String == id, frame["ok"] as? Bool == true else { return .refused }
        return .done(frame["result"] as? [String: Any] ?? [:])
    }

    /// The request line, with the token Orca asks of its callers.
    static func requestLine(_ runtime: Runtime, id: String, method: String, params: Any) -> Data? {
        guard let body = try? JSONSerialization.data(withJSONObject: ["id": id, "authToken": runtime.token,
                                                                      "method": method, "params": params]) else { return nil }
        return body + Data([0x0A])
    }

    private static let counter = NSLock()
    private static var next = 0

    private static func requestID() -> String {
        counter.lock()
        defer { counter.unlock() }
        next += 1
        return "openbar-\(getpid())-\(next)"
    }

    /// Sends one request and reads its answer's result. Only a socket of
    /// this user's is written to, the token never to anything else.
    static func request(_ runtime: Runtime, _ method: String, _ params: Any = [String: Any](),
                        timeout: TimeInterval = 3) -> [String: Any]? {
        let id = requestID()
        guard ClaudeHerdr.ownSocket(runtime.socket),
              let request = requestLine(runtime, id: id, method: method, params: params) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var wait = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - floor(timeout)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(runtime.socket.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { return nil }
        let sent = request.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        guard sent == request.count else { return nil }
        let deadline = Date().addingTimeInterval(timeout)
        var pending = Data()
        var total = 0
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while Date() < deadline, total < 8 << 20 {
            let count = read(fd, &chunk, chunk.count)
            guard count > 0 else { return nil }
            total += count
            pending.append(contentsOf: chunk.prefix(count))
            while let end = pending.firstIndex(of: 0x0A) {
                let line = pending.prefix(upTo: end)
                pending = Data(pending.suffix(from: pending.index(after: end)))
                guard !line.allSatisfy({ $0 == 0x20 || $0 == 0x0D }) else { continue }
                switch Self.line(Data(line), id: id) {
                case .keepAlive: continue
                case .done(let result): return result
                case .refused: return nil
                }
            }
        }
        return nil
    }

    /// The Orca running the terminal and its answer about it: the
    /// terminal's worktree, once Orca still has the terminal.
    static func reach(_ target: ClaudeOrcaTerminal) -> (runtime: Runtime, worktree: String?)? {
        guard let runtime = runtime(target),
              let shown = request(runtime, "terminal.show", ["terminal": target.handle]) else { return nil }
        return (runtime, (shown["terminal"] as? [String: Any])?["worktreeId"] as? String)
    }

    // MARK: Reply and keys

    /// A paste as a terminal makes it: bracketed, so line breaks stay text.
    /// Orca writes what it is given as typed.
    static func bracketed(_ text: String) -> String { "\u{1B}[200~\(text)\u{1B}[201~" }

    /// Writes into the terminal; true once Orca says it did.
    static func write(_ runtime: Runtime, handle: String, text: String = "", enter: Bool = false, interrupt: Bool = false) -> Bool {
        var params: [String: Any] = ["terminal": handle]
        if !text.isEmpty { params["text"] = text }
        if enter { params["enter"] = true }
        if interrupt { params["interrupt"] = true }
        let result = request(runtime, "terminal.send", params)
        return (result?["send"] as? [String: Any])?["accepted"] as? Bool == true
    }

    static func send(_ steps: [ClaudeTypingStep], to target: ClaudeOrcaTerminal, pid: Int32) -> ClaudeReplyFailure? {
        guard holds(pid: pid), let runtime = runtime(target) else { return .unreachable }
        for step in steps {
            let done: Bool
            switch step {
            case .wait(let seconds):
                Thread.sleep(forTimeInterval: seconds)
                continue
            case .paste(let text): done = write(runtime, handle: target.handle, text: bracketed(text))
            case .enter: done = write(runtime, handle: target.handle, enter: true)
            case .interrupt: done = write(runtime, handle: target.handle, interrupt: true)
            // As typed: the arrow's escape sequence, digits and letters.
            case .keys(let keys): done = write(runtime, handle: target.handle, text: keys.map(\.bytes).joined())
            }
            guard done else { return .unreachable }
        }
        return nil
    }

    // MARK: Open

    /// Brings Orca forward on the session's terminal: the window, its
    /// worktree, the tab and the pane.
    static func focus(_ target: ClaudeOrcaTerminal, pid: Int32) -> Bool {
        guard holds(pid: pid), let reached = reach(target) else { return false }
        _ = request(reached.runtime, "terminal.focus", ["terminal": target.handle, "navigation": "host"])
        guard let app = runningApp(reached.runtime) else { return true }
        _ = DispatchQueue.main.sync {
            ActivationHandoff.yield(to: app)
            return app.activate(options: [])
        }
        return true
    }

    // MARK: Which terminal is in front (#210)

    /// Whether Orca's focused window shows the terminal: its worktree is the
    /// terminal's, and the terminal is the selected pane of the selected tab
    /// there. nil when Orca can't say. Asked once Orca is in front.
    static func shown(_ target: ClaudeOrcaTerminal, timeout: TimeInterval = 1) -> Bool? {
        guard let reached = reach(target), let worktree = reached.worktree,
              let windows = request(reached.runtime, "window.list", NSNull(), timeout: timeout),
              let active = focusedWorktree(windows) else { return nil }
        guard active == worktree else { return false }
        guard let listed = request(reached.runtime, "terminal.list",
                                   ["worktree": "id:" + worktree, "includeVisualLayouts": true], timeout: timeout)
        else { return nil }
        return selected(listed, worktree: worktree, handle: target.handle)
    }

    /// The worktree Orca's focused window shows: "" when it shows none or no
    /// window has the focus, nil when the answer doesn't say.
    static func focusedWorktree(_ result: [String: Any]) -> String? {
        guard let windows = result["windows"] as? [[String: Any]] else { return nil }
        guard let window = windows.first(where: { $0["focused"] as? Bool == true && $0["live"] as? Bool != false })
        else { return "" }
        let active = (window["view"] as? [String: Any])?["activeWorkspace"] as? [String: Any]
        return active?["workspaceKey"] as? String ?? ""
    }

    /// Whether the terminal is the selected pane of a selected tab in the
    /// worktree's layout; nil when the answer has no layout for it.
    static func selected(_ listed: [String: Any], worktree: String, handle: String) -> Bool? {
        guard let layout = (listed["visualLayouts"] as? [[String: Any]])?.first(where: { $0["worktreeId"] as? String == worktree }),
              let root = layout["root"] as? [String: Any] else { return nil }
        return selected(in: root, handle: handle)
    }

    private static func selected(in node: [String: Any], handle: String) -> Bool {
        switch node["type"] as? String {
        case "split":
            return [node["first"], node["second"]].contains { ($0 as? [String: Any]).map { selected(in: $0, handle: handle) } ?? false }
        case "group":
            guard let active = node["activeTabId"] as? String else { return false }
            return (node["tabs"] as? [[String: Any]] ?? []).contains { tab in
                tab["tabId"] as? String == active
                    && (tab["panes"] as? [String: Any]).map { pane($0, handle: handle, leaf: tab["activeLeafId"] as? String) } ?? false
            }
        default:
            return false
        }
    }

    private static func pane(_ node: [String: Any], handle: String, leaf: String?) -> Bool {
        switch node["type"] as? String {
        case "terminal":
            guard node["handle"] as? String == handle else { return false }
            if let leaf, node["leafId"] as? String == leaf { return true }
            return node["active"] as? Bool == true
        case "pane-split":
            return [node["first"], node["second"]].contains { ($0 as? [String: Any]).map { pane($0, handle: handle, leaf: leaf) } ?? false }
        default:
            return false
        }
    }
}
