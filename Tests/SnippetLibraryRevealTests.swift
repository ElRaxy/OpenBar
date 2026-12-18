// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

enum SnippetLibraryRevealContract {
    struct Snippet: Identifiable { let id: String }
    struct Section {
        let folder: String
        let snippets: [Snippet]
    }
    final class Library: ObservableObject {
        let sections = (0..<3).map { folder in
            Section(folder: "folder-\(folder)", snippets: (0..<20).map { Snippet(id: "snippet-\(folder)-\($0)") })
        }
        @Published var selectedID: String?
    }
    /// A plain view under each row, so the test reads where the lazy stack really put it.
    struct Marker: NSViewRepresentable {
        let id: String
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            view.identifier = NSUserInterfaceItemIdentifier(id)
            return view
        }
        func updateNSView(_ nsView: NSView, context: Context) {}
    }
    static func frame(of id: String, in scroll: NSScrollView) -> CGRect? {
        func find(_ view: NSView) -> NSView? {
            view.identifier?.rawValue == id ? view : view.subviews.lazy.compactMap(find).first
        }
        return find(scroll).map { $0.convert($0.bounds, to: scroll) }
    }
    static func run(_ suite: TestSuite) { MainActor.assumeIsolated { runOnMain(suite) } }
    @MainActor private static func runOnMain(_ suite: TestSuite) {
        _ = NSApplication.shared
        let previousPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        defer { NSApp.setActivationPolicy(previousPolicy) }
        let library = Library()
        let hosting = NSHostingView(rootView: List(library: library))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 460, height: 400),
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
        let scroll = { SwitcherScrollContract.scrollView(in: hosting) }
        settle { scroll() != nil }
        for (folder, row) in [(2, 19), (0, 0), (1, 10)] {
            let id = library.sections[folder].snippets[row].id
            library.selectedID = id
            func shown() -> CGRect? {
                guard let scroll = scroll(), let row = frame(of: id, in: scroll) else { return nil }
                return abs(scroll.bounds.height - 330) <= 0.5
                    && row.minY >= -0.5 && row.maxY <= scroll.bounds.height + 0.5 ? row : nil
            }
            settle { shown() != nil }
            let seen = scroll().flatMap { frame(of: id, in: $0) }
            suite.expect(shown() != nil && !window.isVisible,
                         "Snippet \(id) at \(seen.map { "\($0.minY)...\($0.maxY)" } ?? "not drawn") must sit in the hidden 330 pt list")
        }
    }
}
