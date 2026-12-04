// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import AppKit
import Darwin
import Foundation

/// A cmux terminal a session runs in (#327): the surface and workspace cmux
/// names in the environment of every shell it starts, the socket it listens
/// on, and the cmux app above the session.
struct ClaudeCmuxSurface: Equatable {
    /// The terminal (`CMUX_SURFACE_ID`): a UUID that stays the terminal's
    /// when it moves to another pane or workspace.
    let surface: String
    /// Its workspace when the shell started (`CMUX_WORKSPACE_ID`).
    let workspace: String
    /// cmux's control socket (`CMUX_SOCKET_PATH`).
    let socket: String?
    /// The app's identifier (`CMUX_BUNDLE_ID`): a nightly or a debug build
    /// has one of its own.
    let bundle: String
    /// The cmux process above the session; 0 until it is found, which is
    /// what makes the surface the session's own.
    var app: Int32 = 0

    /// The variables a session's environment is read for.
    static let keys = ["CMUX_SURFACE_ID", "CMUX_WORKSPACE_ID", "CMUX_SOCKET_PATH", "CMUX_BUNDLE_ID"]

    init?(environment: [String: String]) {
        guard let surface = environment["CMUX_SURFACE_ID"].flatMap(Self.uuid),
              let workspace = environment["CMUX_WORKSPACE_ID"].flatMap(Self.uuid) else { return nil }
        self.surface = surface
        self.workspace = workspace
        let socket = environment["CMUX_SOCKET_PATH"] ?? ""
        self.socket = socket.hasPrefix("/") && !socket.contains("\n")
            && socket.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) ? socket : nil
        let bundle = environment["CMUX_BUNDLE_ID"] ?? ""
        self.bundle = ClaudeCmux.isBundle(bundle) ? bundle : ClaudeCmux.bundle
    }

    init(surface: String, workspace: String, socket: String?, bundle: String = ClaudeCmux.bundle, app: Int32 = 0) {
        self.surface = surface
        self.workspace = workspace
        self.socket = socket
        self.bundle = bundle
        self.app = app
    }

    /// A UUID, as cmux writes it (upper case), or nil.
    static func uuid(_ text: String) -> String? {
        UUID(uuidString: text)?.uuidString
    }
}

/// Reaches a session in cmux (cmux.com, manaflow-ai/cmux), a Mac terminal
/// built on Ghostty's engine with workspaces down the side, panes and tabs.
///
/// cmux answers on a socket, one JSON request per line, but only processes
/// started in its own terminals by default ("cmux processes only"); with
/// "Automation mode" in its Settings it takes other apps of the same user
/// too. Where the socket turns the island away, cmux's AppleScript does the
/// same, with the Automation permission macOS asks for once, as for
/// Terminal, iTerm2 and Ghostty. Both name a terminal by the surface id the
/// session's environment holds, so a reply never depends on what is in front.
enum ClaudeCmux {
    static let bundle = "com.cmuxterm.app"

    /// cmux's own identifier, a nightly's (`com.cmuxterm.app.nightly`) or
    /// a debug build's.
    static func isBundle(_ id: String?) -> Bool {
        guard let id else { return false }
        return id == bundle || id.hasPrefix(bundle + ".")
    }

    // MARK: Which process is cmux

    /// The cmux process the session runs under: cmux starts each terminal's
    /// shell itself, through `login`, so it is the nearest app above the
    /// session. An app started from a cmux terminal (an editor, another
    /// terminal) keeps the variables but is the nearer app; a tmux, zellij or
    /// Herdr started in one runs its own server, whose panes are that one's.
    static func app(above pid: Int32,
                    parent: (Int32) -> Int32? = parent(of:),
                    app: (Int32) -> String? = regularApp,
                    isServer: (Int32) -> Bool = isMultiplexerServer) -> Int32? {
        var current = pid
        for _ in 0..<32 {
            guard let next = parent(current), next > 1 else { return nil }
            if let bundle = app(next) { return isBundle(bundle) ? next : nil }
            if isServer(next) { return nil }
            current = next
        }
        return nil
    }

    /// The parent of any process, `login` too: it runs as root, and
    /// `proc_pidinfo` tells another user nothing about it, while the kernel's
    /// process table does.
    static func parent(of pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid,
              info.kp_eproc.e_ppid > 1 else { return nil }
        return info.kp_eproc.e_ppid
    }

    /// The identifier of a regular app's process; nil for anything else.
    static func regularApp(_ pid: Int32) -> String? {
        guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { return nil }
        return app.bundleIdentifier ?? ""
    }

