// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI

@MainActor enum SelectorVariantsRender {
    static let modules = SectionGalleryRender.modules
    static let current = SectionGalleryRender.current
    static let language = SectionGalleryRender.language
    static let geometry = SectionGalleryRender.geometry

    nonisolated static func cellsPerRow(count: Int, columns: Int) -> [Int] {
        guard count > 0, columns > 0 else { return [] }
        let rows = (count + columns - 1) / columns
        return (0..<rows).map { min(columns, count - $0 * columns) }
    }

    static func run() {
        let columns = geometry.sectionColumns
        let width = PageRender.contentWidth
        let spacing = NotchLayout.sectionColumnSpacing
        let cellWidth = (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let height = geometry.contentSize(for: geometry.sectionPickerSize(count: modules.count)).height
        // Variant B: Control Center's round glass buttons (macOS 26 and the iOS controls gallery).
        PageRender.render("selector-b-centro-de-control", height: height, page: {
            page(SelectorGrid(modules: modules, columns: columns, cellWidth: cellWidth,
                              columnSpacing: spacing, rowSpacing: NotchLayout.sectionSpacing) { module in
                SelectorRoundCell(module: module, open: module == current)
            })
        })
        PageRender.expect(columns == 7 && cellsPerRow(count: modules.count, columns: columns) == [7, 6],
                          "selector-b-centro-de-control: dos filas de 7 y 6")
    }

    private static func page<Content: View>(_ content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
            .notchBand(leading: {
                NotchBandBackButton(title: FeatureStrings.notchGallery(language).goTo) {}
                    .allowsHitTesting(false)
            }, trailing: {
                NotchSectionSearch(service: .shared)
                    .allowsHitTesting(false)
            })
    }
}

private struct SelectorGrid<Cell: View>: View {
    let modules: [NotchModule]
    let columns: Int
    let cellWidth: CGFloat
    let columnSpacing: CGFloat
    let rowSpacing: CGFloat
    let cell: (NotchModule) -> Cell

    var body: some View {
        let rows = SelectorVariantsRender.cellsPerRow(count: modules.count, columns: columns)
        let width = CGFloat(columns) * cellWidth + CGFloat(columns - 1) * columnSpacing
        VStack(alignment: .leading, spacing: rowSpacing) {
            ForEach(0..<rows.count, id: \.self) { row in
                HStack(spacing: columnSpacing) {
                    ForEach(0..<rows[row], id: \.self) { column in
                        cell(modules[row * columns + column])
                            .frame(width: cellWidth)
                    }
                }
                .frame(width: width, alignment: .leading)
            }
        }
        .frame(width: width, alignment: .leading)
    }
}


/// Control Center's button: a glass circle with a white glyph; the chosen one
/// is a white circle with a blue glyph. The name sits under it in grey.
private struct SelectorRoundCell: View {
    let module: NotchModule
    let open: Bool

    var body: some View {
        let side: CGFloat = 50
        VStack(spacing: 5) {
            Group {
                if case .github? = module.realIcon {
                    NotchGitHubMark().fill(open ? Color.accentColor : .white).frame(width: 18, height: 18)
                } else {
                    SymbolImage(module.symbol).font(.system(size: 19, weight: .medium))
                        .foregroundStyle(open ? Color.accentColor : .white)
                }
            }
            .frame(width: side, height: side)
            .background(open ? Color.white : Color.white.opacity(0.14), in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(open ? 0 : 0.12), lineWidth: 1))
            .frame(width: NotchLayout.sectionIconSide, height: NotchLayout.sectionIconSide)
            .padding(.top, NotchLayout.sectionIconTop)
            NotchSectionName(name: module.galleryTitle(SelectorVariantsRender.language), open: open)
                .frame(height: NotchLayout.sectionTileHeight - NotchLayout.sectionIconTop - NotchLayout.sectionIconSide - 5)
        }
        .frame(height: NotchLayout.sectionTileHeight, alignment: .top)
    }
}
