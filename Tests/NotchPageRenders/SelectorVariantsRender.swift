// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI

@MainActor enum SelectorVariantsRender {
    static let modules = SectionGalleryRender.modules
    static let current = SectionGalleryRender.current
    static let language = SectionGalleryRender.language
    static let geometry = SectionGalleryRender.geometry
    static let cardColumns = 5
    static let cardHeight: CGFloat = 64
    static let cardSpacing: CGFloat = 8

    nonisolated static func cellsPerRow(count: Int, columns: Int) -> [Int] {
        guard count > 0, columns > 0 else { return [] }
        let rows = (count + columns - 1) / columns
        return (0..<rows).map { min(columns, count - $0 * columns) }
    }

    nonisolated static func rowOffset(cells: Int, columns: Int, cellWidth: CGFloat,
                                      spacing: CGFloat) -> CGFloat {
        CGFloat(max(0, columns - cells)) * (cellWidth + spacing) / 2
    }

    static func run() {
        let columns = geometry.sectionColumns
        let width = PageRender.contentWidth
        let spacing = NotchLayout.sectionColumnSpacing
        let cellWidth = (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let rows = cellsPerRow(count: modules.count, columns: columns)
        let last = rows.last ?? 0
        let offset = rowOffset(cells: last, columns: columns, cellWidth: cellWidth, spacing: spacing)
        let height = geometry.contentSize(for: geometry.sectionPickerSize(count: modules.count)).height

        PageRender.render("selector-a-color", height: height, page: {
            page(SelectorGrid(modules: modules, columns: columns, cellWidth: cellWidth,
                              columnSpacing: spacing, rowSpacing: NotchLayout.sectionSpacing) { module in
                SelectorGalleryCell(module: module, current: current, language: language, color: true)
            })
        })
        PageRender.expect(columns == 7 && rows == [7, 6]
                          && abs(offset - (cellWidth + spacing) / 2) < 0.001,
                          "selector-a-color: dos filas de 7 y 6; la última se desplaza media celda con su hueco")

        let cardRows = cellsPerRow(count: modules.count, columns: cardColumns)
        let cardWidth = (width - CGFloat(cardColumns - 1) * cardSpacing) / CGFloat(cardColumns)
        let cardsHeight = NotchLayout.railHeight(rows: cardRows.count, rowHeight: cardHeight, spacing: cardSpacing)
        PageRender.render("selector-b-launchme", height: cardsHeight, page: {
            page(SelectorGrid(modules: modules, columns: cardColumns, cellWidth: cardWidth,
                              columnSpacing: cardSpacing, rowSpacing: cardSpacing) { module in
                SelectorCard(module: module, current: current, language: language)
            })
        })
        let cardOffset = rowOffset(cells: cardRows.last ?? 0, columns: cardColumns,
                                   cellWidth: cardWidth, spacing: cardSpacing)
        PageRender.expect(cardRows == [5, 5, 3] && cardsHeight == 208
                          && abs(cardOffset - (cardWidth + cardSpacing)) < 0.001,
                          "selector-b-launchme: tres filas de 5, 5 y 3 en 208 pt, con la última centrada")

        PageRender.render("selector-c-corregida", height: height, page: {
            page(SelectorGrid(modules: modules, columns: columns, cellWidth: cellWidth,
                              columnSpacing: spacing, rowSpacing: NotchLayout.sectionSpacing) { module in
                SelectorGalleryCell(module: module, current: current, language: language, color: false)
            })
        })
        let lastWidth = CGFloat(last) * cellWidth + CGFloat(max(0, last - 1)) * spacing
        PageRender.expect(columns == 7 && rows == [7, 6]
                          && abs(offset * 2 + lastWidth - width) < 0.001,
                          "selector-c-corregida: dos filas de 7 y 6; los márgenes de la última son iguales")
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
                .padding(.leading, SelectorVariantsRender.rowOffset(cells: rows[row], columns: columns,
                                                                    cellWidth: cellWidth, spacing: columnSpacing))
                .frame(width: width, alignment: .leading)
            }
        }
        .frame(width: width, alignment: .leading)
    }
}

