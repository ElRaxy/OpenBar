// SPDX-License-Identifier: GPL-3.0-or-later
//
// The AI page's text keeps WCAG's 4.5:1 on a card, at its brightest (hovered)
// over the island's black. The system's tertiary label is measured as well,
// to show why the page no longer uses it.

import AppKit
import SwiftUI

@MainActor
enum AgentsTextChecks {
    static func run() {
        let card = NotchCardTone.hover
        let greys: [(String, Double)] = [
            ("cifras", 0.78), ("renovacion", 0.62),
            ("secundario", whiteShare(.secondaryLabelColor)),
            ("tenue", NotchQuietText.opacity),
        ]
        let ratios = greys.map { ($0.0, contrast(white: $0.1, on: card)) }
        let tertiary = contrast(white: whiteShare(.tertiaryLabelColor), on: card)
        print("hecho agentes contraste " + ratios.map { "\($0.0)=\(String(format: "%.2f", $0.1))" }.joined(separator: " ")
              + " terciario_del_sistema=\(String(format: "%.2f", tertiary))")
        PageRender.expect(ratios.allSatisfy { $0.1 >= 4.5 }, "agents: every text on a card keeps 4.5:1")
        island()
    }

    /// The greys as SwiftUI draws them on the island, read off a render: the
    /// quiet text keeps 4.5:1 and stays below the secondary one.
    static func island() {
        let drawn: [(String, AnyShapeStyle)] = [("secundario", AnyShapeStyle(.secondary)),
                                                ("terciario", AnyShapeStyle(.tertiary)),
                                                ("tenue", AnyShapeStyle(NotchQuietText.color))]
        var shares: [String: Double] = [:]
        for (name, style) in drawn {
            let image = PageRender.render("gris-\(name)") {
                Rectangle().fill(style).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            shares[name] = image.flatMap(centreGrey)
        }
        func ratio(_ name: String) -> Double { shares[name].map { contrast(white: $0, on: 0) } ?? 0 }
        print("hecho isla gris_pintado " + drawn.map { "\($0.0)=\(String(format: "%.3f", shares[$0.0] ?? -1))" }
            .joined(separator: " ") + " contraste " + drawn.map { "\($0.0)=\(String(format: "%.2f", ratio($0.0)))" }
            .joined(separator: " "))
        PageRender.expect(ratio("tenue") >= 4.5 && (shares["tenue"] ?? 1) < (shares["secundario"] ?? 0),
                          "island: the quiet text keeps 4.5:1 on black and stays quieter than the secondary text")
    }

    /// The sRGB grey at the picture's centre, 0...1.
    static func centreGrey(_ image: CGImage) -> Double? {
        guard let pixel = image.cropping(to: CGRect(x: image.width / 2, y: image.height / 2, width: 1, height: 1)),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        return drawn ? Double(bytes[1]) / 255 : nil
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
