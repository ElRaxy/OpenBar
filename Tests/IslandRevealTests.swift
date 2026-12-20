// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Combine
import Foundation
import SwiftUI

enum IslandClipboardRevealContract {
    final class History: ObservableObject {
        let entries = (1...40).map { ClipboardHistoryEntry(text: "entry-\($0)") }
        @Published var copiedID: UUID?
        @Published var highlightedID: UUID?
    }

    @MainActor static func run(_ suite: TestSuite) {
        let history = History()
        let first = history.entries[0].id
        let copied = history.entries[38].id
        let highlighted = history.entries[39].id
        history.highlightedID = first

        let size = CGSize(width: 360, height: 260)
        RevealViewport.run(suite, List(history: history, size: size), size: size, extent: \.height) { viewport in
            viewport.moveAway(from: copied.uuidString, showing: first.uuidString)
            history.copiedID = copied
            viewport.expectVisible(copied.uuidString)

            viewport.moveAway(from: highlighted.uuidString, showing: first.uuidString)
            history.highlightedID = highlighted
            viewport.expectVisible(highlighted.uuidString)
        }
    }
}

enum IslandScratchpadRevealContract {
    @MainActor static func run(_ suite: TestSuite) {
        let pad = NotchCompactTests.ScratchpadService.shared
        let savedPads = pad.pads
        let savedSelection = pad.selectedPadID
        defer {
            pad.pads = savedPads
            pad.selectedPadID = savedSelection
        }

        pad.pads = (1...24).map { ScratchpadPad(id: UUID(), name: "Pad \($0)", text: "", modifiedAt: nil) }
        let first = pad.pads[0].id
        let last = pad.pads[23].id
        pad.selectedPadID = first

        let view = NotchCompactTests.NotchScratchpadView(service: NotchCompactTests.NotchService(), tabStripOnly: true)
        RevealViewport.run(suite, view, size: CGSize(width: 220, height: 28), extent: \.width) { viewport in
            viewport.moveAway(from: last.uuidString, showing: first.uuidString)
            pad.selectedPadID = last
            viewport.expectVisible(last.uuidString)
        }
    }
}

enum IslandSettingsRevealContract {
    final class Selection: ObservableObject {
        @Published var selectedModule: NotchModule

        init(_ module: NotchModule) { selectedModule = module }
    }

    @MainActor static func run(_ suite: TestSuite) {
        let modules = NotchModule.allCases
        let first = modules.first!
        let last = modules.last!
        let selection = Selection(first)
        RevealViewport.run(suite, List(selection: selection), size: CGSize(width: 220, height: 120), extent: \.height) { viewport in
            viewport.moveAway(from: last.rawValue, showing: first.rawValue)
            selection.selectedModule = last
            viewport.expectVisible(last.rawValue)
        }
    }
}
