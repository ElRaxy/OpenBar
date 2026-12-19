// SPDX-License-Identifier: GPL-3.0-or-later
//
// Keep Sessions open in both pictures. A different keyboard choice in the
// second picture distinguishes the moving disc from the open page's ring.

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
        render("selector", collapsed: true, highlighted: current)
        render("selector-abierta", collapsed: false, highlighted: .camera)
        render("selector-paginas", collapsed: false, highlighted: .camera, sections: NotchModule.allCases,
               island: NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                                     cameraWidth: PageRender.cameraWidth, layout: .custom,
                                     customWidth: Double(geometry.expandedWidth), customHeight: 260))
        render("selector-sin-transparencia", collapsed: true, highlighted: current, opaque: true)
        dotClicks()
    }

    private static func render(_ name: String, collapsed: Bool, highlighted: NotchModule,
                               sections: [NotchModule] = modules, opaque: Bool = false,
                               island geometry: NotchGeometry = geometry) {
        let columns = geometry.sectionColumns
        let cells = NotchSectionCell.cells(sections: sections, open: current, columns: columns,
                                           collapsed: collapsed, searching: false)
        let visible = geometry.sectionRows(count: cells.count)
        let height = geometry.contentSize(for: geometry.sectionPickerSize(count: cells.count)).height
        PageRender.expect(geometry.contentWidth == PageRender.contentWidth,
                          "gallery: the geometry's page is the rendered one (\(geometry.contentWidth) pt)")
        PageRender.expect(columns == 7 && visible == (collapsed ? 1 : 2), "\(name): seven columns and complete rows")
        PageRender.expect(cells.last == (collapsed ? .more : .less), "\(name): ends with the fold button")
        guard let image = PageRender.render(name, height: height, page: {
            gallery(cells: cells, columns: columns, visible: visible, highlighted: highlighted)
                .environment(\._accessibilityReduceTransparency, opaque)
        }) else { return }
        print("hecho \(name) alto_isla_pt=\(image.height / 2) alto_pagina_pt=\(Int(height)) columnas=\(columns) filas=\(visible)")
        let pixels = Pixels(image)
        let gap = NotchLayout.sectionColumnSpacing
        let step = (PageRender.contentWidth + gap) / CGFloat(columns)
        let pitch = NotchLayout.sectionPitch
        var discs: [NotchSectionCell] = [], rings: [NotchSectionCell] = [], coloured: [NotchSectionCell] = []
        // Rows past the visible ones wait below, clipped.
        for (index, cell) in cells.enumerated() where index / columns < visible {
            let x = NotchLayout.horizontalInset + (CGFloat(index % columns) + 0.5) * step - gap / 2
            let y = pageTop + CGFloat(index / columns) * pitch + NotchLayout.sectionIconSide / 2
            let band = CGRect(x: x - 8, y: y - 21, width: 16, height: 5)
            if pixels.share(in: band, { ($0.min() ?? 0) >= 235 }) >= 0.95 {
                discs.append(cell)
            } else {
                let glass = pixels.share(in: band) { ($0.min() ?? 0) >= 20 && ($0.max() ?? 0) < 150 }
                PageRender.expect(glass > 0.95, "\(name): unselected circles have visible glass")
            }
            // The ring's left side, 26.5 to 28 pt out, past the circle's 25 pt edge; a column may sit half a point off.
            let ring = CGRect(x: x - 28.5, y: y - 4, width: 2.5, height: 8)
            if pixels.share(in: ring, { ($0.min() ?? 0) >= 180 }) >= 0.3 { rings.append(cell) }
            // Only the chosen glyph may carry the accent, never its glass.
            let box = CGRect(x: x - 25, y: y - 25, width: 50, height: 50)
            let regions = cell == .section(highlighted) ? [
                CGRect(x: x - 25, y: y - 25, width: 50, height: 8),
                CGRect(x: x - 25, y: y + 17, width: 50, height: 8),
                CGRect(x: x - 25, y: y - 17, width: 8, height: 34),
                CGRect(x: x + 17, y: y - 17, width: 8, height: 34)
            ] : [box]
            for region in regions {
                let grey = pixels.share(in: region) { ($0.max() ?? 0) - ($0.min() ?? 0) <= 10 }
                if grey < 0.99 { coloured.append(cell) }
            }
            if cell == .section(highlighted) {
                checkPill(pixels, module: highlighted, center: x, top: pageTop + height - NotchLayout.sectionNameHeight)
            }
        }
        PageRender.expect(discs == [.section(highlighted)], "\(name): only the highlighted circle is white: \(discs)")
        let openShown = (cells.firstIndex(of: .section(current)) ?? .max) / columns < visible
        PageRender.expect(rings == (openShown ? [.section(current)] : []),
                          "\(name): only the open page wears the ring: \(rings)")
        PageRender.expect(coloured.isEmpty, "\(name): every circle is neutral: \(coloured)")
        let rows = (cells.count + columns - 1) / columns
        checkDots(pixels, name: name, positions: rows - visible + 1)
        if opaque { checkDrawnGlass(pixels, name: name, step: step, gap: gap) }
    }

    /// Clicks on the real gallery: the second dot answers 11 pt out on every side.
    static func dotClicks() {
        final class Rows { var last: Int? }
        let rows = Rows(), width = PageRender.contentWidth, inset = NotchLayout.horizontalInset
        let cells = NotchSectionCell.cells(sections: NotchModule.allCases, open: current, columns: 7,
                                           collapsed: false, searching: false)
        let gallery = NotchSectionGallery(cells: cells, count: cells.count, columns: 7, visibleRows: 2, firstRow: 0,
                                          current: current, highlighted: nil, language: language, highlight: { _ in },
                                          activate: { _ in }, showRow: { rows.last = $0 }, scroll: { _ in },
                                          animateEntrance: false)
        let side = CGSize(width: width + 2 * inset, height: 2 * NotchLayout.sectionPitch + 40)
        let host = HitAreaChecks.FirstClickHost(rootView: gallery.frame(width: width).padding(.horizontal, inset)
            .frame(width: side.width, height: side.height, alignment: .top).background(Color.black))
        host.frame = CGRect(origin: .zero, size: side)
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -30_000, y: -30_000), size: side),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        // The second dot's centre, in window points from the bottom left.
        let dot = CGPoint(x: inset + width + 2 + NotchLayout.sectionIndicatorWidth / 2,
                          y: side.height - (NotchLayout.sectionIndicatorWidth / 2 + NotchHitArea.minimum))
        var missed: [String] = []
        for (dx, dy) in [(0, 0), (11, 0), (-11, 0), (0, 11), (0, -11), (9, 9)] as [(CGFloat, CGFloat)] {
            rows.last = nil
            HitAreaChecks.click(window, at: CGPoint(x: dot.x + dx, y: dot.y + dy))
            if rows.last != 1 { missed.append("\(Int(dx)),\(Int(dy))=\(rows.last.map(String.init) ?? "-")") }
        }
        window.orderOut(nil)
        window.contentView = nil
        print("hecho selector-puntos clics_fallidos=\(missed)")
        PageRender.expect(missed.isEmpty, "gallery: the page dot takes clicks 11 pt out on every side: \(missed)")
    }

    /// The page dots stand 24 pt apart, so each takes clicks over 24 x 24 pt.
    private static func checkDots(_ pixels: Pixels, name: String, positions: Int) {
        let x = NotchLayout.horizontalInset + PageRender.contentWidth + 2 + NotchLayout.sectionIndicatorWidth / 2
        var lit: [Int] = []
        for position in 0..<4 {
            let y = pageTop + NotchLayout.sectionIndicatorWidth / 2 + CGFloat(position) * NotchHitArea.minimum
            if pixels.share(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2), { ($0.min() ?? 0) >= 60 }) > 0.5 {
                lit.append(position)
            }
        }
        print("hecho \(name) puntos=\(lit) posiciones=\(positions)")
        PageRender.expect(lit == (positions > 1 ? Array(0..<positions) : []),
                          "\(name): one dot per resting position, 24 pt apart: \(lit)")
    }

    /// With Reduce Transparency the circles are drawn glass, lighter at the top.
    private static func checkDrawnGlass(_ pixels: Pixels, name: String, step: CGFloat, gap: CGFloat) {
        let x = NotchLayout.horizontalInset + 1.5 * step - gap / 2
        let y = pageTop + NotchLayout.sectionIconSide / 2
        let top = pixels.level(in: CGRect(x: x - 4, y: y - 20, width: 8, height: 3))
        let bottom = pixels.level(in: CGRect(x: x - 4, y: y + 17, width: 8, height: 3))
        print("hecho \(name) vidrio_arriba=\(Int(top)) vidrio_abajo=\(Int(bottom))")
        PageRender.expect(top - bottom >= 10, "\(name): Reduce Transparency draws the glass, light on top")
    }

    private static func checkPill(_ pixels: Pixels, module: NotchModule, center: CGFloat, top: CGFloat) {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let title = module.galleryTitle(language) as NSString
        let width = ceil(title.size(withAttributes: [.font: font]).width) + 24
        let left = NotchLayout.horizontalInset
        let right = left + PageRender.contentWidth
        let x = min(max(center - width / 2, left), right - width)
        let letters = CGRect(x: x + 12, y: top + 5, width: width - 24, height: 12)
        let white = pixels.share(in: letters) { ($0.min() ?? 0) >= 235 }
        PageRender.expect(white > 0.02, "gallery: the highlighted name is white")
        for edge in [x + 4, x + width - 9] {
            let inset = CGRect(x: edge, y: top + 8, width: 5, height: 6)
            let fill = pixels.share(in: inset) { ($0.min() ?? 0) >= 20 && ($0.max() ?? 0) < 120 }
            PageRender.expect(fill > 0.95, "gallery: the name sits on a translucent pill")
        }
        for area in [CGRect(x: left, y: top, width: x - left, height: 22),
                     CGRect(x: x + width, y: top, width: max(0, right - x - width), height: 22)] {
            let extra = pixels.share(in: area) { ($0.min() ?? 0) >= 235 }
            PageRender.expect(extra == 0, "gallery: only the highlighted name is white")
        }
    }

    static func gallery(cells: [NotchSectionCell], columns: Int, visible: Int, highlighted: NotchModule) -> some View {
        NotchSectionGallery(cells: cells, count: modules.count, columns: columns, visibleRows: visible, firstRow: 0,
                            current: current, highlighted: .section(highlighted), language: language,
                            highlight: { _ in }, activate: { _ in }, showRow: { _ in }, scroll: { _ in },
                            animateEntrance: false)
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

    /// The mean of the darkest channel over `rect` (points).
    func level(in rect: CGRect) -> Double {
        var sum = 0, total = 0
        for y in Int(rect.minY * 2)..<Int(rect.maxY * 2) {
            for x in Int(rect.minX * 2)..<Int(rect.maxX * 2) where x >= 0 && y >= 0 && x < width && y < height {
                let index = (y * width + x) * 4
                sum += Int(min(bytes[index], bytes[index + 1], bytes[index + 2]))
                total += 1
            }
        }
        return total == 0 ? 0 : Double(sum) / Double(total)
    }
}
