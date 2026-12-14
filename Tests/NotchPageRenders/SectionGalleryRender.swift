// SPDX-License-Identifier: GPL-3.0-or-later
//
// The section gallery (⌘K) as the island draws it: NotchSectionGallery, the
// view NotchSectionsView mounts, with the header the island puts over it
// ("‹ Go to…" and the search). Thirteen sections, Sessions open and chosen by
// the keyboard, in Spanish, on a spacious island beside a 14-inch MacBook
// Pro's camera, as on the 14-12 screenshot. The service keeps its list of
// sections private, so the gallery is given them as NotchSectionsView would.
//
// Besides the picture, the checks read its pixels: the open page's name sits
// on a white pill and its square wears the white ring, and no other does.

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

    static func run(style: NotchIconStyle = .flat, name: String = "selector") {
        let columns = geometry.sectionColumns
        let visible = geometry.sectionRows(count: modules.count)
        let height = geometry.contentSize(for: geometry.sectionPickerSize(count: modules.count)).height
        PageRender.expect(geometry.contentWidth == PageRender.contentWidth,
                          "gallery: the geometry's page is the rendered one (\(geometry.contentWidth) pt)")
        PageRender.expect(columns == 7 && visible == 2, "gallery: seven columns and two rows on a spacious island")
        guard let image = PageRender.render(name, height: height, page: {
            gallery(columns: columns, visible: visible).environment(\.notchIconStyle, style)
        })
        else { return }
        print("hecho \(name) alto_isla_pt=\(image.height / 2) alto_pagina_pt=\(Int(height)) columnas=\(columns) filas=\(visible)")
        let pixels = Pixels(image)
        let cell = (PageRender.contentWidth - CGFloat(columns - 1) * NotchLayout.sectionColumnSpacing) / CGFloat(columns)
        var pills: [NotchModule] = [], rings: [NotchModule] = []
        for (index, module) in modules.enumerated() {
            let left = NotchLayout.horizontalInset + CGFloat(index % columns) * (cell + NotchLayout.sectionColumnSpacing)
            let top = pageTop + CGFloat(index / columns) * (NotchLayout.sectionTileHeight + NotchLayout.sectionSpacing)
            let middle = left + cell / 2
            let iconTop = top + NotchLayout.sectionIconTop
            let nameTop = iconTop + NotchLayout.sectionIconSide + 5
            // Just left of where the bold name would start: a pill's padding
            // fills it with white; elsewhere it is the island's black.
            let bold = NSFont.systemFont(ofSize: 12, weight: .bold)
            let nameWidth = (module.galleryTitle(language) as NSString).size(withAttributes: [.font: bold]).width
            let band = CGRect(x: middle - nameWidth / 2 - 5.5, y: nameTop + 4, width: 4, height: 7)
            let white = pixels.share(in: band) { $0.min() ?? 0 >= 245 }
            // The ring's left side, between the square and the column's edge.
            let ringSide = CGRect(x: middle - NotchLayout.sectionIconSide / 2 - 3, y: iconTop + 20, width: 1.5, height: 16)
            let ring = pixels.share(in: ringSide) { $0.min() ?? 0 >= 200 }
            print("hecho \(name) celda \(module.rawValue) «\(module.galleryTitle(language))» blanco_nombre=\(String(format: "%.2f", white)) "
                  + "aro=\(String(format: "%.2f", ring))")
            if white >= 0.5 { pills.append(module) }
            if ring >= 0.5 { rings.append(module) }
        }
        PageRender.expect(pills == [current], "\(name): only the open page's name is on a white pill: \(pills)")
        PageRender.expect(rings == [current], "\(name): only the keyboard's choice wears the white ring: \(rings)")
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
