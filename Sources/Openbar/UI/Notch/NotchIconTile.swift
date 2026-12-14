// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// Where a page's or a tool's real icon comes from.
enum NotchRealIcon {
    /// The first installed app among these bundle identifiers.
    case app([String])
    case file(String)
    case named(NSImage.Name)
    /// GitHub's mark, drawn as the glyph on a dark tile.
    case github

    @MainActor private static var images: [String: NSImage?] = [:]

    /// The icon as the Mac draws it, or nil when it is not on this Mac.
    @MainActor var image: NSImage? {
        let key: String
        switch self {
        case .app(let identifiers): key = identifiers.joined(separator: ",")
        case .file(let path): key = path
        case .named(let name): key = name
        case .github: return nil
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
        case .github: image = nil
        }
        Self.images[key] = image
        return image
    }
}

extension NotchModule {
    /// The app a page stands for, when there is one. Controls and AI usage
    /// keep their own glyph: Control Center's icon has no dark version, and
    /// Claude's belongs to Sessions.
    var realIcon: NotchRealIcon? {
        switch self {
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
        case .sessions: return .app([AgentClaudeAppUsage.bundleIdentifier])
        case .weather: return .app(["com.apple.weather"])
        case .github: return .github
        case .controls, .mixer, .clipboard, .tools, .notifications, .agents, .watch, .rss: return nil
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

/// A page's or a tool's icon: the Mac's own app icon where it stands for an
/// app, otherwise a dark tile drawn as macOS draws its dark icons, with the
/// glyph in the page's or the tool's hue.
struct NotchIconTile: View {
    let symbol: String
    /// The page's or the tool's colour; the glyph takes its hue.
    let tint: Color
    var realIcon: NotchRealIcon?
    let side: CGFloat
    let glyph: CGFloat

    /// macOS draws an app's shape on 80.5 % of its icon (measured on 16 icons).
    static let appShapeShare: CGFloat = 0.805

    /// An app icon's corner.
    static func radius(side: CGFloat) -> CGFloat { side * 0.225 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius(side: side), style: .continuous)
        Group {
            if let image = realIcon?.image {
                // An app's shape sits inside a margin; a folder or the trash
                // fills its icon, so it is drawn at the tile's size.
                let drawn = realIcon?.isApp == true ? side / Self.appShapeShare : side
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: drawn, height: drawn)
                    .frame(width: side, height: side)
            } else {
                tileGlyph
                    .frame(width: side, height: side)
                    .background(LinearGradient(colors: [Self.colour(NotchIconPalette.tileTop),
                                                        Self.colour(NotchIconPalette.tileBottom)],
                                               startPoint: .top, endPoint: .bottom), in: shape)
                    .overlay(shape.strokeBorder(Self.rim, lineWidth: side * 0.022))
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var tileGlyph: some View {
        if case .github? = realIcon {
            NotchGitHubMark()
                .fill(.white)
                .frame(width: side * 0.6, height: side * 0.6)
        } else {
            SymbolImage(symbol)
                .font(.system(size: glyph * 1.06, weight: .semibold))
                .foregroundStyle(Self.colour(NotchIconPalette.glyph(for: Self.rgb(tint))))
        }
    }

    /// The lit edge of macOS's dark icons: bright along the top, faint along the bottom.
    static let rim = LinearGradient(stops: [.init(color: .white.opacity(0.45), location: 0),
                                            .init(color: .white.opacity(0.07), location: 0.35),
                                            .init(color: .white.opacity(0.18), location: 1)],
                                    startPoint: .top, endPoint: .bottom)

    static func rgb(_ colour: Color) -> NotchIconPalette.RGB {
        let srgb = NSColor(colour).usingColorSpace(.sRGB) ?? .gray
        return (Double(srgb.redComponent), Double(srgb.greenComponent), Double(srgb.blueComponent))
    }

    static func colour(_ rgb: NotchIconPalette.RGB) -> Color {
        Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1)
    }
}

extension NotchRealIcon {
    var isApp: Bool {
        if case .app = self { return true }
        return false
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
