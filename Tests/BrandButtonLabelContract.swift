// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

import Foundation

/// Since macOS 26 a bordered button draws its label in the tint, and the dark
/// Graphite tint is a grey that made every regular button in Settings read as
/// disabled (#488). The windows that take the tint keep regular buttons out
/// of it; these checks keep a new button from bringing the grey label back.
enum BrandButtonLabelContract {
    static func run(_ suite: TestSuite) {
        let palette = source("Sources/Openbar/UI/BrandPalette.swift")
        suite.expect(palette.contains("buttonStyle(BrandPushButtonStyle())")
                && palette.contains(".tint(Color.brandControlTint)"),
               "the Graphite tint comes with a button style that keeps regular labels out of it")
        // Graphite comes back as the accent, so default buttons and toggles
        // that are on stay Graphite rather than the system's blue.
        suite.expect(palette.components(separatedBy: ".tint(nil)\n            .accentColor(Color.brandControlTint)").count == 3,
               "both brand button styles drop the tint and keep Graphite as the accent")

        // The island's own views sit under a white tint of their own.
        let files = swiftFiles(under: "Sources/Openbar").filter { !$0.hasPrefix("Sources/Openbar/UI/Notch/") }
        var plainBordered: [String] = []
        var pushLinks: [String] = []
        for path in files where path != "Sources/Openbar/UI/BrandPalette.swift" {
            let lines = source(path).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                let code = line.trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//") else { continue }
                if code.contains(".buttonStyle(.bordered)") {
                    // A bordered button with a tint of its own wants it on its label.
                    // A menu's label doesn't take the tint, and a button toggle
                    // keeps it for its on state.
                    let next = lines[index..<min(lines.count, index + 3)].joined(separator: "\n")
                    let near = lines[max(0, index - 2)..<min(lines.count, index + 3)].joined(separator: "\n")
                    if !next.contains(".tint("), !near.contains(".menuStyle("), !near.contains(".toggleStyle(.button)") {
                        plainBordered.append("\(path):\(index + 1)")
                    }
                }
                // A Link takes its look from the button style, so the window's
                // own style would draw it as a push button. One with a label
                // of its own names its style after the closing brace.
                if code.range(of: #"(?<![A-Za-z])Link\("#, options: .regularExpression) != nil {
                    let reach = code.hasSuffix("{") ? 12 : 3
                    let next = lines[index..<min(lines.count, index + reach)].joined(separator: "\n")
                    if !next.contains(".buttonStyle(") { pushLinks.append("\(path):\(index + 1)") }
                }
            }
        }
        suite.expect(plainBordered.isEmpty,
               "regular bordered buttons use .brandBordered: \(plainBordered.joined(separator: ", "))")
        suite.expect(pushLinks.isEmpty,
               "links say .link so they stay links: \(pushLinks.joined(separator: ", "))")
    }

    private static func source(_ path: String) -> String {
        (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    }

    private static func swiftFiles(under root: String) -> [String] {
        guard let walker = FileManager.default.enumerator(atPath: root) else { return [] }
        return walker.compactMap { $0 as? String }
            .filter { $0.hasSuffix(".swift") }
            .map { "\(root)/\($0)" }
            .sorted()
    }
}
