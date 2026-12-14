// SPDX-License-Identifier: GPL-3.0-or-later
//
// The section gallery and the Tools page in each icon look on trial
// (NotchIconStyle), as iconos-<look>-selector.png and
// iconos-<look>-herramientas.png. Today's flat look is the plain "selector"
// and "tools" renders.
//
// Besides the pictures, the checks print what each look rests on: how many
// pages and tools find their app's icon on this Mac, and the least contrast
// of a white glyph on the polished look's evened colours.

import AppKit
import SwiftUI

@MainActor
enum IconStyleRenders {
    static func run() {
        for style in NotchIconStyle.allCases where style != .flat {
            SectionGalleryRender.run(style: style, name: "iconos-\(style.rawValue)-selector")
            PageRender.render("iconos-\(style.rawValue)-herramientas") {
                QuickLauncherView(notchSize: PageRender.pageSize).environment(\.notchIconStyle, style)
            }
        }
        realIcons()
        polishedContrast()
    }

    static func realIcons() {
        let pages = SectionGalleryRender.modules
        let pagesFound = pages.filter { found($0.realIcon) }
        let tools = QuickLauncherItem.allCases
        let toolsFound = tools.filter { found($0.realIcon) }
        print("hecho iconos_reales paginas=\(pagesFound.count)/\(pages.count) [\(pagesFound.map(\.rawValue).joined(separator: ","))] "
              + "herramientas=\(toolsFound.count)/\(tools.count) [\(toolsFound.map(\.rawValue).joined(separator: ","))]")
        // A page with a real icon that is not on this Mac falls back to its symbol.
        PageRender.expect(NotchRealIcon.app(["invalid.openbar.no-such-app"]).image == nil,
                          "iconos: an app that is not installed has no icon, so its page keeps its symbol")
    }

    /// GitHub's and Claude's marks are drawn, not looked up.
    private static func found(_ icon: NotchRealIcon?) -> Bool {
        switch icon {
        case .github?: return true
        case .claudeMark?: return AgentMarks.mark(for: .claude) != nil
        case let icon?: return icon.image != nil
        case nil: return false
        }
    }

    static func polishedContrast() {
        let tints: [(String, Color)] = NotchModule.allCases.map { module in
            let t = module.galleryTint
            return (module.rawValue, Color(.sRGB, red: t.red, green: t.green, blue: t.blue, opacity: 1))
        } + QuickLauncherItem.allCases.map { ("tool." + $0.rawValue, QuickLauncherView.islandTint($0)) }
        var least = (name: "", ratio: Double.infinity)
        for (name, tint) in tints {
            for lightness in [NotchIconTile.polishedTop, NotchIconTile.polishedBottom] {
                let rgb = NotchOKLCH(tint).evened(l: lightness).rgb
                let ratio = 1.05 / (luminance(rgb) + 0.05)
                if ratio < least.ratio { least = (name, ratio) }
            }
        }
        print("hecho pulida contraste_minimo=\(String(format: "%.2f", least.ratio)) en=\(least.name)")
        PageRender.expect(least.ratio >= 3, "iconos: a white glyph keeps 3:1 on every polished colour (\(least.name))")
    }

    private static func luminance(_ rgb: (red: Double, green: Double, blue: Double)) -> Double {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(rgb.red) + 0.7152 * linear(rgb.green) + 0.0722 * linear(rgb.blue)
    }
}
