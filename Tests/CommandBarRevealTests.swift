// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

enum CommandBarRevealContract {
    struct Entry { let id: String }
    final class Service: ObservableObject {
        let rows = (0..<60).map { Entry(id: "result-\($0)") }
        @Published var selectedIndex = 0
        let sectionTitles: [Int: String] = [:]
        let isShowingSuggestions = false
        let activeCategory: CommandBarSource? = nil
        var query = ""
    }

    static func run(_ suite: TestSuite) {
        MainActor.assumeIsolated { runOnMain(suite) }
    }

    @MainActor private static func runOnMain(_ suite: TestSuite) {
        _ = NSApplication.shared
        let previousPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        defer { NSApp.setActivationPolicy(previousPolicy) }

        let service = Service()
        let hosting = NSHostingView(rootView: List(service: service))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 520),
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

        func clipBounds() -> CGRect {
            guard let scroll = SwitcherScrollContract.scrollView(in: hosting),
                  let document = scroll.documentView else { return .zero }
            let clip = scroll.documentVisibleRect
            let top = document.isFlipped ? clip.minY - document.bounds.minY : document.bounds.maxY - clip.maxY
            return CGRect(x: 0, y: top, width: clip.width, height: clip.height)
        }

        settle { !clipBounds().isEmpty }
        for index in [59, 0, 30] {
            service.selectedIndex = index
            // Where the row really is, read from a marker under it.
            func row() -> CGRect? {
                guard let scroll = SwitcherScrollContract.scrollView(in: hosting) else { return nil }
                return SnippetLibraryRevealContract.frame(of: service.rows[index].id, in: scroll)
            }
            func fits() -> Bool {
                guard let scroll = SwitcherScrollContract.scrollView(in: hosting), let row = row() else { return false }
                return abs(scroll.bounds.height - 452) <= 0.5 && row.minY >= -0.5 && row.maxY <= scroll.bounds.height + 0.5
            }
            settle { fits() }
            suite.expect(fits() && !window.isVisible,
                         "Command bar row \(index) at \(row().map { "\($0.minY)...\($0.maxY)" } ?? "not drawn") must sit in the hidden 452 pt list")
        }
    }
}
