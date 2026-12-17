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
        // Liquid Glass does not draw off screen (it renders flat grey), so only the drawn glass is shown.
        for (name, glass) in [("selector-b-vidrio-dibujado", false)] {
            PageRender.render(name, height: height, page: {
                page(SelectorGrid(modules: modules, columns: columns, cellWidth: cellWidth,
                                  columnSpacing: spacing, rowSpacing: NotchLayout.sectionSpacing) { module in
                    SelectorRoundCell(module: module, open: module == current, realGlass: glass)
                })
            })
        }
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


/// Control Center's button, as in macOS 26 and the iOS controls gallery: a
/// glass circle lit along its edge with a bold white glyph; the chosen one is
/// a white circle with a blue glyph. The name sits under it, small and grey.
private struct SelectorRoundCell: View {
    let module: NotchModule
    let open: Bool
    /// The system's Liquid Glass; otherwise the glass is drawn.
    var realGlass = false

    var body: some View {
        let side: CGFloat = 50
        let ink = open ? Color.accentColor : .white
        VStack(spacing: 5) {
            Group {
                if case .github? = module.realIcon {
                    NotchGitHubMark().fill(ink).frame(width: 21, height: 21)
                } else {
                    SymbolImage(module.symbol).font(.system(size: 21, weight: .semibold)).foregroundStyle(ink)
                }
            }
            .frame(width: side, height: side)
            .background { circle }
            .frame(width: NotchLayout.sectionIconSide, height: NotchLayout.sectionIconSide)
            .padding(.top, NotchLayout.sectionIconTop)
            Text(module.galleryTitle(SelectorVariantsRender.language))
                .font(.system(size: 11, weight: open ? .semibold : .regular))
                .foregroundStyle(.white.opacity(open ? 1 : 0.66))
                .lineLimit(1)
                .minimumScaleFactor(10 / 11)
                .allowsTightening(true)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, -NotchLayout.sectionColumnSpacing / 2)
                .frame(height: NotchLayout.sectionTileHeight - NotchLayout.sectionIconTop - NotchLayout.sectionIconSide - 5)
        }
        .frame(height: NotchLayout.sectionTileHeight, alignment: .top)
    }

    @ViewBuilder private var circle: some View {
        if open {
            Circle().fill(.white)
        } else if realGlass, #available(macOS 26, *) {
            Circle().fill(.white.opacity(0.08)).glassEffect(.regular, in: .circle)
        } else {
            // Light catches the top edge and, fainter, the bottom one.
            Circle().fill(LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom))
                .overlay(Circle().strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(0.42), location: 0),
                                                                      .init(color: .white.opacity(0.06), location: 0.5),
                                                                      .init(color: .white.opacity(0.2), location: 1)],
                                                              startPoint: .top, endPoint: .bottom), lineWidth: 1))
        }
    }
}
