// SPDX-License-Identifier: GPL-3.0-or-later
//
// The AI page's text keeps WCAG's 4.5:1 on a card, at its brightest (hovered)
// over the island's black. The system's tertiary label is measured as well,
// to show why the page no longer uses it.

import AppKit

@MainActor
enum AgentsTextChecks {
    static func run() {
        let card = NotchCardTone.hover
        let greys: [(String, Double)] = [
            ("cifras", 0.78), ("renovacion", 0.62),
            ("secundario", whiteShare(.secondaryLabelColor)),
            ("tenue", NotchAgentQuietText.opacity),
        ]
        let ratios = greys.map { ($0.0, contrast(white: $0.1, on: card)) }
        let tertiary = contrast(white: whiteShare(.tertiaryLabelColor), on: card)
        print("hecho agentes contraste " + ratios.map { "\($0.0)=\(String(format: "%.2f", $0.1))" }.joined(separator: " ")
              + " terciario_del_sistema=\(String(format: "%.2f", tertiary))")
        PageRender.expect(ratios.allSatisfy { $0.1 >= 4.5 }, "agents: every text on a card keeps 4.5:1")
    }

    /// How much white a dark-appearance label colour lays down: its grey times its alpha.
    static func whiteShare(_ colour: NSColor) -> Double {
        var share = 0.0
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            if let srgb = colour.usingColorSpace(.sRGB) { share = Double(srgb.redComponent * srgb.alphaComponent) }
        }
        return share
    }

    /// WCAG contrast of white at `white` over a card that lays `card` white on black.
    static func contrast(white: Double, on card: Double) -> Double {
        let text = NotchIconPalette.luminance((white + (1 - white) * card, white + (1 - white) * card,
                                               white + (1 - white) * card))
        let ground = NotchIconPalette.luminance((card, card, card))
        return (text + 0.05) / (ground + 0.05)
    }
}
