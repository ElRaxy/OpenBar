// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreGraphics
import Foundation

/// The island can stand on the left or right edge of a display. Closed, it
/// stands upright and stacks what it shows down its middle, as on Windows and
/// Linux (windows/src/island/geometry.ts): never too thin for a figure at the
/// display's scale, never closer to its outline than `across`, clear of a
/// notch's shoulders and rounded corners, and as long as Shape fit's width.
enum NotchSideLayoutTests {
    static func run(_ suite: TestSuite) {
        preferenceContracts(suite)
        thicknessContracts(suite)
        placementContracts(suite)
        frameContracts(suite)
        lengthContracts(suite)
        readingContracts(suite)
    }

    private static let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private static let visible = CGRect(x: 0, y: 70, width: 1512, height: 880)

    static func geometry(_ edge: NotchEdge, silhouette: NotchSilhouette = .notch, scale: CGFloat = 2,
                         offset: CGFloat = 0.5, shapeFit: NotchShapeFit = .standard,
                         capsuleFit: NotchCapsuleFit = .zero) -> NotchGeometry {
        NotchGeometry.side(edge, screen: screen, visibleFrame: visible, scale: scale, offset: offset,
                           silhouette: silhouette, capsuleFit: capsuleFit, shapeFit: shapeFit)
    }

    private static func preferenceContracts(_ suite: TestSuite) {
        suite.run("Side edge preferences default to the top, the middle and moving figures") {
            let defaults = UserDefaults(suiteName: "com.openbar.tests.side-edge-\(UUID().uuidString)")!
            suite.expect(NotchEdge.current(in: defaults) == .top, "a new install keeps the island at the top")
            suite.expect(NotchEdge.sideOffset(in: defaults) == 0.5, "a side island starts in the middle")
            suite.expect(NotchSideFigures.current(in: defaults) == .moving, "figures move by default")
            defaults.set("bottom", forKey: DefaultsKey.notchEdge)
            defaults.set("dancing", forKey: DefaultsKey.notchSideFigures)
            defaults.set(7.0, forKey: DefaultsKey.notchSideOffset)
            suite.expect(NotchEdge.current(in: defaults) == .top, "an edge not offered reads as the top")
            suite.expect(NotchSideFigures.current(in: defaults) == .moving, "an unknown figure mode reads as moving")
            suite.expect(NotchEdge.sideOffset(in: defaults) == 1, "an offset past the end is kept at the end")
            suite.expect(Defaults.registeredDefaults[DefaultsKey.notchEdge] as? String == "top",
                         "the edge is registered at the top")
            let exported = Set(SettingsBackupSupport.exportKeys())
            for key in [DefaultsKey.notchEdge, DefaultsKey.notchSideOffset, DefaultsKey.notchSideFigures] {
                suite.expect(exported.contains(key), "\(key) is part of a settings backup")
            }
            suite.expect(NotchEdge.left.local(CGSize(width: 40, height: 120)) == CGSize(width: 120, height: 40)
                         && NotchEdge.top.local(CGSize(width: 40, height: 120)) == CGSize(width: 40, height: 120),
                         "a side edge sees an upright strip as long along it and thin away from it")
        }
    }

    private static func thicknessContracts(_ suite: TestSuite) {
        suite.run("A side strip is never thinner than a figure with even room needs, at any scale") {
            for scale in [1.0, 1.25, 1.5, 1.75, 2, 2.5, 3] as [CGFloat] {
                let least = NotchSideLayout.thickness(base: 0, scale: scale)
                let pixel = NotchSideLayout.figurePixel(scale: scale) / scale
                suite.expect(least >= NotchSideLayout.figureColumns * pixel + NotchSideLayout.across * 2,
                             "room for a figure at \(scale)x")
                suite.expect(least <= NotchSideLayout.maxThickness, "at most 64 at \(scale)x")
                suite.expect(NotchSideLayout.thickness(base: 60, scale: scale) == max(least, 60),
                             "Shape fit only ever thickens it at \(scale)x")
                suite.expect(NotchSideLayout.thickness(base: 200, scale: scale) == NotchSideLayout.maxThickness,
                             "and never past 64 at \(scale)x")
            }
            let thin = geometry(.left, scale: 1.25, shapeFit: NotchShapeFit(height: 20))
            suite.expect(thin.stripHeight == NotchSideLayout.thickness(base: 20, scale: 1.25),
                         "a 20-point notch is thickened on a side edge")
            let capsule = geometry(.right, silhouette: .capsule, scale: 2)
            let gap = capsule.floatingGap ?? -1
            suite.expect(gap >= 0 && capsule.stripHeight - gap * 2 >= NotchSideLayout.thickness(base: 0, scale: 2),
                         "a capsule's body is thickened, its float kept")
            suite.expect(!geometry(.left).isNotched, "a side edge has no camera to wrap")
        }
    }

