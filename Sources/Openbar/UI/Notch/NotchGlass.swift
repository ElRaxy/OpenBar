// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import AppKit
import SwiftUI

private struct NotchDesignGlassKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The open island is drawn in the Liquid Glass design (Settings ›
    /// General › Design): what is behind it shows through blurred and dimmed,
    /// and each control on it is a pane of glass of its own.
    var notchDesignGlass: Bool {
        get { self[NotchDesignGlassKey.self] }
        set { self[NotchDesignGlassKey.self] = newValue }
    }
}

/// How lit a pane of glass is. Active is solid white, as Control Center
/// draws a switched-on control; its glyph turns dark.
enum NotchGlassState {
    case idle
    case highlighted
    case active
}

/// A pane of Liquid Glass in `shape`: the system's lensing, rim and press
/// response, over the island's blurred backdrop.
struct NotchGlassPane<S: Shape>: ViewModifier {
    let shape: S
    var state: NotchGlassState = .idle
    var interactive = true
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
#if compiler(>=6.2)
        if #available(macOS 26, *) {
            content
                // The window server lets clicks over clear glass through to
                // the window behind; a fill too faint to see keeps them here.
                .background(Color.black.opacity(0.01), in: shape)
                .glassEffect(glass, in: shape)
                .overlay {
                    if contrast == .increased {
                        shape.stroke(.white.opacity(0.5), lineWidth: 0.75).allowsHitTesting(false)
                    }
                }
        } else {
            content
        }
#else
        content
#endif
    }

#if compiler(>=6.2)
    @available(macOS 26, *)
    private var glass: Glass {
        switch state {
        // A dark tint keeps the panes in Openbar's dark rather than the system's grey.
        case .idle: return .regular.tint(.black.opacity(0.35)).interactive(interactive)
        case .highlighted: return .regular.tint(.white.opacity(0.14)).interactive(interactive)
        case .active: return .regular.tint(.white).interactive(interactive)
        }
    }
#endif
}

/// What is behind a window, blurred and dark, as the open island shows it
/// (a window of its own in Liquid Glass: the tray's sessions panel). The
/// layer is rounded too: SwiftUI's clip does not reach a behind-window blur.
struct NotchGlassBackdrop: NSViewRepresentable {
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        view.wantsLayer = true
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
    }
}

/// A card's quiet white fill on the black island, or a pane of glass in the
/// Liquid Glass design. Only for cards that sit on the island itself: glass
/// can't sample glass, so what sits on a pane keeps its fill.
struct NotchCardFill<S: Shape>: ViewModifier {
    let opacity: Double
    let shape: S
    var state: NotchGlassState = .idle
    @Environment(\.notchDesignGlass) private var designGlass

    func body(content: Content) -> some View {
        if designGlass {
            content.notchGlassPane(shape, state: state, interactive: false)
        } else {
            content.background(.white.opacity(opacity), in: shape)
        }
    }
}

extension View {
    func notchCardFill<S: Shape>(_ opacity: Double, in shape: S, state: NotchGlassState = .idle) -> some View {
        modifier(NotchCardFill(opacity: opacity, shape: shape, state: state))
    }

    func notchGlassPane<S: Shape>(_ shape: S, state: NotchGlassState = .idle, interactive: Bool = true) -> some View {
        modifier(NotchGlassPane(shape: shape, state: state, interactive: interactive))
    }

    /// Panes drawn together share one sampling pass and blend where they meet.
    @ViewBuilder func notchGlassGroup(_ on: Bool, spacing: CGFloat = 0) -> some View {
#if compiler(>=6.2)
        if on, #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else {
            self
        }
#else
        self
#endif
    }
}
