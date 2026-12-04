// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import AppKit
import ApplicationServices
import Darwin
import Foundation

/// A Warp pane a session runs in (#325). Warp names every pane in the
/// environment of what it starts there: `WARP_FOCUS_URL`
/// (`warp://session/<id>`), which brings that pane's window forward with the
/// tab selected and the pane focused, and `WARP_TERMINAL_SESSION_UUID`, the
/// same id. Warp 2026.05 and later set them; an older Warp is only an app.
struct ClaudeWarpPane: Equatable {
    /// The link that focuses the pane, in the scheme of the Warp it runs in
    /// (`warp`, `warppreview` …).
    let focus: URL
    /// The terminal device the session runs on, where the title mark goes.
    let tty: String
    /// The Warp app: Stable, Preview or another channel.
    let bundle: String

    init?(environment: [String: String], tty: String?, bundle: String) {
        guard let tty, tty.hasPrefix("/dev/"), ClaudeWarp.isWarp(bundle),
              let focus = ClaudeWarp.focusURL(environment[ClaudeWarp.focusVariable],
                                              session: environment[ClaudeWarp.sessionVariable]) else { return nil }
        self.focus = focus
        self.tty = tty
        self.bundle = bundle
    }
}

/// How sure the island is that a Warp window shows the session's pane.
enum ClaudeWarpMatch: Equatable {
    /// No window bears the mark: the pane isn't the one in front of any.
    case none
    /// The focused window bears it and no other does.
    case focused
    /// Another window bears it, not the focused one.
    case elsewhere
    /// More than one window bears it, so which one shows the session is a guess.
    case several
}

/// Reaches a session in Warp (#325). Warp has no scripting that types into a
/// tab, and Accessibility shows its windows (titled after their focused
/// pane) but no tabs. So Open opens the pane's own focus link, which makes
/// Warp bring that window forward, select the tab and focus the pane. A reply
/// does the same, then checks that the session's pane really is the one with
/// the keyboard: the island writes a one-off mark into the title through the
/// session's terminal device (saving Warp's title on its title stack first),
/// and exactly one Warp window, the focused one of the app in front, must
/// bear it before every step. Then a paste (⌘V sent to Warp's process only)
/// and Return; the clipboard, the title and the app that was in front come
/// back. Whatever is not sure types nothing, and the reply says why.
enum ClaudeWarp {
    static let focusVariable = "WARP_FOCUS_URL"
    static let sessionVariable = "WARP_TERMINAL_SESSION_UUID"
    /// The name the island says Warp by.
    static let name = "Warp"

    /// Warp's app for any of its channels (`dev.warp.Warp-Stable`, `-Preview` …).
    static func isWarp(_ bundle: String) -> Bool { bundle.hasPrefix("dev.warp.Warp") }

    /// The pane's focus link, when it is one: `warp…://session/<32 hex digits>`,
    /// nothing more, and the same id as `WARP_TERMINAL_SESSION_UUID` when that
    /// is there too.
    static func focusURL(_ value: String?, session: String?) -> URL? {
        guard let value, value.count < 128, let components = URLComponents(string: value),
              let scheme = components.scheme, scheme.hasPrefix("warp"), scheme.count <= 16,
              scheme.allSatisfy({ $0.isASCII && $0.isLowercase }),
              components.host == "session", components.user == nil, components.password == nil,
              components.port == nil, components.query == nil, components.fragment == nil else { return nil }
        let id = String(components.path.dropFirst())
        guard components.path.hasPrefix("/"), id.count == 32,
              id.allSatisfy({ $0.isASCII && $0.isHexDigit && !$0.isUppercase }) else { return nil }
        if let session, !session.isEmpty, session.lowercased() != id { return nil }
        return URL(string: value)
    }

    // MARK: Which process is Warp

    /// Warp's app process, when it is the nearest app above the session: an
    /// editor started from a Warp tab keeps the tab's variables but is the
    /// nearer app, so its terminals aren't Warp's.
    static func app(above pid: Int32,
                    parent: (Int32) -> Int32? = AgentHookProcess.parent(of:),
                    app: (Int32) -> (bundle: String, regular: Bool)? = runningApp) -> Int32? {
        var current = pid
        for _ in 0..<16 {
            guard let next = parent(current), next > 1 else { return nil }
            if let found = app(next), found.regular { return isWarp(found.bundle) ? next : nil }
            current = next
        }
        return nil
    }

    private static func runningApp(_ pid: Int32) -> (bundle: String, regular: Bool)? {
        guard let app = NSRunningApplication(processIdentifier: pid), let bundle = app.bundleIdentifier else { return nil }
        return (bundle, app.activationPolicy == .regular)
    }

