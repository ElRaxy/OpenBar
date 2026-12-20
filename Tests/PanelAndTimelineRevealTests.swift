// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

enum PanelClipboardFollowContract {
    final class History: ObservableObject {
        let entries = (0..<40).map { ClipboardHistoryEntry(text: "entry-\($0)") }
        @Published var copiedID: UUID?
        @Published var copyCount = 0
    }

    @MainActor static func run(_ suite: TestSuite) {
        let history = History()
        RevealViewport.run(suite, Panel(history: history), size: CGSize(width: 360, height: 260), extent: \.height) { viewport in
            for (edge, target) in [(0, 39), (39, 0)] {
                let id = history.entries[target].id
                viewport.moveAway(from: id.uuidString, showing: history.entries[edge].id.uuidString, toBottom: edge == 39)
                history.copiedID = id
                history.copyCount += 1
                viewport.expectVisible(id.uuidString)
            }
        }
    }
}

enum SessionTimelineContract {
    final class Session: ObservableObject {
        @Published var timeline = (1...30).map(SessionTimelineContract.tool)
    }

    private static func tool(_ index: Int) -> ClaudeToolUse {
        ClaudeToolUse(id: "tool-\(index)", name: "Read", started: .distantPast)
    }

    @MainActor static func run(_ suite: TestSuite) {
        let session = Session()
        RevealViewport.run(suite, Timeline(session: session), size: CGSize(width: 300, height: 60), extent: \.width) { viewport in
            viewport.expectVisible("tool-30")
            viewport.moveAway(from: "tool-30", showing: "tool-1")
            let next = tool(31)
            session.timeline.append(next)
            viewport.expectVisible(next.id)
        }
    }
}

@MainActor
struct RevealViewport {
    let suite: TestSuite
    let hosting: NSView
    let window: NSWindow
    let extent: KeyPath<CGSize, CGFloat>?
    let expectedExtent: CGFloat?
    var scroll: NSScrollView? { SwitcherScrollContract.scrollView(in: hosting) }

    static func run<Content: View>(_ suite: TestSuite, _ content: Content, size: CGSize,
                                   extent: KeyPath<CGSize, CGFloat>? = nil, viewportExtent: CGFloat? = nil,
                                   test: (Self) -> Void) {
        _ = NSApplication.shared
        let previousPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        defer { NSApp.setActivationPolicy(previousPolicy) }

        let hosting = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        defer { window.close() }

        let expectedExtent = viewportExtent ?? extent.map { size[keyPath: $0] }
        test(Self(suite: suite, hosting: hosting, window: window, extent: extent, expectedExtent: expectedExtent))
    }

    private func settle(until condition: () -> Bool) {
        var drained = false
        DispatchQueue.main.async { DispatchQueue.main.async { drained = true } }
        let deadline = Date().addingTimeInterval(0.5)
        repeat {
            hosting.layoutSubtreeIfNeeded()
            if drained && condition() { return }
            RunLoop.main.run(until: min(deadline, Date().addingTimeInterval(0.012)))
        } while Date() < deadline
        hosting.layoutSubtreeIfNeeded()
    }

    private func inspect(_ id: String, atBottom: Bool = false) -> (frame: CGRect?, visible: Bool) {
        guard let scroll, let frame = SnippetLibraryRevealContract.frame(of: id, in: scroll) else { return (nil, false) }
        let clip = scroll.contentView
        let rect = clip.convert(frame, from: scroll)
        if let extent, let expectedExtent, abs(clip.bounds.size[keyPath: extent] - expectedExtent) > 0.5 {
            return (rect, false)
        }
        if atBottom {
            let offset = clip.isFlipped ? rect.maxY - clip.bounds.maxY : rect.minY - clip.bounds.minY
            if abs(offset) > 0.5 { return (rect, false) }
        }
        return (rect, !rect.isEmpty && clip.bounds.insetBy(dx: -0.5, dy: -0.5).contains(rect))
    }

    func expectVisible(_ id: String, atBottom: Bool = false) {
        settle { inspect(id, atBottom: atBottom).visible }
        let seen = inspect(id, atBottom: atBottom)
        suite.expect(seen.visible && !window.isVisible,
                     "\(id) at \(String(describing: seen.frame)) must fit \(atBottom ? "at the bottom of" : "in") the hidden viewport")
    }

    func moveAway(from target: String, showing edge: String, toBottom: Bool = false, toTrailing: Bool = false) {
        func moveToEdge() {
            guard let scroll else { return }
            let clip = scroll.contentView
            let x = toTrailing ? clip.documentRect.maxX - clip.bounds.width : 0
            let y = toBottom ? clip.documentRect.maxY - clip.bounds.height : 0
            clip.scroll(to: CGPoint(x: x, y: y))
            scroll.reflectScrolledClipView(clip)
        }
        func movedAway() -> Bool {
            guard !window.isVisible, inspect(edge).visible, let scroll else { return false }
            guard let frame = inspect(target).frame else { return true }
            return !scroll.contentView.bounds.intersects(frame)
        }
        settle { scroll != nil }
        moveToEdge()
        settle {
            if movedAway() { return true }
            moveToEdge()
            return false
        }
        suite.expect(movedAway(), "\(edge) must be visible with \(target) outside the viewport before following")
    }
}
