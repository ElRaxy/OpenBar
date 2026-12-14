// SPDX-License-Identifier: GPL-3.0-or-later
//
// The open island as the page renders draw it: "Spacious" (560 pt wide, the
// page 504 × 264 pt), the band split around a 185 pt camera, on black.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum PageRender {
    static let islandWidth: CGFloat = NotchLayout.preferredWidth(.spacious, custom: 0)
    static let contentWidth: CGFloat = islandWidth - 2 * NotchLayout.horizontalInset
    static let contentHeight: CGFloat = NotchLayout.spaciousContentHeight
    static let pageSize = CGSize(width: contentWidth, height: contentHeight)
    /// A 14-inch MacBook Pro's camera housing.
    static let cameraWidth: CGFloat = 185

    nonisolated(unsafe) static var checks = 0
    nonisolated(unsafe) static var failures = 0

    /// Every feature installed, the island on, Spanish, the flat (not Liquid Glass) island.
    nonisolated static let forcedDefaults: [String: Any] = Dictionary(
        uniqueKeysWithValues: AppFeature.allCases.map { ($0.availabilityKey, true as Any) })
        .merging([
            DefaultsKey.language: "es",
            DefaultsKey.notchEnabled: true,
            DefaultsKey.notchLiquidGlassEnabled: false,
        ]) { $1 }

    static let directory: URL? = ProcessInfo.processInfo.environment["OPENBAR_NOTCH_PAGES_RENDER_DIR"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }

    static let band: NotchBand = {
        var band = NotchBand()
        band.besideCamera = true
        band.height = NotchLayout.headerHeight
        band.side = (contentWidth - cameraWidth) / 2 - NotchBand.cameraClearance
        return band
    }()

    static func expect(_ ok: Bool, _ label: String) {
        checks += 1
        if !ok {
            failures += 1
            print("✗ \(label)")
        }
    }

    /// Fresh preferences for @AppStorage with a page's own values on top. The
    /// registration domain is the process's, so the values are registered,
    /// in memory, for every reader and later pages.
    nonisolated static func settings(_ extra: [String: Any] = [:]) -> UserDefaults {
        let defaults = UserDefaults(suiteName: "notch-page-renders-\(UUID().uuidString)")!
        defaults.register(defaults: extra)
        return defaults
    }

    /// Draws the page in the island at scale 2 and writes it when asked to.
    /// Returns the picture so a check can look at its pixels.
    @discardableResult
    static func render<Page: View>(_ name: String, height: CGFloat = contentHeight,
                                   settings: UserDefaults = settings(), preview: Bool = false,
                                   @ViewBuilder page: () -> Page) -> CGImage? {
        // Settings' page preview: the island's live hooks (page layers, the
        // player's automation, permission requests) stay off.
        let root = Island(height: height, content: page())
            .environment(\.notchSettingsPreview, preview)
            .environment(\.colorScheme, .dark)
            .environment(\._accessibilityReduceMotion, true)
            .environment(\.locale, Locale(identifier: "es_ES"))
            .environment(\.timeZone, TimeZone(identifier: "Europe/Madrid")!)
            .defaultAppStorage(settings)
        let host = NSHostingView(rootView: root)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        host.layoutSubtreeIfNeeded()
        var image: CGImage?
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            image = rep.cgImage
        }
        expect(image != nil, "\(name) draws a picture")
        guard let image else { return nil }
        expect(image.width == Int(islandWidth * 2), "\(name) is drawn at the island's width at scale 2")
        expect(hasInk(image), "\(name) draws something on the black island")
        if let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(name + ".png")
            let saved = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
                .map { destination -> Bool in
                    CGImageDestinationAddImage(destination, image, nil)
                    return CGImageDestinationFinalize(destination)
                } ?? false
            expect(saved, "\(name).png is written to \(directory.path)")
            print("\(name).png \(image.width)x\(image.height)")
        }
        return image
    }

    /// Whether any pixel under the band is brighter than the island's black.
    static func hasInk(_ image: CGImage) -> Bool {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        return pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let top = Int((NotchLayout.headerHeight + NotchLayout.spacing) * 2)
            for row in top..<height {
                for column in 0..<width {
                    let index = (row * width + column) * 4
                    if max(bytes[index], bytes[index + 1], bytes[index + 2]) > 60 { return true }
                }
            }
            return false
        }
    }
}

/// The open island: what the page puts in the band, beside the camera, and the
/// page below at its height.
struct Island<Content: View>: View {
    let height: CGFloat
    let content: Content

    var body: some View {
        let band = PageRender.band
        content
            .frame(width: PageRender.contentWidth, height: height, alignment: .top)
            .environment(\.notchBand, band)
            .padding(.top, band.height + NotchLayout.spacing)
            .overlayPreferenceValue(NotchBandKey.self, alignment: .top) { items in
                NotchBandRow(band: band) {
                    if let leading = items.leading { leading }
                } trailing: {
                    if let trailing = items.trailing { trailing }
                }
                .environment(\.notchBand, band)
            }
            .padding(.horizontal, NotchLayout.horizontalInset)
            .padding(.bottom, NotchLayout.bottomInset)
            .frame(width: PageRender.islandWidth)
            .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 30, bottomTrailingRadius: 30,
                                                          style: .continuous))
    }
}
