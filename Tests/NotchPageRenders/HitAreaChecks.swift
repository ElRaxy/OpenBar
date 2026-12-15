// SPDX-License-Identifier: GPL-3.0-or-later
//
// Where a click lands around a small control, and that growing it to the
// pointer's 24 pt (NotchHitArea) moves nothing drawn. A borderless window far
// off every screen, ordered behind all others and never made key, hosts the
// control; clicks go to it through sendEvent. SwiftUI only answers events in a
// window that is ordered in, and this one cannot be seen or take focus (the
// renders run with activation prohibited).

import AppKit
import SwiftUI

@MainActor
enum HitAreaChecks {
    final class Taps { var last: String? }

    final class FirstClickHost<Root: View>: NSHostingView<Root> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    static let glyphSide: CGFloat = 18
    static let area = NotchHitArea(width: glyphSide, height: glyphSide)
    static let side: CGFloat = 78
    static let vertical: CGFloat = 1000

    static func run() {
        for style in ["plain", "notch"] {
            let bare = clicks(style: style, grown: false)
            let grown = clicks(style: style, grown: true)
            print("hecho zona \(style) glifo=18 sin_margen=\(describe(bare)) con_margen=\(describe(grown))")
            PageRender.expect(bare[8] == "a" && bare[10] == nil,
                              "hit area (\(style)): an 18 pt glyph takes clicks only on itself")
            PageRender.expect(grown[11.5] == "a" && grown[-11.5] == "a" && grown[13] == nil,
                              "hit area (\(style)): NotchHitArea grows it to 24 pt and no further")
            PageRender.expect(grown[vertical] == "a", "hit area (\(style)): the margin answers above and below too")
            let same = pictures(style: style)
            print("hecho zona \(style) tamano_igual=\(same.size) pixeles_iguales=\(same.pixels)")
            PageRender.expect(same.size && same.pixels, "hit area (\(style)): the margin moves nothing drawn")
        }
        let neighbours = clicks(style: "notch", grown: true, neighbour: true)
        print("hecho zona vecinos_a_2pt x+10=\(neighbours[10] ?? "nadie") x+12=\(neighbours[12] ?? "nadie")")
    }

    static func describe(_ hits: [CGFloat: String]) -> String {
        hits.keys.sorted().map { "\($0 == vertical ? "v11.5" : String(describing: $0))=\(hits[$0] ?? "-")" }
            .joined(separator: ",")
    }

    static func button(_ id: String, style: String, grown: Bool, taps: Taps) -> some View {
        let glyph = Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            .frame(width: glyphSide, height: glyphSide)
        let label = Group {
            if grown { glyph.notchHitMargin(area) } else { glyph.contentShape(Rectangle()) }
        }
        return Group {
            if style == "plain" {
                Button { taps.last = id } label: { label }.buttonStyle(.plain)
            } else {
                Button { taps.last = id } label: { label }
                    .buttonStyle(NotchButtonStyle(cornerRadius: 9, hitArea: grown ? area : .none))
            }
        }
        .notchHitMarginGivenBack(grown ? area : .none)
    }

    /// Offsets from the first glyph's centre, in points, and who took each click.
    static func clicks(style: String, grown: Bool, neighbour: Bool = false) -> [CGFloat: String] {
        let taps = Taps()
        let row = HStack(spacing: 2) {
            button("a", style: style, grown: grown, taps: taps)
            if neighbour { button("b", style: style, grown: grown, taps: taps) }
        }
        .padding(.leading, side / 2 - glyphSide / 2)
        let root = row.frame(width: side, height: side, alignment: .leading).background(Color.black)
        let host = FirstClickHost(rootView: root)
        host.frame = CGRect(x: 0, y: 0, width: side, height: side)
        let window = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: side, height: side),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        var hits: [CGFloat: String] = [:]
        let centre = side / 2
        for offset: CGFloat in [0, 8, 10, -11.5, 11.5, 12, 13, 16] {
            taps.last = nil
            click(window, at: CGPoint(x: centre + offset, y: centre))
            hits[offset] = taps.last
        }
        taps.last = nil
        click(window, at: CGPoint(x: centre, y: centre + 11.5))
        hits[vertical] = taps.last
        window.orderOut(nil)
        window.contentView = nil
        return hits
    }

    /// The control with and without its margin beside a word, drawn as the renders draw.
    static func pictures(style: String) -> (size: Bool, pixels: Bool) {
        let taps = Taps()
        func draw(_ grown: Bool) -> (CGSize, Data?) {
            let view = HStack(spacing: 6) {
                button("a", style: style, grown: grown, taps: taps)
                Text("Vecino").font(.system(size: 11))
            }
            .padding(8)
            .background(Color.black)
            let host = NSHostingView(rootView: view)
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)
            rep.map { host.cacheDisplay(in: host.bounds, to: $0) }
            return (host.fittingSize, rep?.tiffRepresentation)
        }
        let (bareSize, barePixels) = draw(false)
        let (grownSize, grownPixels) = draw(true)
        return (bareSize == grownSize, barePixels != nil && barePixels == grownPixels)
    }

    static func click(_ window: NSWindow, at point: CGPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                 clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) else { continue }
            window.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
    }
}