    /// A tmux, zellij or Herdr server, which a cmux terminal's shell never runs under.
    static func isMultiplexerServer(_ pid: Int32) -> Bool {
        ClaudeHerdr.isOtherMultiplexer(pid: pid) || ClaudeHerdr.isServer(pid: pid)
    }

    /// The surface still runs the session: the cmux found above it is.
    static func holds(_ target: ClaudeCmuxSurface, pid: Int32) -> Bool {
        target.app > 1 && app(above: pid) == target.app
    }

    static func running(_ target: ClaudeCmuxSurface) -> NSRunningApplication? {
        guard let app = NSRunningApplication(processIdentifier: target.app), !app.isTerminated,
              isBundle(app.bundleIdentifier) else { return nil }
        return app
    }

    // MARK: The socket

    /// What a request came to.
    enum Answer {
        /// cmux did it; its `result`.
        case done([String: Any])
        /// cmux took the request and refused it: the surface is gone, say.
        case failed
        /// No socket, or one that turns the island away ("cmux processes
        /// only", a password), or no answer in time: AppleScript is tried.
        case closed
    }

    static func request(_ target: ClaudeCmuxSurface, _ method: String, _ params: [String: Any],
                        timeout: TimeInterval = 3) -> Answer {
        guard let socket = target.socket, ClaudeHerdr.ownSocket(socket),
              let body = try? JSONSerialization.data(withJSONObject: ["id": "openbar", "method": method, "params": params]),
              let line = ClaudeHerdr.exchange(socket, body + Data([0x0A]), timeout: timeout) else { return .closed }
        return answer(line)
    }

    /// An answer line: `{"ok":true,"result":{…}}`, `{"ok":false,"error":{…}}`,
    /// or a line of plain text (`ERROR: Access denied …`) when the socket
    /// doesn't take requests from the island.
    static func answer(_ line: Data) -> Answer {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let ok = object["ok"] as? Bool else { return .closed }
        guard ok else { return .failed }
        return .done(object["result"] as? [String: Any] ?? [:])
    }

    // MARK: Reply and keys

    static func send(_ steps: [ClaudeTypingStep], to target: ClaudeCmuxSurface, pid: Int32) -> ClaudeReplyFailure? {
        guard holds(target, pid: pid) else { return .unreachable }
        return play(steps, to: target)
    }

    /// Types the steps into the surface through the socket, or, when the
    /// socket turns the island away before anything is typed, through
    /// AppleScript (`script`).
    static func play(_ steps: [ClaudeTypingStep], to target: ClaudeCmuxSurface,
                     script: ([ClaudeTypingStep], ClaudeCmuxSurface) -> ClaudeReplyFailure? = sendWithScript) -> ClaudeReplyFailure? {
        var first = true
        for step in steps {
            let answer: Answer
            switch step {
            case .wait(let seconds):
                Thread.sleep(forTimeInterval: seconds)
                continue
            case .paste(let text):
                // Ghostty's paste: bracketed when the program asked for it,
                // so line breaks stay text. Nothing is pressed after it.
                answer = request(target, "terminal.paste", ["surface_id": target.surface, "text": text, "submit_key": "none"])
            case .enter:
                answer = request(target, "surface.send_key", ["surface_id": target.surface, "key": "enter"])
            case .interrupt:
                answer = request(target, "surface.send_key", ["surface_id": target.surface, "key": "ctrl+c"])
            case .keys(let keys):
                // As typed: the arrow's escape sequence, digits and letters.
                answer = request(target, "surface.send_text", ["surface_id": target.surface, "text": keys.map(\.bytes).joined()])
            }
            switch answer {
            case .done: first = false
            case .failed: return .unreachable
            // Turned away before anything was typed: AppleScript types it all.
            case .closed: return first ? script(steps, target) : .unreachable
            }
        }
        return nil
    }

    static func sendWithScript(_ steps: [ClaudeTypingStep], to target: ClaudeCmuxSurface) -> ClaudeReplyFailure? {
        guard AppleScriptRunner.consentToAutomate(bundleID: target.bundle) else { return .unreachable }
        let result = AppleScriptRunner.run(Scripts.type(steps, target: target))
        return result.ok && result.output == "sent" ? nil : .unreachable
    }

    // MARK: Open

    /// Brings cmux forward on the session's surface: its window, its
    /// workspace and its pane, and the surface selected among the pane's tabs.
    static func focus(_ target: ClaudeCmuxSurface, pid: Int32) -> Bool {
        guard holds(target, pid: pid), let app = running(target) else { return false }
        // cmux comes forward first: activated afterwards, it would bring back
        // the window that was in front. Openbar holds no activation to hand
        // over unless it takes it first.
        _ = DispatchQueue.main.sync {
            ActivationHandoff.yield(to: app)
            return app.activate(options: [])
        }
        // `surface.focus` selects the surface's workspace and pane, and makes
        // its window the key one when cmux has several. It never activates
        // cmux itself: cmux keeps socket commands from taking the focus.
        switch request(target, "surface.focus", ["surface_id": target.surface]) {
        case .done, .failed:
            return true
        case .closed:
            guard AppleScriptRunner.consentToAutomate(bundleID: target.bundle) else { return true }
            _ = AppleScriptRunner.run(Scripts.focus(target))
            return true
        }
    }