private struct SelectorGalleryCell: View {
    let module: NotchModule
    let current: NotchModule
    let language: AppLanguage
    let color: Bool
    private var open: Bool { module == current }

    var body: some View {
        VStack(spacing: 5) {
            icon
                .frame(width: NotchLayout.sectionIconSide, height: NotchLayout.sectionIconSide)
                .padding(.top, NotchLayout.sectionIconTop)
            Text(module.galleryTitle(language))
                .font(.system(size: 11, weight: open ? .semibold : .medium))
                .foregroundStyle(.white.opacity(open ? 1 : 0.62))
                .lineLimit(1)
                .allowsTightening(true)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, -NotchLayout.sectionColumnSpacing / 2)
                .frame(height: NotchLayout.sectionTileHeight - NotchLayout.sectionIconTop
                       - NotchLayout.sectionIconSide - 5)
        }
        .frame(maxWidth: .infinity)
        .frame(height: NotchLayout.sectionTileHeight, alignment: .top)
    }

    @ViewBuilder private var icon: some View {
        if color {
            SelectorColorIcon(module: module)
                .overlay { ring }
        } else if module == .downloads {
            NotchIconTile(symbol: module.symbol, tint: NotchIconTile.colour(module.galleryTint),
                          realIcon: module.realIcon,
                          side: NotchLayout.sectionIconSide * NotchIconTile.appShapeShare, glyph: 24)
                .frame(width: NotchLayout.sectionIconSide, height: NotchLayout.sectionIconSide)
                .overlay { ring }
        } else {
            NotchSectionIcon(module: module, ringed: open)
        }
    }

    @ViewBuilder private var ring: some View {
        if open {
            RoundedRectangle(cornerRadius: NotchIconTile.radius(side: NotchLayout.sectionIconSide) + 3.5,
                             style: .continuous)
                .strokeBorder(.white, lineWidth: 2.5)
                .padding(-3.5)
        }
    }
}

private struct SelectorColorIcon: View {
    let module: NotchModule

    var body: some View {
        let side = NotchLayout.sectionIconSide
        Group {
            if let realIcon = module.realIcon, realIcon.isApp {
                NotchIconTile(symbol: module.symbol, tint: NotchIconTile.colour(module.galleryTint),
                              realIcon: realIcon, side: side, glyph: 24)
            } else {
                Group {
                    if case .github? = module.realIcon {
                        NotchGitHubMark()
                            .fill(.white)
                            .frame(width: side * 0.6, height: side * 0.6)
                    } else {
                        SymbolImage(module == .downloads ? "arrow.down.circle.fill" : module.symbol)
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: side, height: side)
                .background(LinearGradient(colors: [shade(toward: 1), shade(toward: 0)],
                                           startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: NotchIconTile.radius(side: side), style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }

    private func shade(toward value: Double) -> Color {
        let tint = module.galleryTint
        return Color(.sRGB, red: tint.red + (value - tint.red) * 0.12,
                     green: tint.green + (value - tint.green) * 0.12,
                     blue: tint.blue + (value - tint.blue) * 0.12, opacity: 1)
    }
}

private struct SelectorCard: View {
    let module: NotchModule
    let current: NotchModule
    let language: AppLanguage

    var body: some View {
        let open = module == current
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 4) {
            NotchIconTile(symbol: module.symbol, tint: NotchIconTile.colour(module.galleryTint),
                          realIcon: module.realIcon, side: 28, glyph: 13)
            Text(module.galleryTitle(language))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .frame(height: 16, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .frame(height: SelectorVariantsRender.cardHeight, alignment: .topLeading)
        .background(.white.opacity(open ? 0.16 : 0.07), in: shape)
        .overlay(shape.strokeBorder(.white.opacity(open ? 0.6 : 0.1), lineWidth: 1))
    }
}