    private static func placementContracts(_ suite: TestSuite) {
        suite.run("A side island is flush with its edge and stands where it was dragged") {
            let strip = CGSize(width: 140, height: 44) // along × away
            let left = geometry(.left).frame(for: strip)
            let right = geometry(.right).frame(for: strip)
            suite.expect(left.minX == screen.minX && left.width == 44 && left.height == 140, "flush with the left edge, upright")
            suite.expect(right.maxX == screen.maxX && right.width == 44, "flush with the right edge")
            let top = geometry(.left, offset: 0).frame(for: strip)
            let bottom = geometry(.left, offset: 1).frame(for: strip)
            let resting = geometry(.left).restingSize(showsContent: false).width
            suite.expect(abs(top.midY - (visible.maxY - resting / 2)) < 0.5, "at 0 it stands at the top of its room")
            suite.expect(abs(bottom.midY - (visible.minY + resting / 2)) < 0.5, "at 1 at the bottom, above the Dock")
            let open = geometry(.right).frame(for: CGSize(width: 480, height: 400))
            suite.expect(abs(open.midY - right.midY) < 0.5 && open.width == 400 && open.maxX == screen.maxX,
                         "a page opens out of the edge, centred on the strip")
            let g = geometry(.right)
            suite.expect(g.contains(CGPoint(x: screen.maxX - 1, y: right.midY), in: strip)
                         && !g.contains(CGPoint(x: screen.maxX - 60, y: right.midY), in: strip),
                         "the pointer finds the strip at the edge, not beside it")
            suite.expect(g.safeContentTop == NotchLayout.bottomInset && g.laysOutAsCapsule,
                         "a page on a side edge keeps even margins, with no camera to clear")
        }
    }

    private static func frameContracts(_ suite: TestSuite) {
        suite.run("What a side strip shows keeps its room from shoulders and rounded corners") {
            for silhouette in [NotchSilhouette.notch, .capsule] {
                for shoulder in [0.0, 100, 300] {
                    for roundness in [0.0, 100, 200] {
                        let g = geometry(.right, silhouette: silhouette,
                                         shapeFit: NotchShapeFit(height: 64, roundness: roundness, shoulderWidth: shoulder))
                        let frame = NotchSideLayout.frame(length: 300, depth: g.stripHeight, geometry: g, scale: 2)
                        let label = "\(silhouette) shoulders \(shoulder) roundness \(roundness)"
                        suite.expect(frame.inner == frame.body.thickness - NotchSideLayout.across * 2, "\(label): even room across")
                        suite.expect(frame.end >= frame.body.ends + NotchSideLayout.across, "\(label): past the shoulders")
                        let r = max(0, frame.body.farRadius - NotchSideLayout.across)
                        let along = frame.end - frame.body.ends - NotchSideLayout.across
                        let across = frame.inner / 2 - (frame.body.thickness / 2 - NotchSideLayout.across - r)
                        if r > 0 && across > 0 {
                            let distance = (pow(max(0, r - along), 2) + pow(across, 2)).squareRoot()
                            suite.expect(distance <= r + 0.01, "\(label): clear of the rounded corner")
                        }
                        let devicePixels = frame.pixel * 2
                        suite.expect(abs(devicePixels - devicePixels.rounded()) < 0.001
                                     && frame.pixel * NotchSideLayout.figureColumns <= frame.inner + 0.001,
                                     "\(label): figures in whole device pixels, inside the room")
                    }
                }
            }
        }
    }

    private static func lengthContracts(_ suite: TestSuite) {
        suite.run("Shape fit's width sets a side strip's length; content never cut short") {
            var last: CGFloat = 0
            for width in [100.0, 135, 235, 400] {
                let g = geometry(.left, shapeFit: NotchShapeFit(width: width))
                let size = NotchSideLayout.stripSize(content: 60, geometry: g)
                suite.expect(size.height >= width && size.height > last, "width \(width) lengthens the strip")
                suite.expect(size.width == g.stripHeight, "as thick as the strip")
                last = size.height
            }
            let short = geometry(.left, shapeFit: NotchShapeFit(width: 100))
            suite.expect(NotchSideLayout.stripSize(content: 500, geometry: short).height > 500, "long content lengthens it")
            let narrow = NotchSideLayout.stripSize(content: 10, geometry: geometry(.left, silhouette: .capsule,
                                                                                   capsuleFit: NotchCapsuleFit(width: -40, height: 0, drop: 0)))
            let wide = NotchSideLayout.stripSize(content: 10, geometry: geometry(.left, silhouette: .capsule,
                                                                                 capsuleFit: NotchCapsuleFit(width: 40, height: 0, drop: 0)))
            suite.expect(wide.height > narrow.height, "Capsule fit's width does the same")
        }
    }

    private static func readingContracts(_ suite: TestSuite) {
        suite.run("A side reading stands in lines and shrinks to fit across") {
            suite.expect(NotchSideLayout.readingLength("12:34", size: 12) == 2 * (12 * NotchSideLayout.line).rounded(.up),
                         "two lines for minutes and seconds")
            suite.expect(NotchSideLayout.readingLength("1:02:03", size: 12) > NotchSideLayout.readingLength("12:34", size: 12),
                         "an hour adds a line")
            suite.expect(NotchSideLayout.fittedSize("12.4k", size: 13, width: 20) < 13, "a long word shrinks")
            suite.expect(NotchSideLayout.fittedSize("12", size: 13, width: 40) == 13, "a short one keeps its size")
            suite.expect(NotchSideLayout.fittedSize("100000000", size: 13, width: 4) == 8, "never below 8")
        }
    }
}
