// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Combine
import Foundation
import SwiftUI

enum HomebrewSettingsRevealContract {
    @MainActor static func run(_ suite: TestSuite) {
        let homebrew = HomebrewRevealFixture.Manager()
        let content = HomebrewRevealFixture.Settings(homebrew: homebrew)
        RevealViewport.run(suite, content, size: CGSize(width: 232, height: 240), extent: \.height) { viewport in
            homebrew.expectReveal(in: viewport, top: HomebrewRevealFixture.Settings.packageListTopID)
        }
    }
}

enum PanelHomebrewRevealContract {
    @MainActor static func run(_ suite: TestSuite) {
        let homebrew = HomebrewRevealFixture.Manager()
        let content = HomebrewRevealFixture.Panel(homebrew: homebrew)
        RevealViewport.run(suite, content, size: CGSize(width: 260, height: 220),
                           extent: \.height, viewportExtent: 162) { viewport in
            homebrew.expectReveal(in: viewport, top: HomebrewRevealFixture.Panel.packageListTopID)
        }
    }
}

enum HomebrewRevealFixture {
    final class Manager: ObservableObject {
        let packages = (1...40).map { index in
            HomebrewPackage(kind: .formula, name: "package-\(index)", displayName: "Package \(index)",
                            desc: nil, installedVersion: "1.0", stableVersion: nil, homepage: nil)
        }
        @Published var operationStatus: HomebrewOperationStatus?

        @MainActor func expectReveal(in viewport: RevealViewport, top: String) {
            viewport.expectVisible(top)
            viewport.moveAway(from: top, showing: packages[39].id, toBottom: true)
            operationStatus = HomebrewOperationStatus(action: .uninstall, package: packages[39],
                                                       phase: .finalizing, result: .succeeded, progressFraction: nil,
                                                       startedAt: .distantPast, finishedAt: Date(), lastActivity: nil)
            viewport.expectVisible(top)
        }
    }
}

enum BackgroundLogsRevealContract {
    final class Service: ObservableObject {
        let timer = PassthroughSubject<Void, Never>()
        var lines = (1...40).map { "line-\($0)" }

        func backgroundLogs(_ session: ClaudeSession, completion: (String?) -> Void) {
            completion(lines.joined(separator: "\n"))
        }
    }

    @MainActor static func run(_ suite: TestSuite) {
        let service = Service()
        var session = ClaudeSessionSample.waiting(round: 1, home: URL(fileURLWithPath: "/"), now: .distantPast)
        session.background = ClaudeBackgroundDetails(job: "logs-test")
        let content = NotchClaudeBackgroundLogsView(session: session, text: FeatureStrings.notchClaudeSessions(.enUS),
                                                    service: service)
        RevealViewport.run(suite, content, size: CGSize(width: 300, height: 200)) { viewport in
            viewport.expectVisible("end")
            viewport.moveAway(from: "end", showing: "start")
            service.lines += ["line-41", "line-42"]
            service.timer.send(())
            viewport.expectVisible("end")
        }
    }
}
