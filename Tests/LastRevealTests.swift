// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Combine
import SwiftUI

enum CommandBarChipsRevealContract {
    struct CommandBarSource: Hashable {
        let rawValue: String
        var symbolName: String { "circle" }
    }

    final class Service: ObservableObject {
        let categoryChips = (1...24).map { CommandBarSource(rawValue: "category-\($0)") }
        @Published var activeCategory: CommandBarSource?

        func categoryTitle(_ source: CommandBarSource) -> String { source.rawValue }
        func setCategory(_ source: CommandBarSource?) {}
    }

    @MainActor static func run(_ suite: TestSuite) {
        let service = Service()
        let last = service.categoryChips.last!
        let home = Chips.homeChipID
        RevealViewport.run(suite, Chips(service: service), size: CGSize(width: 220, height: 48), extent: \.width) { viewport in
            viewport.moveAway(from: last.rawValue, showing: home)
            service.activeCategory = last
            viewport.expectVisible(last.rawValue)

            viewport.moveAway(from: home, showing: last.rawValue, toTrailing: true)
            service.activeCategory = nil
            viewport.expectVisible(home)
        }
    }
}

enum SessionPermissionRevealContract {
    final class Trigger: ObservableObject {
        @Published var revealCount = 0
    }

    @MainActor static func run(_ suite: TestSuite) {
        let trigger = Trigger()
        let card = Page.permissionCard
        RevealViewport.run(suite, Page(trigger: trigger), size: CGSize(width: 260, height: 200), extent: \.height) { viewport in
            for toBottom in [false, true] {
                viewport.moveAway(from: card, showing: toBottom ? "end" : "start", toBottom: toBottom)
                trigger.revealCount += 1
                viewport.expectVisible(card, atBottom: true)
            }
        }
    }
}
