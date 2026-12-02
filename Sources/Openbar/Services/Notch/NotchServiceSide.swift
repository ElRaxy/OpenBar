// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// The island standing on a left or right edge (NotchEdge): the closed
/// island upright, as long as what it stacks (NotchSideContent), its pages
/// as at the top but longer by the shape's ends, which they keep clear of.
extension NotchService {
    /// The closed island stands upright on a side edge; pages, notices and
    /// previews open out of it as they would at the top.
    var showsSideStrip: Bool {
        geometry.edge.isSide && !fullscreenCompact && captureControls == nil && !expanded && !dragPlaceholder
            && notice == nil && !peeking
    }

    /// The island's size on screen on a side edge, or nil at the top.
    var sideSurfaceSize: CGSize? {
        guard geometry.edge.isSide, !sideMeasuring else { return nil }
        guard showsSideStrip else {
            // A page keeps the size it has at the top, longer along the edge
            // by the shape's ends, so what it shows clears them.
            sideMeasuring = true
            defer { sideMeasuring = false }
            var size = surfaceSize
            size.height += geometry.sideAlongInset * 2
            return size
        }
        let figures = NotchSideFigures.current()
        let resting = NotchSideContent.size(activity: compactActivity, idle: idleContent, geometry: geometry, figures: figures)
        let size = showsCompactActivityPicker
            ? NotchSidePicker.size(strip: resting, choices: compactActivities.count, geometry: geometry)
            : resting
        // The pointer swells the strip a little, upright as at the top.
        return hoverEmphasized && !showsCompactActivityPicker
            ? CGSize(width: size.width + 3, height: size.height + 10) : size
    }

    /// Where the island stands, read with the rest of its preferences.
    static func sideGeometry(for screen: NSScreen, edge: NotchEdge) -> NotchGeometry {
        NotchGeometry.side(edge, screen: screen.frame, visibleFrame: screen.visibleFrame,
                           scale: screen.backingScaleFactor, offset: NotchEdge.sideOffset(),
                           layout: NotchSize(rawValue: UserDefaults.standard.string(forKey: DefaultsKey.notchSize) ?? "") ?? .spacious,
                           customWidth: UserDefaults.standard.double(forKey: DefaultsKey.notchCustomWidth),
                           customHeight: UserDefaults.standard.double(forKey: DefaultsKey.notchCustomHeight),
                           silhouette: NotchSilhouette.current(), capsuleFit: NotchCapsuleFit.current(),
                           shapeFit: NotchShapeFit.current())
    }
}
