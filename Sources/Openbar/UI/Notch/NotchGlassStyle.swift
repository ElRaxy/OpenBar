// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// The island style a preview asks for, ahead of the saved one. Settings
/// draws the Classic and the Glass gallery side by side whatever is chosen.
private struct NotchIslandStyleOverrideKey: EnvironmentKey {
    static let defaultValue: NotchIslandStyle? = nil
}

extension EnvironmentValues {
    var notchIslandStyleOverride: NotchIslandStyle? {
        get { self[NotchIslandStyleOverrideKey.self] }
        set { self[NotchIslandStyleOverrideKey.self] = newValue }
    }
}

/// The island style in force for a view: a preview's own, else the saved one.
struct NotchIslandLook: DynamicProperty {
    @AppStorage(DefaultsKey.notchIslandStyle) private var stored = NotchIslandStyle.standard.rawValue
    @AppStorage(DefaultsKey.notchLiquidGlassEnabled) private var liquidGlass = false
    @Environment(\.notchIslandStyleOverride) private var override
    @Environment(\.notchGlassSurface) private var glassSurface
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var style: NotchIslandStyle { override ?? NotchIslandStyle(stored: stored) }
    var isGlass: Bool { style == .glass }

    /// macOS 26's Liquid Glass draws the island: its own lenses keep
    /// precedence there, as they do in NotchControlSurface.
    var liquidGlassIsland: Bool {
        if glassSurface { return true }
#if compiler(>=6.2)
        if #available(macOS 26, *), liquidGlass, !reduceTransparency { return true }
#endif
        return false
    }

    /// Cards, wells and section tiles take the Glass rim and shadow unless
    /// Liquid Glass already draws the island, so the island never stacks two
    /// kinds of glass, nor mixes lit tiles with plain cards.
    var drawsGlassSurfaces: Bool { isGlass && !liquidGlassIsland }
}

/// The Glass recipe shared with Windows and Linux
/// (windows/src/island/views/section-tiles.css).
enum NotchGlass {
    /// #f8f5f5, the rim's light and the colour of a Glass tile's icon.
    static let light = Color(.sRGB, red: 0.973, green: 0.961, blue: 0.961, opacity: 1)
    static let shadowOpacity = 0.33
    /// The keyboard's tile: 50 % white keeps a 3:1 contrast against the pane.
    static let highlightStroke = 0.5
    static let focusStroke = 0.63
    /// The visible tile sits this far inside its cell, so neighbours read apart.
    static let tileInset = EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4)
    static let labeledTileInset = EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)
    /// A tile without names rounds by this share of its shorter side.
    static let tileRoundness: CGFloat = 0.36
    /// A tile with names and shortcuts keeps more of its corners for text.
    static let labeledTileRadius: CGFloat = 22
    static let hoverScale: CGFloat = 0.982
    static let pressScale: CGFloat = 0.959
}

/// A rounded rectangle whose corner is a share of its shorter side, or a
/// fixed radius. CSS's `border-radius: 36%` is per axis and would make an
/// ellipse of a wide tile; Windows and Linux round by 36 % of the shorter
/// side too, so both draw the same squircle.
struct NotchTileShape: InsettableShape {
    var roundness: CGFloat? = NotchGlass.tileRoundness
    var radius: CGFloat = NotchGlass.labeledTileRadius
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let frame = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard frame.width > 0, frame.height > 0 else { return Path() }
        let corner = roundness.map { min(frame.width, frame.height) * $0 } ?? radius
        return RoundedRectangle(cornerRadius: min(corner, min(frame.width, frame.height) / 2), style: .continuous)
            .path(in: frame)
    }

    func inset(by amount: CGFloat) -> NotchTileShape {
        var shape = self
        shape.insetAmount += amount
        return shape
    }
}

