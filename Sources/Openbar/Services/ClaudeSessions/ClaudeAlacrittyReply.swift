// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import AppKit
import ApplicationServices
import Foundation

/// A reply typed into an Alacritty window on the Mac (#326): see `ClaudeAlacritty`.
extension ClaudeAlacritty {
    /// Brings the window forward and waits until it has the keyboard.
    static func bringForward(_ window: AXUIElement, app: Int32) -> Bool {
        guard let running = NSRunningApplication(processIdentifier: app) else { return false }
        if hasKeyboard(window, app: app) { return true }
        let element = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(element, 0.5)
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(element, kAXFocusedWindowAttribute as CFString, window)
        // Openbar holds no activation to hand over unless it takes it first.
        _ = DispatchQueue.main.sync {
            ActivationHandoff.yield(to: running)
            return running.activate(options: [])
        }
        let deadline = Date().addingTimeInterval(1)
        while !hasKeyboard(window, app: app) {
            guard Date() < deadline else { return false }
            usleep(20_000)
        }
        return true
    }

    /// Raises the session's own window; false when it can't be told apart.
    static func focus(pid: Int32, tty: String) -> Bool {
        guard let app = app(above: pid), let window = window(tty: tty, app: app) else { return false }
        return bringForward(window, app: app)
    }

    /// Types the steps into the session's window, then puts the clipboard
    /// and the app that was in front back.
    /// One reply or key at a time: two at once would take the keyboard from
    /// each other, and a paste could land in the other's window. Replies to
    /// Warp take the same turn (#325).
    static let typing = NSLock()

    static func send(_ steps: [ClaudeTypingStep], pid: Int32, tty: String) -> ClaudeReplyFailure? {
        typing.lock()
        defer { typing.unlock() }
        guard let app = app(above: pid), let window = window(tty: tty, app: app) else { return .unreachable }
        let previous = NSWorkspace.shared.frontmostApplication
        // A clipboard that can't be read whole is not pasted through: it couldn't be put back.
        guard let saved = Clipboard.save() else { return .unreachable }
        guard bringForward(window, app: app) else { return .unreachable }
        let result = play(steps, typist: Keyboard(app: app, window: window))
        Clipboard.restore(saved)
        if let previous, previous.processIdentifier != app, !previous.isTerminated {
            _ = DispatchQueue.main.sync {
                ActivationHandoff.yield(to: previous)
                return previous.activate(options: [])
            }
        }
        return result ? nil : .unreachable
    }

    /// Keys sent to the terminal's process only, so none reaches another app.
    /// `inFront` says whether the session's window still has the keyboard;
    /// Warp checks its own way (#325).
    struct Keyboard: ClaudeAlacrittyTypist {
        let app: Int32
        let check: () -> Bool

        init(app: Int32, window: AXUIElement) {
            self.app = app
            self.check = { ClaudeAlacritty.hasKeyboard(window, app: app) }
        }

        init(app: Int32, inFront: @escaping () -> Bool) {
            self.app = app
            self.check = inFront
        }

        func paste(_ text: String) -> Bool {
            guard Clipboard.write(text) else { return false }
            usleep(40_000)
            guard post(9, flags: .maskCommand) else { return false } // V
            // Alacritty reads the clipboard when it takes the key.
            usleep(250_000)
            return true
        }

        func press(_ key: Key) -> Bool {
            switch key {
            case .enter: return post(36)
            case .interrupt: return post(8, flags: .maskControl) // C
            case .clearRow: return post(32, flags: .maskControl) // U
            case .down: return post(125)
            case .space: return post(49)
            case .escape: return post(53)
            case .tab: return post(48)
            case .text(let text): return post(0, text: text)
            }
        }

        func wait(_ seconds: Double) { usleep(useconds_t(max(0, seconds) * 1_000_000)) }

        func inFront() -> Bool { check() }

        private func post(_ code: CGKeyCode, flags: CGEventFlags = [], text: String? = nil) -> Bool {
            let source = CGEventSource(stateID: .privateState)
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return false }
                event.flags = flags
                if let text {
                    let units = Array(text.utf16)
                    event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                }
                event.postToPid(app)
                usleep(10_000)
            }
            return true
        }
    }


    enum Clipboard {
        /// What the clipboard held, every type of every item; empty when it
        /// held nothing. Nil when some of it couldn't be read, and then
        /// nothing is pasted through it.
        static func save() -> [[NSPasteboard.PasteboardType: Data]]? {
            onPasteboard { pasteboard in
                var items: [[NSPasteboard.PasteboardType: Data]] = []
                for item in pasteboard.pasteboardItems ?? [] {
                    var copy: [NSPasteboard.PasteboardType: Data] = [:]
                    for type in item.types {
                        guard let data = item.data(forType: type) else { return nil }
                        copy[type] = data
                    }
                    items.append(copy)
                }
                return items
            } ?? nil
        }

        static func restore(_ items: [[NSPasteboard.PasteboardType: Data]]) {
            _ = onPasteboard { pasteboard -> Bool in
                pasteboard.clearContents()
                let objects = items.map { item -> NSPasteboardItem in
                    let copy = NSPasteboardItem()
                    for (type, data) in item { copy.setData(data, forType: type) }
                    return copy
                }
                if !objects.isEmpty { pasteboard.writeObjects(objects) }
                ignore(pasteboard.changeCount)
                return true
            }
        }

        /// Puts the text on the clipboard, marked as passing through so
        /// clipboard managers (the island's own history too) leave it out.
        static func write(_ text: String) -> Bool {
            onPasteboard { pasteboard -> Bool in
                pasteboard.clearContents()
                let item = NSPasteboardItem()
                item.setString(text, forType: .string)
                item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
                let written = pasteboard.writeObjects([item])
                ignore(pasteboard.changeCount)
                return written
            } ?? false
        }

        private static func ignore(_ changeCount: Int) {
            DispatchQueue.main.async { ClipboardHistoryService.shared.ignoreNextChange(upTo: changeCount) }
        }

        /// Runs on the one lane every pasteboard access takes; never on the
        /// main thread, which must not wait on it.
        private static func onPasteboard<T>(_ work: @escaping (NSPasteboard) -> T) -> T? {
            guard !Thread.isMainThread else { return nil }
            let done = DispatchSemaphore(value: 0)
            var result: T?
            GeneralPasteboardAccess.shared.async {
                result = work(NSPasteboard.general)
                done.signal()
            }
            return done.wait(timeout: .now() + 2) == .success ? result : nil
        }
    }
}
