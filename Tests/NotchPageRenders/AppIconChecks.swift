// SPDX-License-Identifier: GPL-3.0-or-later
//
// What the gallery's and the Tools page's icons rest on: how many pages and
// tools find their app's icon on this Mac, that a missing app leaves its
// glyph, and that every tool's glyph keeps 3:1 on its dark tile, its hue or
// the accent and the red it takes when on. (The pages' glyphs are checked in
// the notch suite; the tools' colours live in the view, out of its reach.)

import AppKit
import SwiftUI

@MainActor
enum AppIconChecks {
    static func run() {
        let pages = SectionGalleryRender.modules
        let pagesFound = pages.filter { found($0.realIcon) }
        let tools = QuickLauncherItem.allCases
        let toolsFound = tools.filter { found($0.realIcon) }
        print("hecho iconos_reales paginas=\(pagesFound.count)/\(pages.count) [\(pagesFound.map(\.rawValue).joined(separator: ","))] "
              + "herramientas=\(toolsFound.count)/\(tools.count) [\(toolsFound.map(\.rawValue).joined(separator: ","))]")
        PageRender.expect(NotchRealIcon.app(["invalid.openbar.no-such-app"]).image == nil,
                          "icons: an app that is not installed has no icon, so its page keeps its glyph")
        PageRender.expect(NotchModule.agents.realIcon == nil && NotchModule.controls.realIcon == nil,
                          "icons: AI usage and Controls draw their own glyph on a dark tile")

        let pageRatios = NotchModule.allCases.filter { !found($0.realIcon) }.map { module in
            (module.rawValue, NotchIconPalette.glyphContrast(for: module.galleryTint))
        }
        print("hecho paginas_sin_app contraste " + pageRatios.map { "\($0.0)=\(String(format: "%.2f", $0.1))" }
            .joined(separator: " "))
        PageRender.expect(pageRatios.allSatisfy { $0.1 >= 3 }, "icons: every page without its app keeps 3:1 on its dark tile")

        let hues: [(String, Color)] = tools.map { ($0.rawValue, QuickLauncherView.islandTint($0)) }
            + [("accent", .brandAccent), ("red", QuickLauncherView.islandRed)]
        var least = (name: "", ratio: Double.infinity)
        for (name, hue) in hues {
            let ratio = NotchIconPalette.glyphContrast(for: NotchIconTile.rgb(hue))
            if ratio < least.ratio { least = (name, ratio) }
        }
        print("hecho herramientas contraste_minimo=\(String(format: "%.2f", least.ratio)) en=\(least.name)")
        PageRender.expect(least.ratio >= 3, "icons: every tool's glyph keeps 3:1 on its dark tile (\(least.name))")
    }

    /// GitHub's mark is drawn, not looked up.
    private static func found(_ icon: NotchRealIcon?) -> Bool {
        switch icon {
        case .github?: return true
        case let icon?: return icon.image != nil
        case nil: return false
        }
    }
}