/// The lit edge of a Glass surface: a thin bright rim and a softer glow just
/// inside the shape, strongest at the top-left and fading toward the
/// bottom-right, like light falling on a pane. Reduce Transparency trades the
/// glow for a plain line; Increase Contrast for a firm one.
struct NotchGlassRim<S: InsettableShape>: View {
    let shape: S
    /// Small chips keep only the thin rim; the soft glow would fill them.
    var compact = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Group {
            if contrast == .increased {
                shape.strokeBorder(.white.opacity(0.5), lineWidth: 0.75)
            } else if reduceTransparency {
                shape.strokeBorder(.white.opacity(0.18), lineWidth: 1)
            } else {
                ZStack {
                    shape.stroke(NotchGlass.light.opacity(0.5), lineWidth: 2).blur(radius: 1)
                    if !compact {
                        shape.stroke(NotchGlass.light.opacity(0.3), lineWidth: 8).blur(radius: 4)
                    }
                }
                .clipShape(shape)
                .mask { GeometryReader { NotchGlassRim.fade(in: $0.size) } }
                .opacity(0.9)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// CSS's `linear-gradient(150deg, …)`, measured on the real size so a
    /// wide card lights its top edge rather than its left side.
    static func fade(in size: CGSize) -> LinearGradient {
        let angle = 150.0 * Double.pi / 180
        let dx = sin(angle), dy = -cos(angle)
        let width = max(size.width, 1), height = max(size.height, 1)
        let length = abs(width * dx) + abs(height * dy)
        let half = CGSize(width: dx * length / 2 / width, height: dy * length / 2 / height)
        return LinearGradient(stops: [
            .init(color: .black, location: 0.18),
            .init(color: .black.opacity(0.667), location: 0.34),
            .init(color: .black.opacity(0.267), location: 0.65),
            .init(color: .black.opacity(0.2), location: 0.82),
        ], startPoint: UnitPoint(x: 0.5 - half.width, y: 0.5 - half.height),
           endPoint: UnitPoint(x: 0.5 + half.width, y: 0.5 + half.height))
    }
}

/// A shadow cast only outside its shape, as CSS's `box-shadow` is, so a
/// nearly clear card still drops one.
struct NotchGlassShadow<S: Shape>: View {
    let shape: S
    var body: some View {
        shape.fill(.black)
            .shadow(color: .black.opacity(NotchGlass.shadowOpacity), radius: 3, x: 0, y: 3)
            .mask(NotchOutside(shape: shape).fill(style: FillStyle(eoFill: true)))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Everything around a shape, and a little past its frame, for the shadow's mask.
private struct NotchOutside<S: Shape>: Shape {
    let shape: S
    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -16, dy: -16))
        path.addPath(shape.path(in: rect))
        return path
    }
}

/// A card's, a well's or a chip's fill, with the Glass rim and shadow when
/// the island wears Glass. A clear fill stays clear in both styles.
struct NotchSurfaceFill<S: InsettableShape, Fill: ShapeStyle>: ViewModifier {
    let fill: Fill
    let shape: S
    var visible = true
    var compact = false
    /// Cards drop a shadow; small shapes and wells wear only the rim, as on
    /// Windows and Linux (--n-glass-inner).
    var drop = true
    private let look = NotchIslandLook()

    func body(content: Content) -> some View {
        content.background {
            if look.drawsGlassSurfaces && visible {
                ZStack {
                    if drop && !compact { NotchGlassShadow(shape: shape) }
                    shape.fill(fill)
                    NotchGlassRim(shape: shape, compact: compact)
                }
            } else {
                shape.fill(fill)
            }
        }
    }
}

extension View {
    /// A white fill at `opacity` in `shape`; in Glass also its rim, and a
    /// card's shadow unless `drop` is off (a well) or the shape is `compact`.
    /// A fill of zero, a control at rest with no plate, stays bare.
    func notchSurface<S: InsettableShape>(_ opacity: Double, in shape: S, compact: Bool = false,
                                          drop: Bool = true) -> some View {
        modifier(NotchSurfaceFill(fill: Color.white.opacity(opacity), shape: shape,
                                  visible: opacity > 0, compact: compact, drop: drop))
    }

    /// Any fill, such as a state colour, in `shape`; in Glass also its rim and shadow.
    func notchSurface<S: InsettableShape, Fill: ShapeStyle>(_ fill: Fill, in shape: S, compact: Bool = false,
                                                            drop: Bool = true) -> some View {
        modifier(NotchSurfaceFill(fill: fill, shape: shape, compact: compact, drop: drop))
    }

    /// Only the Glass rim and shadow, for a surface that paints its own fill.
    /// `active` keeps a view shared with the menu bar's panels bare there.
    func notchGlassEdge<S: InsettableShape>(in shape: S, compact: Bool = false, active: Bool = true) -> some View {
        modifier(NotchGlassEdge(shape: shape, compact: compact, active: active))
    }
}

struct NotchGlassEdge<S: InsettableShape>: ViewModifier {
    let shape: S
    var compact = false
    var active = true
    private let look = NotchIslandLook()

    func body(content: Content) -> some View {
        if active && look.drawsGlassSurfaces {
            // Under the content, over whatever fill the surface lays beneath.
            content.background {
                ZStack {
                    if !compact { NotchGlassShadow(shape: shape) }
                    NotchGlassRim(shape: shape, compact: compact)
                }
            }
        } else {
            content
        }
    }
}

/// A Glass section tile gives under the pointer and settles further when
/// pressed, without the lift and wash of the island's other buttons.
struct NotchGlassTileButtonStyle: ButtonStyle {
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1
                         : configuration.isPressed ? NotchGlass.pressScale : (hovered && enabled ? NotchGlass.hoverScale : 1))
            .opacity(enabled ? 1 : 0.4)
            .animation(reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: configuration.isPressed ? 0.15 : 0.26),
                       value: configuration.isPressed)
            .animation(reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.26), value: hovered)
            .onHover {
                hovered = $0
                if enabled { ($0 ? NSCursor.pointingHand : NSCursor.arrow).set() }
            }
            .onDisappear { if hovered { NSCursor.arrow.set() } }
    }
}