    /// Whether the session is what its tab runs in front: a session that was
    /// suspended, with another program (another agent) started in the same
    /// tab, would get the keys meant for it. Nil when that can't be read.
    static func inForeground(pid: Int32) -> Bool? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        var process = kinfo_proc()
        var length = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &process, &length, nil, 0) == 0, length > 0 else { return nil }
        return inForeground(group: Int32(bitPattern: info.pbi_pgid), terminalGroup: process.kp_eproc.e_tpgid)
    }

    /// Nil when either group is unknown.
    static func inForeground(group: Int32, terminalGroup: Int32) -> Bool? {
        guard group > 0, terminalGroup > 0 else { return nil }
        return group == terminalGroup
    }

    // MARK: The window bearing the mark

    /// Where the mark is among Warp's windows, `focused` being the index of
    /// the focused one.
    static func match(_ mark: String, titles: [String], focused: Int?) -> ClaudeWarpMatch {
        let bearing = titles.indices.filter { titles[$0] == mark }
        switch bearing.count {
        case 0: return .none
        case 1: return bearing[0] == focused ? .focused : .elsewhere
        default: return .several
        }
    }

    /// Warp's windows now: their titles and which one is focused.
    private static func match(_ mark: String, app: Int32) -> ClaudeWarpMatch {
        let element = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(element, 0.5)
        let windows = ClaudeAlacritty.windows(of: element)
        let focused = ClaudeAlacritty.focusedWindow(of: app).flatMap { focused in windows.firstIndex { CFEqual($0, focused) } }
        return match(mark, titles: windows.map(ClaudeAlacritty.title), focused: focused)
    }

    /// Warp is the app in front and its focused window, alone, bears the mark.
    static func hasKeyboard(_ mark: String, app: Int32) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == app && match(mark, app: app) == .focused
    }

    /// Waits for the mark to settle: the focused window bearing it, and still
    /// alone a moment later, so a second window titled alike is caught before
    /// anything is typed. Several at any point is final.
    static func settle(_ mark: String, app: Int32, timeout: TimeInterval = 1, steady: TimeInterval = 0.15,
                       retitle: () -> Void = {}) -> ClaudeWarpMatch {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let now = match(mark, app: app)
            if now == .several { return .several }
            if now == .focused, NSWorkspace.shared.frontmostApplication?.processIdentifier == app {
                guard steady > 0 else { return .focused }
                usleep(useconds_t(steady * 1_000_000))
                var again = match(mark, app: app)
                // The session may have titled its tab meanwhile (Claude Code
                // does every second while it works): the mark goes back once.
                if again == .none {
                    retitle()
                    again = settle(mark, app: app, timeout: 0.3, steady: 0)
                }
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app else { return .none }
                return again
            }
            guard Date() < deadline else { return now == .focused ? .elsewhere : now }
            usleep(20_000)
        }
    }

    /// The Warp app the session runs in.
    static func runningApp(for pane: ClaudeWarpPane, pid: Int32) -> NSRunningApplication? {
        if let app = app(above: pid).flatMap(NSRunningApplication.init(processIdentifier:)) { return app }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: pane.bundle)
        return running.count == 1 ? running[0] : nil
    }

    // MARK: Which tab is in front (#210)

    /// Whether the session's pane is the one in front: Warp in front and its
    /// focused window bearing the session's mark. Nil when that can't be told.
    static func shown(_ pane: ClaudeWarpPane, pid: Int32) -> Bool? {
        guard AXIsProcessTrusted(), let app = runningApp(for: pane, pid: pid) else { return nil }
        guard ClaudeTerminalFocus.inFront(app.bundleIdentifier ?? pane.bundle) else { return false }
        // A reply marking a title now must keep its mark: can't tell then.
        guard marking.try() else { return nil }
        defer { marking.unlock() }
        let mark = ClaudeAlacritty.newMark()
        guard ClaudeAlacritty.write(ClaudeAlacritty.markSequence(mark), tty: pane.tty) else { return nil }
        defer { _ = ClaudeAlacritty.write(ClaudeAlacritty.restoreSequence, tty: pane.tty) }
        switch settle(mark, app: app.processIdentifier, timeout: 0.5, steady: 0) {
        case .focused: return true
        case .none, .elsewhere: return false
        case .several: return nil
        }
    }

    /// Shows the mark again without saving the title once more: the session
    /// may have retitled its tab since (Claude Code does every second while it
    /// works), which says nothing about which tab is in front.
    static func retitleSequence(_ mark: String) -> String { "\u{1B}]2;\(mark)\u{07}" }

    /// Before a step: the mark shows again on the focused window, and on it
    /// alone, within a moment; `.focused` when it does.
    static func remarked(_ mark: String, tty: String, app: Int32) -> ClaudeWarpMatch {
        guard ClaudeAlacritty.write(retitleSequence(mark), tty: tty) else { return .none }
        return settle(mark, app: app, timeout: 0.3, steady: 0)
    }

    /// One mark in a Warp title at a time: a look for #210 during a reply
    /// would put its own mark over the reply's, and the reply would stop.
    static let marking = NSLock()

    // MARK: Reply

    /// Whether a reply is being typed into Warp now. Warp comes to the front
    /// on the way, and the island stays open meanwhile, so it can say why when
    /// nothing was typed; a moment after the reply the app that was in front
    /// is back, and the island goes by its usual rules again.
    static var replying: Bool {
        replyingLock.lock()
        defer { replyingLock.unlock() }
        return replyingCount > 0
    }

    private static let replyingLock = NSLock()
    private static var replyingCount = 0

    static func beginReply() {
        replyingLock.lock()
        replyingCount += 1
        replyingLock.unlock()
    }

    /// Ends a moment later: the app that was in front comes back after the
    /// reply, and its activation reaches the island after that.
    static func endReply(after delay: TimeInterval = 0.8) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            replyingLock.lock()
            replyingCount = max(0, replyingCount - 1)
            replyingLock.unlock()
        }
    }

    static func doubt(_ reason: ClaudeTabDoubt.Reason) -> ClaudeReplyFailure {
        .unsure(ClaudeTabDoubt(reason: reason, terminal: name))
    }
}

/// Why a reply typed nothing into a terminal whose tab the island has to
/// find for itself (Warp, #325), and that terminal's name.
struct ClaudeTabDoubt: Equatable {
    enum Reason: Equatable {
        /// The session's tab couldn't be shown to be the one in front: the
        /// terminal didn't bring it forward, or its title doesn't show the mark.
        case notShown
        /// More than one of its windows matched the session.
        case several
        /// Another program is in front of the session in its tab.
        case taken
    }

    let reason: Reason
    let terminal: String
}
