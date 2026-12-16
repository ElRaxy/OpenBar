// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// A click on an island notice opens its page (NotchService.activateNotice); the rest open Controls.
enum AvisoPaginaTests {
    static func run(_ suite: TestSuite) {
        suite.run("notch: a notice opens its page") {
            let expected: [NotchEvent: NotchModule] = [
                .download: .downloads, .timer: .timer, .accessory: .system, .systemNotification: .notifications,
                .clipboard: .clipboard, .agents: .agents, .track: .music, .microphone: .mixer, .watch: .watch,
                .sessions: .sessions, .github: .github,
                .volume: .controls, .brightness: .controls, .battery: .controls, .capture: .controls,
                .keyboardLight: .controls, .voiceChat: .controls, .inputSource: .controls,
            ]
            suite.expect(Set(expected.keys) == Set(NotchEvent.allCases), "every notice has its page in the table")
            for event in NotchEvent.allCases {
                suite.expect(event.page == expected[event], "a \(event.rawValue) notice opens \(expected[event]?.rawValue ?? "?")")
            }
        }
    }
}
