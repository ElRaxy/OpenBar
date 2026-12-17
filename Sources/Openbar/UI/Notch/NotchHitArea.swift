// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import SwiftUI

/// A control drawn smaller than the 24 × 24 pt a pointer needs (WCAG 2.5.8).
/// Its label takes a margin that answers clicks, and outside the button the
/// layout gives the margin back, so nothing drawn moves. SwiftUI on macOS
/// takes no click outside a button's own frame, so a wider `contentShape` or
/// a larger background alone would not do it.
struct NotchHitArea: Equatable {
    static let minimum: CGFloat = 24
    static let none = NotchHitArea(horizontal: 0, vertical: 0)

    let horizontal: CGFloat
    let vertical: CGFloat

    /// The margins that bring a control drawn `width` × `height` to the
    /// minimum. A glyph without a frame of its own passes the least it can
    /// measure: the margin is given back whole, so only the area depends on it.
    init(width: CGFloat, height: CGFloat) {
        horizontal = max(0, (Self.minimum - width) / 2)
        vertical = max(0, (Self.minimum - height) / 2)
    }

    private init(horizontal: CGFloat, vertical: CGFloat) {
        self.horizontal = horizontal
        self.vertical = vertical
    }
}

extension View {
    /// On a button's label: the margin, all of it taking the click.
    func notchHitMargin(_ area: NotchHitArea) -> some View {
        padding(.horizontal, area.horizontal).padding(.vertical, area.vertical).contentShape(Rectangle())
    }

    /// On the button: the layout gives the margin back.
    func notchHitMarginGivenBack(_ area: NotchHitArea) -> some View {
        padding(.horizontal, -area.horizontal).padding(.vertical, -area.vertical)
    }
}
