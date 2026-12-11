// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

#if OPENBAR_DEVELOPMENT
import AppKit
import SwiftUI

/// `--paste-probe [--compact]` puts a session's reply box (the enlarged
/// page's, or the small page's with `--compact`) in the island's own kind of
/// panel, keyed while another app stays in front, and presses the editing
/// shortcuts on it through the system, as a person or a dictation app does
/// (#442). It prints what reached the box and quits, putting back the
/// clipboard's formats that could be read. It stops as soon as a key misses
/// the panel. Run the executable from a terminal: the keys go to the
/// panel only while it holds the keyboard, which is checked first.
enum NotchReplyPasteProbe {
    static func isRequested(by arguments: [String]) -> Bool { arguments.contains("--paste-probe") }

    static func runAndExit() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        MainActor.assumeIsolated { Runner.shared.start() }
        NSApp.run()
    }

    /// As the island's own host: the first click reaches the view.
    final class FirstMouseHost: NSHostingView<AnyView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    @MainActor final class Runner {
        static let shared = Runner()
        var panel: NotchPanel!
        var failures: [String] = []
        var saved: [[(NSPasteboard.PasteboardType, Data)]] = []
        var keyDowns: [String] = []
        let compact = CommandLine.arguments.contains("--compact")

        func start() {
            saveClipboard()
            installEditMenu()
            let session = ClaudeSession(
                id: "paste-probe", pid: 0, cwd: "/tmp", project: "probe", name: "probe", branch: nil,
                model: "claude-opus-5-5", host: .terminal(tty: "/dev/ttys001"), phase: .finished,
                phaseSince: Date(), turnStarted: nil, waitingFor: nil, currentTool: nil, permission: nil,
                timeline: [], subagents: [], tasks: nil, tokens: AgentTokens(input: 0, output: 0), cost: 0,
                title: nil, lastText: nil, hooked: true)
            let text = FeatureStrings.notchClaudeSessions(.enUS)
            let box: AnyView = compact
                ? AnyView(NotchClaudeSessionReplyField(session: session, text: text))
                : AnyView(NotchClaudeSessionComposer(session: session, text: text, size: 14))
            let root = AnyView(box.padding(14).frame(width: 560).background(Color.black).environment(\.colorScheme, .dark))
            let host = FirstMouseHost(rootView: root)
            host.frame = CGRect(x: 0, y: 0, width: 560, height: 200)
            let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            panel = NotchPanel(contentRect: CGRect(x: screen.midX - 280, y: screen.maxY - 260, width: 560, height: 200),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = NotchPanel.normalLevel
            panel.collectionBehavior = NotchPanel.overlayCollectionBehavior
            panel.hidesOnDeactivate = false
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.contentView = host
            panel.acceptsKeyFocus = true
            panel.orderFrontRegardless()
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.keyDowns.append(event.charactersIgnoringModifiers ?? "?")
                return event
            }
            after(0.6) { self.focus() }
        }

        func after(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(work) }
        }

        var editor: NSTextView? { find(NSTextView.self, in: panel.contentView) }

        func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
            guard let view else { return nil }
            if let match = view as? T { return match }
            for sub in view.subviews { if let match = find(type, in: sub) { return match } }
            return nil
        }

        func focus() {
            panel.makeKey()
            if compact, let field = find(NSTextField.self, in: panel.contentView) { panel.makeFirstResponder(field) }
            else if let editor { panel.makeFirstResponder(editor) }
            print("probe: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "nothing") in front, panel key \(panel.isKeyWindow), "
                  + "typing into \(panel.firstResponder.map { String(describing: type(of: $0)) } ?? "nothing")")
            run(steps: steps, index: 0)
        }

        var value: String { ClaudeSessionService.shared.drafts["paste-probe"] ?? "" }

        struct Step {
            let name: String
            let prepare: @MainActor (Runner) -> Void
            let key: CGKeyCode
            let flags: CGEventFlags
            let check: @MainActor (Runner) -> String?
        }

        var steps: [Step] {
            [
                Step(name: "type q", prepare: { _ in }, key: 12, flags: []) {
                    $0.value == "q" ? nil : "box holds \"\($0.value)\""
                },
                Step(name: "⌘A after typing", prepare: { _ in }, key: 0, flags: .maskCommand) {
                    $0.editor?.selectedRange() == NSRange(location: 0, length: 1) ? nil
                        : "selection \(String(describing: $0.editor?.selectedRange()))"
                },
                Step(name: "⌘V text", prepare: { _ in Runner.setClipboard(text: "hello 442") }, key: 9, flags: .maskCommand) {
                    $0.value == "hello 442" ? nil : "box holds \"\($0.value)\""
                },
                Step(name: "⌘A", prepare: { _ in }, key: 0, flags: .maskCommand) {
                    $0.editor?.selectedRange() == NSRange(location: 0, length: ($0.value as NSString).length) ? nil
                        : "selection \(String(describing: $0.editor?.selectedRange()))"
                },
                Step(name: "⌘C", prepare: { _ in Runner.setClipboard(text: "other") }, key: 8, flags: .maskCommand) { _ in
                    NSPasteboard.general.string(forType: .string) == "hello 442" ? nil
                        : "clipboard holds \"\(NSPasteboard.general.string(forType: .string) ?? "")\""
                },
                Step(name: "⌘X", prepare: { _ in Runner.setClipboard(text: "other") }, key: 7, flags: .maskCommand) {
                    $0.value.isEmpty && NSPasteboard.general.string(forType: .string) == "hello 442" ? nil
                        : "box holds \"\($0.value)\", clipboard \"\(NSPasteboard.general.string(forType: .string) ?? "")\""
                },
                Step(name: "⌘Z", prepare: { _ in }, key: 6, flags: .maskCommand) {
                    $0.value == "hello 442" ? nil : "box holds \"\($0.value)\""
                },
                // Undo leaves the words it brought back selected: the paste replaces them.
                Step(name: "⌘V rich text", prepare: { _ in Runner.setClipboardRich() }, key: 9, flags: .maskCommand) {
                    $0.value == " rich 442" ? nil : "box holds \"\($0.value)\""
                },
                Step(name: "⌘V image", prepare: { _ in Runner.setClipboardImage() }, key: 9, flags: .maskCommand) {
                    ClaudeSessionService.shared.attachments["paste-probe"]?.count != 1 ? "no image attached"
                        : $0.value != " rich 442" ? "box holds \"\($0.value)\"" : nil
                },
            ]
        }

        var flagsSeen = false

        /// Shift alone, harmless anywhere: unless it reaches this panel, the
        /// keys would land in the app in front, so the probe stops.
        func checkKeyboard(then work: @escaping @MainActor () -> Void) {
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                if event.window === self?.panel { self?.flagsSeen = true }
                return event
            }
            for flags in [CGEventFlags.maskShift, []] {
                let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: 56,
                                    keyDown: !flags.isEmpty)
                event?.type = .flagsChanged
                event?.flags = flags
                event?.post(tap: .cghidEventTap)
            }
            after(0.4) {
                guard self.flagsSeen else {
                    print("probe: the keyboard does not reach the panel, stopping before any key")
                    self.failures.append("no keyboard")
                    return self.finish()
                }
                work()
            }
        }

        func run(steps: [Step], index: Int) {
            guard index < steps.count else { return finish() }
            if index == 0, !flagsSeen { return checkKeyboard { self.run(steps: steps, index: 0) } }
            let step = steps[index]
            step.prepare(self)
            keyDowns = []
            after(0.2) {
                Runner.press(step.key, flags: step.flags)
                self.after(0.5) {
                    // A key that missed the panel went to the app in front:
                    // stop before pressing any more.
                    guard self.keyDowns.count == 1, self.panel.isKeyWindow else {
                        print("probe: \(step.name): the key did not reach the panel, stopping")
                        self.failures.append("\(step.name): keyboard lost")
                        return self.finish()
                    }
                    let problem = step.check(self)
                    print("probe: \(step.name): \(problem.map { "FAIL, \($0)" } ?? "ok") (keyDowns seen: \(self.keyDowns))")
                    if let problem { self.failures.append("\(step.name): \(problem)") }
                    self.run(steps: steps, index: index + 1)
                }
            }
        }

        func finish() {
            restoreClipboard()
            ClaudeSessionService.shared.attachments["paste-probe"]?.forEach { try? FileManager.default.removeItem(at: $0) }
            panel.orderOut(nil)
            print(failures.isEmpty ? "paste probe: ok" : "paste probe: \(failures.count) failed")
            exit(failures.isEmpty ? 0 : 1)
        }

        static func press(_ key: CGKeyCode, flags: CGEventFlags) {
            let source = CGEventSource(stateID: .hidSystemState)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
                event?.flags = flags
                event?.post(tap: .cghidEventTap)
            }
        }

        /// Clipboard managers, Openbar's history among them, leave these out.
        static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

        static func setClipboard(text: String) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            NSPasteboard.general.setData(Data(), forType: transient)
        }

        /// As a browser or terminal copies: rich text beside the plain words.
        static func setClipboardRich() {
            let rich = NSAttributedString(string: " rich 442", attributes: [.font: NSFont.boldSystemFont(ofSize: 13)])
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([rich])
            NSPasteboard.general.setData(Data(), forType: transient)
        }

        static func setClipboardImage() {
            let image = NSImage(size: CGSize(width: 8, height: 8), flipped: false) { rect in
                NSColor.systemOrange.setFill(); rect.fill(); return true
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([image])
            NSPasteboard.general.setData(Data(), forType: transient)
        }

        func saveClipboard() {
            saved = (NSPasteboard.general.pasteboardItems ?? []).map { item in
                item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
            }
        }

        func restoreClipboard() {
            NSPasteboard.general.clearContents()
            let items = saved.map { contents -> NSPasteboardItem in
                let item = NSPasteboardItem()
                for (type, data) in contents { item.setData(data, forType: type) }
                return item
            }
            if !items.isEmpty { NSPasteboard.general.writeObjects(items) }
        }

        /// The Edit menu the app installs, so the probe meets the same menu.
        func installEditMenu() {
            let main = NSMenu()
            main.addItem(NSMenuItem())
            let editItem = NSMenuItem()
            main.addItem(editItem)
            let edit = NSMenu(title: "Edit")
            editItem.submenu = edit
            edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
            edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
            edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
            edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
            edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
            NSApp.mainMenu = main
        }
    }
}
#endif
