// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// How the island draws the icons of its section gallery and its Tools page.
/// Three looks are on trial beside today's flat squares; once one is chosen
/// the others go, and with them this switch.
enum NotchIconStyle: String, CaseIterable {
    /// Today's look: a flat colour square under a white glyph.
    case flat
    /// The Mac's own app icons where a page stands for an app, and dark app
    /// tiles with a coloured glyph, drawn as macOS draws its dark icons, for the rest.
    case apps
    /// Control Center's dark glass: no colour behind the glyph, a lit edge,
    /// colour only for a tool that is on.
    case glass
    /// Each page keeps its colour, evened out and drawn as an app icon: a
    /// vertical gradient, a lit top edge and a contact shadow.
    case polished
}

private struct NotchIconStyleKey: EnvironmentKey {
    static let defaultValue = NotchIconStyle.flat
}

extension EnvironmentValues {
    var notchIconStyle: NotchIconStyle {
        get { self[NotchIconStyleKey.self] }
        set { self[NotchIconStyleKey.self] = newValue }
    }
}

/// Where a page's or a tool's real icon comes from, for the `apps` look.
enum NotchRealIcon {
    /// The first installed app among these bundle identifiers.
    case app([String])
    case file(String)
    case named(NSImage.Name)
    /// Claude's own mark from its app, drawn as the glyph.
    case claudeMark
    /// GitHub's mark, drawn as the glyph.
    case github

    var isApp: Bool {
        switch self {
        case .app: return true
        case .file(let path): return path.hasSuffix(".app")
        default: return false
        }
    }

    @MainActor private static var images: [String: NSImage?] = [:]

    /// The icon as the Mac draws it, or nil when it is not on this Mac.
    @MainActor var image: NSImage? {
        let key: String
        switch self {
        case .app(let identifiers): key = identifiers.joined(separator: ",")
        case .file(let path): key = path
        case .named(let name): key = name
        case .claudeMark, .github: return nil
        }
        if let found = Self.images[key] { return found }
        let image: NSImage?
        switch self {
        case .app(let identifiers):
            image = identifiers.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
                .first.map { NSWorkspace.shared.icon(forFile: $0.path) }
        case .file(let path):
            image = FileManager.default.fileExists(atPath: path) ? NSWorkspace.shared.icon(forFile: path) : nil
        case .named(let name): image = NSImage(named: name)
        case .claudeMark, .github: image = nil
        }
        Self.images[key] = image
        return image
    }
}

extension NotchModule {
    /// The app a page stands for, when there is one.
    var realIcon: NotchRealIcon? {
        switch self {
        case .controls: return .file("/System/Library/CoreServices/ControlCenter.app")
        case .music: return .app([NotchPreferredPlayer.current() ?? "com.apple.Music", "com.apple.Music"])
        case .captures: return .app(["com.apple.screenshot.launcher"])
        case .files: return .app(["com.apple.finder"])
        case .system: return .app(["com.apple.ActivityMonitor"])
        case .calendar: return .app(["com.apple.iCal"])
        case .timer: return .app(["com.apple.clock"])
        case .camera: return .app(["com.apple.PhotoBooth"])
        case .downloads:
            return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first.map { .file($0.path) }
        case .scratchpad: return .app(["com.apple.Notes"])
        case .agents: return .claudeMark
        case .sessions: return .app([AgentClaudeAppUsage.bundleIdentifier])
        case .weather: return .app(["com.apple.weather"])
        case .github: return .github
        case .mixer, .clipboard, .tools, .notifications, .watch, .rss: return nil
        }
    }
}

extension QuickLauncherItem {
    /// The app a tool stands for, when there is one.
    var realIcon: NotchRealIcon? {
        switch self {
        case .colorPicker: return .app(["com.apple.DigitalColorMeter"])
        case .windowLayout: return .app(["com.apple.exposelauncher"])
        case .media: return .app(["com.apple.Preview"])
        case .uninstaller: return .named(NSImage.trashEmptyName)
        case .screenshot: return .app(["com.apple.screenshot.launcher"])
        case .screenRecorder: return .app(["com.apple.QuickTimePlayerX"])
        case .cameraPreview: return .app(["com.apple.PhotoBooth"])
        case .scratchpad: return .app(["com.apple.Notes"])
        case .keepAwake, .cleaner, .toggles, .micMute, .screenOCR, .clipboard, .cleaning, .homebrew, .urlCleaner:
            return nil
        }
    }
}

