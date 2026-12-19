// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

enum SessionChatFollowContract {
    typealias Marker = SnippetLibraryRevealContract.Marker
    struct Message: Identifiable { let id: String }
    struct Phase { var isWorking = false }
    final class Session: ObservableObject {
        @Published var chat = (1...30).map { Message(id: "message-\($0)") }
        @Published var phase = Phase()
        let provider = ClaudeSessionProvider.claude
    }

    @MainActor static func run(_ suite: TestSuite) {
        _ = NSApplication.shared
        let previousPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        defer { NSApp.setActivationPolicy(previousPolicy) }

        let session = Session()
        let size = CGSize(width: 360, height: 300)
        let hosting = NSHostingView(rootView: Conversation(session: session)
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
        func inspect(_ id: String) -> (frame: CGRect?, visible: Bool) {
            guard let scroll = SwitcherScrollContract.scrollView(in: hosting),
                  let frame = SnippetLibraryRevealContract.frame(of: id, in: scroll) else { return (nil, false) }
            let clip = scroll.contentView
            let rect = clip.convert(frame, from: scroll)
            return (rect, !rect.isEmpty && abs(clip.bounds.height - size.height) <= 0.5
                    && clip.bounds.insetBy(dx: -0.5, dy: -0.5).contains(rect))
        }
        func expectVisible(_ id: String) {
            settle { inspect(id).visible }
            let seen = inspect(id)
            suite.expect(seen.visible && !window.isVisible,
                         "Session \(id) at \(String(describing: seen.frame)) must fit in the hidden viewport")
        }

        // Scrolled back to read: the end is out of view, which the bottom anchor alone would not undo.
        func readBack() {
            if let scroll = SwitcherScrollContract.scrollView(in: hosting) {
                scroll.contentView.scroll(to: .zero)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            settle { !inspect("message-30").visible }
            suite.expect(!inspect("message-30").visible, "Session reading back: the last message is out of view")
        }
        expectVisible("message-30")
        readBack()
        session.chat.append(Message(id: "message-31"))
        expectVisible("message-31")
        readBack()
        session.phase.isWorking = true
        expectVisible("thinking")
    }
}
