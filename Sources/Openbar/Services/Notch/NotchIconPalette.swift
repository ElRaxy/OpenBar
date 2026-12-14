// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The colours of the island's icon tiles that have no app icon: a dark tile
/// as macOS draws its dark app icons, with the glyph in the page's or the
/// tool's hue lifted for the dark.
enum NotchIconPalette {
    typealias RGB = (red: Double, green: Double, blue: Double)

    /// macOS's dark icons, measured: grey 49/255 at the top to 20/255 at the bottom.
    static let tileTop: RGB = (49 / 255, 49 / 255, 49 / 255)
    static let tileBottom: RGB = (20 / 255, 20 / 255, 20 / 255)

    /// The glyph for a hue given in sRGB: the same hue at an even lightness
    /// and chroma in OKLCH, so no colour outweighs another. Greys stay white,
    /// as macOS's own grey glyphs are.
    static func glyph(for tint: RGB) -> RGB {
        let colour = NotchOKLCH(tint)
        guard colour.c >= 0.05 else { return (1, 1, 1) }
        return NotchOKLCH(l: 0.8, c: 0.13, h: colour.h).rgb
    }

    /// WCAG relative luminance.
    static func luminance(_ colour: RGB) -> Double {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(colour.red) + 0.7152 * linear(colour.green) + 0.0722 * linear(colour.blue)
    }

    /// WCAG contrast of a glyph on the tile's lightest point, its top.
    static func glyphContrast(for tint: RGB) -> Double {
        let glyph = luminance(glyph(for: tint)), tile = luminance(tileTop)
        return (max(glyph, tile) + 0.05) / (min(glyph, tile) + 0.05)
    }
}

/// A colour in OKLCH, the space where equal steps of lightness and chroma
/// look equal.
struct NotchOKLCH {
    var l: Double, c: Double, h: Double

    init(l: Double, c: Double, h: Double) { self.l = l; self.c = c; self.h = h }

    init(_ srgb: NotchIconPalette.RGB) {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let r = linear(srgb.red), g = linear(srgb.green), b = linear(srgb.blue)
        let l_ = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m_ = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s_ = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let lightness = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_
        let a = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_
        let bb = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
        self.init(l: lightness, c: (a * a + bb * bb).squareRoot(), h: atan2(bb, a))
    }

    /// sRGB, with the chroma lowered until the colour fits.
    var rgb: NotchIconPalette.RGB {
        func encode(_ v: Double) -> Double { v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        var chroma = c
        while true {
            let a = chroma * cos(h), b = chroma * sin(h)
            let l_ = l + 0.3963377774 * a + 0.2158037573 * b
            let m_ = l - 0.1055613458 * a - 0.0638541728 * b
            let s_ = l - 0.0894841775 * a - 1.2914855480 * b
            let ll = l_ * l_ * l_, mm = m_ * m_ * m_, ss = s_ * s_ * s_
            let r = 4.0767416621 * ll - 3.3077115913 * mm + 0.2309699292 * ss
            let g = -1.2684380046 * ll + 2.6097574011 * mm - 0.3413193965 * ss
            let bl = -0.0041960863 * ll - 0.7034186147 * mm + 1.7076147010 * ss
            let fits = [r, g, bl].allSatisfy { $0 >= -0.0001 && $0 <= 1.0001 }
            if fits || chroma <= 0.001 {
                return (encode(min(max(r, 0), 1)), encode(min(max(g, 0), 1)), encode(min(max(bl, 0), 1)))
            }
            chroma -= 0.005
        }
    }
}