/// A page's or a tool's icon in the island's current look.
struct NotchIconTile: View {
    let symbol: String
    /// The page's or the tool's colour; `flat` fills with it as is.
    let tint: Color
    var realIcon: NotchRealIcon?
    let side: CGFloat
    let glyph: CGFloat
    /// The corner of the flat square; the other looks round as app icons do.
    let flatRadius: CGFloat
    /// A tool that is on: the glass look fills it with its colour.
    var active = false
    @Environment(\.notchIconStyle) private var style

    /// macOS draws an app's shape on 80.5 % of its icon (measured on 16 icons).
    static let appShapeShare: CGFloat = 0.805

    static func radius(side: CGFloat, flat: CGFloat, style: NotchIconStyle) -> CGFloat {
        style == .flat ? flat : side * 0.225
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius(side: side, flat: flatRadius, style: style),
                                     style: .continuous)
        Group {
            switch style {
            case .flat:
                SymbolImage(symbol)
                    .font(.system(size: glyph, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: side, height: side)
                    .background(tint, in: shape)
            case .apps:
                if let image = realIcon?.image {
                    // An app's shape sits inside a margin; a folder or the
                    // trash fills its icon, so it is drawn at the tile's size.
                    let drawn = realIcon?.isApp == true ? side / Self.appShapeShare : side
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: drawn, height: drawn)
                        .frame(width: side, height: side)
                } else {
                    appGlyph
                        .frame(width: side, height: side)
                        .background(darkAppBase, in: shape)
                        .overlay(shape.strokeBorder(Self.rim(top: 0.45, bottom: 0.18), lineWidth: side * 0.022))
                }
            case .glass:
                SymbolImage(symbol)
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: glyph, weight: .medium))
                    .foregroundStyle(.white.opacity(0.95))
                    .frame(width: side, height: side)
                    .background(glassBase, in: shape)
                    .overlay(shape.strokeBorder(Self.rim(top: 0.32, bottom: 0.08), lineWidth: 0.5))
            case .polished:
                SymbolImage(symbol)
                    .font(.system(size: glyph * 1.04, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.22), radius: 0.8, y: 0.8)
                    .frame(width: side, height: side)
                    .background(polishedBase, in: shape)
                    .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0)],
                                                       startPoint: .top, endPoint: .center)))
                    .overlay(shape.strokeBorder(Self.rim(top: 0.38, bottom: 0.06), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.45), radius: 1.5, y: 1)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Apps

    /// The glyph on a dark app tile, in the page's colour lifted for the dark,
    /// or the maker's own mark where the page stands for Claude or GitHub.
    @ViewBuilder private var appGlyph: some View {
        switch realIcon {
        case .github:
            NotchGitHubMark()
                .fill(.white)
                .frame(width: side * 0.6, height: side * 0.6)
        case .claudeMark:
            if case .template(let mark)? = AgentMarks.mark(for: .claude) {
                Image(nsImage: mark)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(AgentProvider.claude.tint)
                    .frame(width: side * 0.72, height: side * 0.72)
            } else {
                appSymbol
            }
        default:
            appSymbol
        }
    }

    private var appSymbol: some View {
        SymbolImage(symbol)
            .font(.system(size: glyph * 1.06, weight: .semibold))
            .foregroundStyle(Self.glyphColour(tint))
    }

    /// macOS's dark icons: grey 49/255 at the top to 20/255 at the bottom.
    private var darkAppBase: LinearGradient {
        LinearGradient(colors: [Color(white: 49 / 255), Color(white: 20 / 255)], startPoint: .top, endPoint: .bottom)
    }

    static func glyphColour(_ tint: Color) -> Color {
        let lch = NotchOKLCH(tint)
        // Greys stay white, as macOS's own grey glyphs are.
        guard lch.c >= 0.05 else { return .white }
        return NotchOKLCH(l: 0.8, c: 0.13, h: lch.h).color
    }

    // MARK: Glass

    private var glassBase: AnyShapeStyle {
        if active {
            return AnyShapeStyle(NotchOKLCH(tint).evened(l: 0.58).color)
        }
        return AnyShapeStyle(LinearGradient(colors: [.white.opacity(0.15), .white.opacity(0.09)],
                                            startPoint: .top, endPoint: .bottom))
    }

    // MARK: Polished

    private var polishedBase: LinearGradient {
        let colour = NotchOKLCH(tint)
        return LinearGradient(colors: [colour.evened(l: Self.polishedTop).color,
                                       colour.evened(l: Self.polishedBottom).color],
                              startPoint: .top, endPoint: .bottom)
    }

    /// Lightness at the top and the bottom of a polished tile, in OKLCH.
    static let polishedTop = 0.62
    static let polishedBottom = 0.5

    /// A lit edge: bright along the top, faint along the bottom.
    static func rim(top: Double, bottom: Double) -> LinearGradient {
        LinearGradient(stops: [.init(color: .white.opacity(top), location: 0),
                               .init(color: .white.opacity(bottom * 0.4), location: 0.35),
                               .init(color: .white.opacity(bottom), location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// A colour in OKLCH, the space where equal steps of lightness and chroma
/// look equal, so a palette can be evened out by keeping its hues alone.
struct NotchOKLCH {
    var l: Double, c: Double, h: Double

    init(l: Double, c: Double, h: Double) { self.l = l; self.c = c; self.h = h }

    init(_ colour: Color) {
        let srgb = NSColor(colour).usingColorSpace(.sRGB) ?? .gray
        self.init(red: Double(srgb.redComponent), green: Double(srgb.greenComponent), blue: Double(srgb.blueComponent))
    }

    init(red: Double, green: Double, blue: Double) {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let r = linear(red), g = linear(green), b = linear(blue)
        let l_ = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m_ = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s_ = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let lightness = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_
        let a = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_
        let bb = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
        self.init(l: lightness, c: (a * a + bb * bb).squareRoot(), h: atan2(bb, a))
    }

    /// The same hue at an even lightness and chroma; greys keep theirs.
    func evened(l lightness: Double) -> NotchOKLCH {
        NotchOKLCH(l: lightness, c: c < 0.05 ? c : 0.13, h: h)
    }

    /// sRGB, with the chroma lowered until the colour fits.
    var rgb: (red: Double, green: Double, blue: Double) {
        func encode(_ v: Double) -> Double { v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        var chroma = c
        while true {
            let a = chroma * cos(h), b = chroma * sin(h)
            let l_ = l + 0.3963377774 * a + 0.2158037573 * b
            let m_ = l - 0.1055613458 * a - 0.0638541728 * b
            let s_ = l - 0.0894841775 * a - 1.2914855480 * b
            let ll = l_ * l_ * l_, mm = m_ * m_ * m_, ss = s_ * s_ * s_
            let r = 4.0767416621 * ll - 3.3077115913 * mm + 0.2309699292 * ss
            let g = -1.2684380046 * ll + 2.6097574011 * mm - 0.3413193965 * ss
            let bl = -0.0041960863 * ll - 0.7034186147 * mm + 1.7076147010 * ss
            let fits = [r, g, bl].allSatisfy { $0 >= -0.0001 && $0 <= 1.0001 }
            if fits || chroma <= 0.001 {
                return (encode(min(max(r, 0), 1)), encode(min(max(g, 0), 1)), encode(min(max(bl, 0), 1)))
            }
            chroma -= 0.005
        }
    }

    var color: Color {
        let value = rgb
        return Color(.sRGB, red: value.red, green: value.green, blue: value.blue, opacity: 1)
    }
}

/// GitHub's mark (primer/octicons `mark-github-24`, MIT, © GitHub Inc.). The
/// mark is GitHub's and only names the page that shows its notifications.
struct NotchGitHubMark: Shape {
    static let side: CGFloat = 24
    static let pathData = "M10.226 17.284c-2.965-.36-5.054-2.493-5.054-5.256 0-1.123.404-2.336 1.078-3.144-.292-.741-.247-2.314.09-2.965.898-.112 2.111.36 2.83 1.01.853-.269 1.752-.404 2.853-.404 1.1 0 1.999.135 2.807.382.696-.629 1.932-1.1 2.83-.988.315.606.36 2.179.067 2.942.72.854 1.101 2 1.101 3.167 0 2.763-2.089 4.852-5.098 5.234.763.494 1.28 1.572 1.28 2.807v2.336c0 .674.561 1.056 1.235.786 4.066-1.55 7.255-5.615 7.255-10.646C23.5 6.188 18.334 1 11.978 1 5.62 1 .5 6.188.5 12.545c0 4.986 3.167 9.12 7.435 10.669.606.225 1.19-.18 1.19-.786V20.63a2.9 2.9 0 0 1-1.078.224c-1.483 0-2.359-.808-2.987-2.313-.247-.607-.517-.966-1.034-1.033-.27-.023-.359-.135-.359-.27 0-.27.45-.471.898-.471.652 0 1.213.404 1.797 1.235.45.651.921.943 1.483.943.561 0 .92-.202 1.437-.719.382-.381.674-.718.944-.943"
    static let path: CGPath = NotchSVGPath.path(pathData) ?? CGMutablePath()

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / Self.side
        let transform = CGAffineTransform(translationX: rect.midX - Self.side * scale / 2,
                                          y: rect.midY - Self.side * scale / 2).scaledBy(x: scale, y: scale)
        return Path(Self.path).applying(transform)
    }
}
