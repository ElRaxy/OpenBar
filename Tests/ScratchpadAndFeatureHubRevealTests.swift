// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Combine
import Foundation
import SwiftUI

enum ScratchpadWindowRevealContract {
    final class Service: ObservableObject {
        let pads = (1...24).map { ScratchpadPad(id: UUID(), name: "Pad \($0)", text: "", modifiedAt: nil) }
        @Published var selectedPadID: UUID?
    }

    @MainActor static func run(_ suite: TestSuite) {
        let service = Service()
        let first = service.pads.first!.id
        let last = service.pads.last!.id
        service.selectedPadID = first

        RevealViewport.run(suite, Tabs(service: service), size: CGSize(width: 240, height: 36), extent: \.width) { viewport in
            viewport.moveAway(from: last.uuidString, showing: first.uuidString)
            service.selectedPadID = last
            viewport.expectVisible(last.uuidString)
        }
    }
}

enum FeatureHubRevealContract {
    @MainActor static func run(_ suite: TestSuite) {
        let router = SettingsRouter()
        let target = AppFeature.monitorPower
        RevealViewport.run(suite, Page(router: router), size: CGSize(width: 240, height: 160), extent: \.height) { viewport in
            viewport.moveAway(from: target.rawValue, showing: AppFeature.switcher.rawValue)
            router.request(FeatureSettingsDestination(.features), targetFeature: target)
            viewport.expectVisible(target.rawValue)
        }
    }
}