    // MARK: Which surface is in front (#210)

    /// Whether cmux shows the surface: it is the focused one of cmux's key
    /// window, or of cmux when no window is key. Asked once cmux is the app
    /// in front, with a window of it frontmost on screen; nil when cmux can't be
    /// asked (no socket and no Automation permission), which never puts a
    /// prompt in front of the person.
    static func shown(_ target: ClaudeCmuxSurface, timeout: TimeInterval = 1) -> Bool? {
        switch request(target, "system.identify", [:], timeout: timeout) {
        case .done(let result):
            guard let focused = result["focused"] as? [String: Any] else { return nil }
            guard (focused["surface_id"] as? String).flatMap(ClaudeCmuxSurface.uuid) == target.surface else { return false }
            guard case .done(let windows) = request(target, "window.list", [:], timeout: timeout) else { return nil }
            // cmux brought forward without a click can have no key window
            // (seen after unhiding it by script); its focus is then still the
            // one in front.
            guard let key = keyWindow(windows) else { return true }
            return key == focused["window_id"] as? String
        case .failed:
            return nil
        case .closed:
            guard AppleScriptRunner.consentToAutomate(bundleID: target.bundle, ask: false) else { return nil }
            let result = AppleScriptRunner.run(Scripts.front(target, timeout: timeout))
            guard result.ok, let front = ClaudeCmuxSurface.uuid(result.output.trimmingCharacters(in: .whitespacesAndNewlines))
            else { return nil }
            return front == target.surface
        }
    }

    /// The key window of a `window.list` answer.
    static func keyWindow(_ result: [String: Any]) -> String? {
        let windows = result["windows"] as? [[String: Any]] ?? []
        return windows.first { $0["key"] as? Bool == true }?["id"] as? String
    }

    // MARK: AppleScript

    /// cmux's AppleScript dictionary is Ghostty's: windows, tabs (cmux's
    /// workspaces) and terminals, whose ids are the surface ids.
    enum Scripts {
        static func focus(_ target: ClaudeCmuxSurface) -> String {
            """
            tell application id \(AppleScriptRunner.literal(target.bundle))
                focus terminal id \(AppleScriptRunner.literal(target.surface))
            end tell
            return "found"
            """
        }

        /// `input text` is Ghostty's paste, bracketed when the program asks
        /// for it; Ghostty's `text:` action types bytes as keys.
        static func type(_ steps: [ClaudeTypingStep], target: ClaudeCmuxSurface) -> String {
            let lines = steps.map { step -> String in
                switch step {
                case .paste(let text): "input text \(AppleScriptRunner.literal(text)) to theTerminal"
                case .wait(let seconds): "delay \(seconds)"
                case .enter: "perform action \(AppleScriptRunner.literal(action("\r"))) on theTerminal"
                case .interrupt: "perform action \(AppleScriptRunner.literal(action("\u{3}"))) on theTerminal"
                case .keys(let keys): "perform action \(AppleScriptRunner.literal(action(keys.map(\.bytes).joined()))) on theTerminal"
                }
            }
            return """
            tell application id \(AppleScriptRunner.literal(target.bundle))
                set theTerminal to terminal id \(AppleScriptRunner.literal(target.surface))
                \(lines.joined(separator: "\n    "))
            end tell
            return "sent"
            """
        }

        /// The surface cmux's front window has focused.
        static func front(_ target: ClaudeCmuxSurface, timeout: TimeInterval) -> String {
            """
            with timeout of \(max(1, Int(timeout.rounded(.up)))) seconds
            tell application id \(AppleScriptRunner.literal(target.bundle)) to return id of focused terminal of selected tab of front window
            end timeout
            """
        }

        /// Ghostty's `text:` action for these bytes: its string escapes
        /// (`\r`, `\x1b`), and a backslash doubled.
        static func action(_ bytes: String) -> String {
            var text = "text:"
            for scalar in bytes.unicodeScalars {
                switch scalar {
                case "\\": text += "\\\\"
                case " "..."~": text.unicodeScalars.append(scalar)
                default:
                    guard scalar.value < 0x80 else { text.unicodeScalars.append(scalar); continue }
                    text += String(format: "\\x%02x", scalar.value)
                }
            }
            return text
        }
    }
}
