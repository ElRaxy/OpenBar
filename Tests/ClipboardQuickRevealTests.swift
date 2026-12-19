// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

enum ClipboardQuickRevealContract {
    typealias Layout = ClipboardHistoryLayout

    final class History: ObservableObject {
        let pinnedEntries = (1...2).map { ClipboardHistoryEntry(text: "pinned-\($0)", pinnedAt: Date()) }
        let recentEntries = (1...40).map { ClipboardHistoryEntry(text: "recent-\($0)") }
        var entries: [ClipboardHistoryEntry] { pinnedEntries + recentEntries }
        var selectedQuickEntryID: UUID?
        @Published var quickSelectionID = 0
        @Published var quickSelectionIsVisible = true
        @Published var quickQuery = ""
        @Published var quickPreviewPresented = false
        @Published var quickWindowPresentationID = UUID()
    }

    struct QuickEntryView { static let cardSize = CGSize(width: 184, height: 210) }
    struct ScrollBounceDisabler: View { var body: some View { Color.clear } }

    struct Marker: NSViewRepresentable {
        let id: UUID
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            view.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
            return view
        }
        func updateNSView(_ nsView: NSView, context: Context) {}
    }

    static func run(_ suite: TestSuite) { MainActor.assumeIsolated { runOnMain(suite) } }
    @MainActor private static func runOnMain(_ suite: TestSuite) {
        _ = NSApplication.shared
        let previousPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        defer { NSApp.setActivationPolicy(previousPolicy) }

        let history = History()
        let first = history.pinnedEntries[0]
        let last = history.recentEntries[39]
        for layout in [Layout.list, .cards] {
            let size = layout == .list ? CGSize(width: 360, height: 300) : CGSize(width: 420, height: 240)
            let hosting = NSHostingView(rootView: Panel(history: history, layout: layout)
                .frame(width: size.width, height: size.height))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = hosting
            defer { window.close() }

            func settle(until condition: () -> Bool) {
                var drained = false
                DispatchQueue.main.async { DispatchQueue.main.async { drained = true } }
                let deadline = Date().addingTimeInterval(0.5)
                repeat {
                    hosting.layoutSubtreeIfNeeded()
                    if drained && condition() { return }
                    RunLoop.current.run(until: min(deadline, Date().addingTimeInterval(0.012)))
                } while Date() < deadline
                hosting.layoutSubtreeIfNeeded()
            }
            func inspect(_ entry: ClipboardHistoryEntry) -> (frame: CGRect?, visible: Bool) {
                guard let scroll = SwitcherScrollContract.scrollView(in: hosting),
                      let frame = SnippetLibraryRevealContract.frame(of: entry.id.uuidString, in: scroll) else { return (nil, false) }
                let clip = scroll.contentView
                let rect = clip.convert(frame, from: scroll)
                // The list has to overflow its viewport, or every entry would be in view without a scroll.
                let document = scroll.documentView?.bounds.size ?? .zero
                let overflows = layout == .list ? document.height > clip.bounds.height + 1
                    : document.width > clip.bounds.width + 1
                return (rect, overflows && !rect.isEmpty && clip.bounds.insetBy(dx: -0.5, dy: -0.5).contains(rect))
            }
            func expectVisible(_ entry: ClipboardHistoryEntry, after action: String) {
                settle { inspect(entry).visible }
                let seen = inspect(entry)
                suite.expect(seen.visible && !window.isVisible,
                             "Clipboard \(layout.rawValue) \(action): \(entry.text) at \(String(describing: seen.frame)) must fit in the hidden viewport")
            }
            settle { inspect(first).visible }
            let selections = layout == .list ? [last, first, history.recentEntries[20], last] : [last, first, last]
            for entry in selections {
                history.selectedQuickEntryID = entry.id
                history.quickSelectionID += 1
                expectVisible(entry, after: "selection")
            }
            history.quickWindowPresentationID = UUID()
            expectVisible(first, after: "reopen")
        }
    }
}
