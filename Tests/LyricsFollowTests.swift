// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

enum LyricsFollowContract {
    typealias Marker = SnippetLibraryRevealContract.Marker

    @MainActor static func run(_ suite: TestSuite) {
        _ = NSApplication.shared
        let previousPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        defer { NSApp.setActivationPolicy(previousPolicy) }

        let service = Service()
        let size = CGSize(width: 360, height: 200)
        let hosting = NSHostingView(rootView: Panel(service: service)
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
                RunLoop.main.run(until: min(deadline, Date().addingTimeInterval(0.012)))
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
                         "Lyrics \(id) at \(String(describing: seen.frame)) must fit in the hidden 200 pt viewport")
        }

        expectVisible("start")
        for index in [30, 5, 39] {
            service.current = index
            expectVisible("verse-\(index)")
        }
        // The song starts over: back above the first verse, to the waiting line.
        service.current = nil
        expectVisible("start")
    }
}

extension LyricsFollowContract {
    final class Service: ObservableObject {
        @Published var current: Int?
        let offset = 0.0
    }

    struct NotchPlayback {
        let current: Int?
        func position(at date: Date) -> Double { Double(current ?? -1) }
    }

    struct NotchLyrics {
        struct Line: Identifiable {
            let id: Int
            var text: String { "Verse \(id)" }
        }
        let lines = (0..<40).map { Line(id: $0) }
        func changeDates(for playback: NotchPlayback, offset: Double, from now: Date) -> [Date] { [now] }
        func activeIndex(at position: Double, offset: Double) -> Int? { position < 0 ? nil : Int(position) }
    }
}
