// SPDX-License-Identifier: GPL-3.0-or-later
//
// The section gallery (⌘K) as the island draws it: NotchSectionGallery, the
// view NotchSectionsView mounts, with the header the island puts over it
// ("‹ Go to…" and the search). Thirteen sections, Sessions open and chosen by
// the keyboard, in Spanish, on a spacious island beside a 14-inch MacBook
// Pro's camera, as on the 14-12 screenshot. The service keeps its list of
// sections private, so the gallery is given them as NotchSectionsView would.
//
// Besides the picture, the checks read its pixels: only the open page's name
// is white, only the keyboard's choice has a lit square, and no square has a colour.

import AppKit
import SwiftUI

@MainActor
enum SectionGalleryRender {
    /// The default order without clipboard, captures, system, tools, notes, RSS and weather.
    static let modules: [NotchModule] = [.controls, .mixer, .music, .files, .calendar, .notifications, .timer,
                                         .camera, .downloads, .agents, .sessions, .watch, .github]
    static let current: NotchModule = .sessions
    static let language: AppLanguage = .es
    static let geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                                        cameraWidth: PageRender.cameraWidth, layout: .spacious)
    /// Where the page starts in the island: under the header row and its gap.
    static let pageTop = NotchLayout.headerHeight + NotchLayout.spacing

    static func run() {
        let columns = geometry.sectionColumns
        let visible = geometry.sectionRows(count: modules.count)
        let height = geometry.contentSize(for: geometry.sectionPickerSize(count: modules.count)).height
        PageRender.expect(geometry.contentWidth == PageRender.contentWidth,
                          "gallery: the geometry's page is the rendered one (\(geometry.contentWidth) pt)")
        PageRender.expect(columns == 7 && visible == 2, "gallery: seven columns and two rows on a spacious island")
        guard let image = PageRender.render("selector", height: height, page: { gallery(columns: columns, visible: visible) })
        else { return }
        print("hecho selector alto_isla_pt=\(image.height / 2) alto_pagina_pt=\(Int(height)) columnas=\(columns) filas=\(visible)")
        let pixels = Pixels(image)
        let cell = (PageRender.contentWidth - CGFloat(columns - 1) * NotchLayout.sectionColumnSpacing) / CGFloat(columns)
        var whites: [NotchModule] = [], lits: [NotchModule] = [], coloured: [NotchModule] = []
        let side = NotchLayout.sectionIconSide
        for (index, module) in modules.enumerated() {
            let left = NotchLayout.horizontalInset + CGFloat(index % columns) * (cell + NotchLayout.sectionColumnSpacing)
            let top = pageTop + CGFloat(index / columns) * (NotchLayout.sectionTileHeight + NotchLayout.sectionSpacing)
            let middle = left + cell / 2
            let iconTop = top + NotchLayout.sectionIconTop
            let nameTop = iconTop + side + 5
            // The name's letters: white ones reach full white; grey ones stay near 70 %.
            let semibold = NSFont.systemFont(ofSize: 12, weight: .semibold)
            let nameWidth = (module.galleryTitle(language) as NSString).size(withAttributes: [.font: semibold]).width
            let name = CGRect(x: middle - nameWidth / 2, y: nameTop + 1, width: nameWidth, height: 12)
            let white = pixels.share(in: name) { $0.min() ?? 0 >= 235 }
            // A band at the top of the square, above the glyph: the lit square is lighter there.
            let band = CGRect(x: middle - 8, y: iconTop + 4, width: 16, height: 6)
            let lit = pixels.share(in: band) { $0.min() ?? 0 >= 55 }
            let square = CGRect(x: middle - side / 2, y: iconTop, width: side, height: side)
            let grey = pixels.share(in: square) { ($0.max() ?? 0) - ($0.min() ?? 0) <= 10 }
            print("hecho celda \(module.rawValue) «\(module.galleryTitle(language))» blanco_nombre=\(String(format: "%.3f", white)) "
                  + "iluminada=\(String(format: "%.2f", lit)) gris=\(String(format: "%.3f", grey))")
            if white > 0.02 { whites.append(module) }
            if lit >= 0.5 { lits.append(module) }
            if grey < 0.99 { coloured.append(module) }
        }
        PageRender.expect(whites == [current], "gallery: only the open page's name is white: \(whites)")
        PageRender.expect(lits == [current], "gallery: only the keyboard's choice has a lit square: \(lits)")
        PageRender.expect(coloured.isEmpty, "gallery: every square is grey, none has a colour: \(coloured)")
    }

    static func gallery(columns: Int, visible: Int) -> some View {
        NotchSectionGallery(sections: modules, columns: columns, visibleRows: visible, firstRow: 0,
                            current: current, highlighted: current, language: language,
                            select: { _ in }, showRow: { _ in }, scroll: { _ in })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .notchBand(leading: {
                NotchBandBackButton(title: FeatureStrings.notchGallery(language).goTo) {}
            }, trailing: {
                NotchSectionSearch(service: .shared)
            })
    }
}

/// The picture's pixels, read by points at scale 2.
private struct Pixels {
    let width: Int, height: Int
    let bytes: [UInt8]

    init(_ image: CGImage) {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            // The first row in memory is the picture's top, as the layout counts.
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    /// The share of the pixels in `rect` (points) whose RGB passes `test`.
    func share(in rect: CGRect, _ test: ([UInt8]) -> Bool) -> Double {
        var hits = 0, total = 0
        for y in Int(rect.minY * 2)..<Int(rect.maxY * 2) {
            for x in Int(rect.minX * 2)..<Int(rect.maxX * 2) where x >= 0 && y >= 0 && x < width && y < height {
                let index = (y * width + x) * 4
                total += 1
                if test([bytes[index], bytes[index + 1], bytes[index + 2]]) { hits += 1 }
            }
        }
        return total == 0 ? 0 : Double(hits) / Double(total)
    }
}
