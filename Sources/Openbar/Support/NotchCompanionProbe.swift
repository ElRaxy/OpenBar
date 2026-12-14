// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Openbar

#if OPENBAR_DEVELOPMENT
import AppKit
import QuartzCore
import SwiftUI

/// `--companion-probe <folder>` draws the companion with the app's own rig
/// and Settings page into PNGs, offscreen, and quits. It reads no preference
/// of the person running it and writes none: the Settings page gets a
/// scratch suite that is only registered, never saved.
///
/// Besides the pictures it checks the companion's room: in closed islands
/// of many shapes and sizes, every sign at its place, popping in, lifted as
/// high as it hops, squashed and swayed, no pixel it draws may come within
/// two points of the island's outline or its camera, or one point of the
/// screen's edge. Each island is drawn with that room shaded, and any pixel
/// out of it is counted and printed; one makes the probe fail.
enum NotchCompanionProbe {
    static func isRequested(by arguments: [String]) -> Bool { arguments.contains("--companion-probe") }

    static func runAndExit() {
        let arguments = CommandLine.arguments
        let folder = arguments.firstIndex(of: "--companion-probe")
            .flatMap { arguments.dropFirst($0 + 1).first }
            .map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        var failures: [String] = []
        figures(to: folder.appendingPathComponent("companion-poses.png"), failures: &failures)
        signs(to: folder.appendingPathComponent("companion-signs.png"), failures: &failures)
        var checked = 0
        for island in islands {
            checked += draw(island, to: folder, failures: &failures)
        }
        settings(to: folder.appendingPathComponent("companion-settings.png"), failures: &failures)
        if failures.isEmpty {
            print("companion probe: ok, \(checked) frames clear of every outline, \(folder.path)")
            exit(0)
        }
        failures.forEach { print("companion probe: \($0)") }
        exit(1)
    }

    // MARK: Drawing

    private static func context(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Draws `layer` (flipped, as the island lays the companion out) at
    /// `scale` pixels a point, over `background`.
    private static func image(_ layer: CALayer, size: CGSize, scale: CGFloat,
                              background: CGColor? = CGColor(gray: 0, alpha: 1)) -> CGImage? {
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard let context = context(width: width, height: height) else { return nil }
        if let background {
            context.setFillColor(background)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        layer.render(in: context)
        return context.makeImage()
    }

    /// Writes `image`, each of its pixels `magnify` pixels wide, so small
    /// pixel art can be looked at.
    private static func write(_ image: CGImage, magnify: Int = 1, to url: URL) -> Bool {
        var output = image
        if magnify > 1, let context = context(width: image.width * magnify, height: image.height * magnify) {
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
            output = context.makeImage() ?? image
        }
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(destination, output, nil)
        return CGImageDestinationFinalize(destination)
    }

    private static func rig(size: CGFloat, scale: CGFloat, mood: NotchMascotMood) -> NotchMascotRig {
        let rig = NotchMascotRig()
        rig.reduceMotion = true
        rig.configure(look: .standard, size: size, contentsScale: scale)
        rig.setMood(mood, animated: false)
        return rig
    }

    /// Puts `rig`'s square's middle at `center` in a flipped parent drawn at
    /// `scale`, its grid's corner on a pixel, as the island's view puts it.
    private static func place(_ rig: NotchMascotRig, at center: CGPoint, scale: CGFloat, in parent: CALayer) {
        let corner = rig.gridInset + rig.size / 2
        func snap(_ value: CGFloat) -> CGFloat { ((value - corner) * scale).rounded() / scale + corner }
        rig.root.position = CGPoint(x: snap(center.x), y: snap(center.y))
        parent.addSublayer(rig.root)
    }

    /// Every pose with its eyes open, then every face, large.
    private static func figures(to url: URL, failures: inout [String]) {
        let cell: CGFloat = 96, size: CGFloat = 72, scale: CGFloat = 2
        let moods = NotchMascotMood.allCases
        let poses = NotchMascotPose.allCases
        let columns = 6
        let rows = Int(ceil(Double(poses.count + moods.count) / Double(columns)))
        let canvas = CALayer()
        canvas.frame = CGRect(x: 0, y: 0, width: cell * CGFloat(columns), height: cell * CGFloat(rows))
        canvas.isGeometryFlipped = true
        for (index, item) in (poses.map { ($0, NotchMascotMood.idle) } + moods.map { (.rest, $0) }).enumerated() {
            let rig = rig(size: size, scale: scale, mood: item.1)
            rig.hold(pose: item.0, sign: nil)
            place(rig, at: CGPoint(x: cell * (CGFloat(index % columns) + 0.5), y: cell * (CGFloat(index / columns) + 0.5)),
                  scale: scale, in: canvas)
        }
        guard let picture = image(canvas, size: canvas.bounds.size, scale: scale), write(picture, to: url) else {
            failures.append("could not write \(url.lastPathComponent)")
            return
        }
    }

    /// Every sign at its place, with the pose and the eyes it brings, large,
    /// on the right and on the left.
    private static func signs(to url: URL, failures: inout [String]) {
        let width: CGFloat = 120, height: CGFloat = 90, size: CGFloat = 54, scale: CGFloat = 2
        let signs = NotchMascotSign.allCases
        let columns = 4
        let rows = Int(ceil(Double(signs.count * 2) / Double(columns)))
        let canvas = CALayer()
        canvas.frame = CGRect(x: 0, y: 0, width: width * CGFloat(columns), height: height * CGFloat(rows))
        canvas.isGeometryFlipped = true
        for (index, item) in signs.flatMap({ sign in [(sign, 1), (sign, -1)] }).enumerated() {
            let rig = rig(size: size, scale: scale, mood: .idle)
            rig.showsSigns = true
            rig.signSide = item.1
            rig.hold(pose: NotchMascotPixel.look(item.0).pose, sign: item.0)
            place(rig, at: CGPoint(x: width * (CGFloat(index % columns) + 0.5) - CGFloat(item.1) * size * 0.25,
                                   y: height * (CGFloat(index / columns) + 0.5)), scale: scale, in: canvas)
        }
        guard let picture = image(canvas, size: canvas.bounds.size, scale: scale), write(picture, to: url) else {
            failures.append("could not write \(url.lastPathComponent)")
            return
        }
    }

    // MARK: Islands

    /// A closed island to check: its geometry, and which strip of it.
    private struct Island {
        enum Strip { case resting, music, timer }
        let name: String
        let geometry: NotchGeometry
        var strip: Strip = .resting
    }

    private static func hanging(_ name: String, top: CGFloat, camera: CGFloat, screen: CGSize = CGSize(width: 1512, height: 982),
                                bar: CGFloat = 32, fit: NotchCameraFit = .zero, outline: Bool = false,
                                coversBar: Bool = false, strip: Island.Strip = .resting) -> Island {
        Island(name: name, geometry: NotchGeometry(screen: CGRect(origin: .zero, size: screen), safeAreaTop: top,
                                                   cameraWidth: camera, menuBarHeight: bar, compactSideRoom: 600,
                                                   cameraFit: fit, hideMenuBarGap: coversBar, outline: outline, scale: 2),
               strip: strip)
    }

    private static func drawn(_ name: String, bar: CGFloat, scale: CGFloat, fit: NotchShapeFit = .standard) -> Island {
        Island(name: name, geometry: NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), safeAreaTop: 0,
                                                   cameraWidth: 0, menuBarHeight: bar, compactSideRoom: 600,
                                                   silhouette: .notch, shapeFit: fit, scale: scale))
    }

    private static func capsule(_ name: String, bar: CGFloat, scale: CGFloat, fit: NotchCapsuleFit = .zero,
                                shape: NotchShapeFit = .standard) -> Island {
        Island(name: name, geometry: NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), safeAreaTop: 0,
                                                   cameraWidth: 0, menuBarHeight: bar, compactSideRoom: 600,
                                                   silhouette: .capsule, capsuleFit: fit, shapeFit: shape, scale: scale))
    }

    private static let islands: [Island] = [
        hanging("notch-32-macbook-pro-14", top: 32, camera: 185),
        hanging("notch-38-macbook-pro-16", top: 38, camera: 202, screen: CGSize(width: 1728, height: 1117), bar: 38),
        hanging("notch-25-more-space", top: 25, camera: 150, screen: CGSize(width: 1800, height: 1169), bar: 25),
        hanging("notch-28", top: 28, camera: 170, bar: 28),
        hanging("notch-32-fit-narrow-short", top: 32, camera: 185, fit: NotchCameraFit(width: -10, height: -6)),
        hanging("notch-32-fit-wide-tall-outline", top: 32, camera: 185, bar: 37,
                fit: NotchCameraFit(width: 10, height: 6), outline: true, coversBar: true),
        hanging("notch-32-music", top: 32, camera: 185, strip: .music),
        hanging("notch-38-music", top: 38, camera: 202, screen: CGSize(width: 1728, height: 1117), bar: 38, strip: .music),
        hanging("notch-32-timer", top: 32, camera: 185, strip: .timer),
        hanging("notch-25-timer", top: 25, camera: 150, screen: CGSize(width: 1800, height: 1169), bar: 25, strip: .timer),
        drawn("drawn-24-1x", bar: 24, scale: 1),
        drawn("drawn-24-2x-round", bar: 24, scale: 2, fit: NotchShapeFit(roundness: 200, shoulderWidth: 300, shoulderHeight: 300)),
        drawn("drawn-40-2x-tall", bar: 30, scale: 2, fit: NotchShapeFit(width: 200, height: 40, roundness: 150)),
        drawn("drawn-20-1x-small", bar: 24, scale: 1, fit: NotchShapeFit(height: 20)),
        capsule("capsule-24-2x", bar: 24, scale: 2),
        capsule("capsule-24-1x", bar: 24, scale: 1),
        capsule("capsule-22-2x", bar: 22, scale: 2),
        capsule("capsule-30-2x-fit", bar: 30, scale: 2, fit: NotchCapsuleFit(width: 40, height: 4, drop: 0)),
        capsule("capsule-37-2x-square", bar: 37, scale: 2, shape: NotchShapeFit(roundness: 40)),
        capsule("capsule-24-2x-short", bar: 24, scale: 2, fit: NotchCapsuleFit(width: -40, height: -4, drop: 0)),
    ]

    /// The strip of `island` the companion stands in, its outline and the
    /// companion's track there for each side it can rest on.
    private static func layout(_ island: Island) -> (size: CGSize, outline: CGPath, tracks: [NotchMascotTrack]) {
        let geometry = island.geometry
        let height = geometry.stripHeight
        if geometry.floats {
            let width = geometry.collapsed.width
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            let outline = NotchLayout.capsulePath(in: rect, gap: geometry.floatingGap ?? 0, roundness: geometry.shapeFit.roundness)
            return (rect.size, outline, [NotchMascotSupport.restingTrack(on: geometry, capsuleWidth: width)])
        }
        let strip: NotchGeometry
        let width: CGFloat
        switch island.strip {
        case .resting:
            strip = geometry
            width = geometry.cameraWidth + geometry.restingWingWidth * 2
        case .music:
            strip = geometry.compactMusicGeometry
            width = strip.compactActivitySize.width
        case .timer:
            strip = geometry.compactTimerGeometry(showsDownloads: false)
            width = strip.compactActivitySize.width
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        let outline = NotchShape.island(height: height, geometry: geometry).path(in: rect).cgPath
        let tracks: [NotchMascotTrack] = NotchMascotSide.allCases.compactMap { side in
            island.strip == .resting ? NotchMascotSupport.restingTrack(on: geometry, side: side)
                : NotchMascotSupport.track(overActivity: strip, size: rect.size, side: side)
        }
        return (rect.size, outline, tracks)
    }

    /// The room the companion may draw in: inside the outline by two points,
    /// clear of the camera by two, and of the screen's edge by one.
    private static func allowed(_ island: Island, size: CGSize, outline: CGPath, track: NotchMascotTrack,
                                scale: CGFloat) -> CGImage? {
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard let context = context(width: width, height: height) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.addPath(outline)
        context.fillPath()
        context.setBlendMode(.clear)
        context.setLineWidth(NotchMascotPixel.outlineClear * 2)
        context.addPath(outline)
        context.strokePath()
        let geometry = island.geometry
        if let hidden = track.hidden {
            let reach = NotchMascotPixel.outlineClear + geometry.cameraOverhang
            context.fill(CGRect(x: hidden.lowerBound - reach, y: 0, width: hidden.upperBound - hidden.lowerBound + reach * 2,
                                height: size.height))
            // The screen's edge needs one point, not two: the band between
            // them is room again where the ears leave the top straight.
            context.setBlendMode(.normal)
            let shoulder = geometry.shapeFit.shoulder(height: size.height, width: size.width) + NotchMascotPixel.outlineClear
            let band = NotchMascotPixel.outlineClear - NotchMascotPixel.edgeClear
            context.fill(CGRect(x: shoulder, y: NotchMascotPixel.edgeClear, width: hidden.lowerBound - reach - shoulder,
                                height: band))
            context.fill(CGRect(x: hidden.upperBound + reach, y: NotchMascotPixel.edgeClear,
                                width: size.width - shoulder - hidden.upperBound - reach, height: band))
        }
        return context.makeImage()
    }

    /// The companion's pixels outside `room`: anything it draws, drawn
    /// without its shadow on the ground, but the black of its eye holes,
    /// which the island's black hides. With `picture`, also a picture of them in red
    /// over the room it has.
    private static func strays(_ companion: CGImage, room: CGImage, picture: inout CGImage?) -> Int {
        guard companion.width == room.width, companion.height == room.height,
              let drawn = pixels(companion), let free = pixels(room) else { return -1 }
        var count = 0
        var overlay = [UInt8](repeating: 0, count: drawn.count)
        for index in stride(from: 0, to: drawn.count, by: 4) {
            overlay[index + 3] = 255
            if free[index + 3] >= 128 { overlay[index + 2] = 70 }
            let alpha = drawn[index + 3]
            guard alpha > 12 else { continue }
            let brightest = max(drawn[index], drawn[index + 1], drawn[index + 2])
            for channel in 0..<3 { overlay[index + channel] = max(overlay[index + channel], drawn[index + channel] / 2) }
            if brightest <= 0x24 { continue }
            if free[index + 3] < 128 {
                count += 1
                overlay[index] = 255
                overlay[index + 1] = 0
                overlay[index + 2] = 0
            }
        }
        if count > 0, let provider = CGDataProvider(data: Data(overlay) as CFData) {
            picture = CGImage(width: companion.width, height: companion.height, bitsPerComponent: 8,
                                      bitsPerPixel: 32, bytesPerRow: companion.width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
        return count
    }

    private static func pixels(_ image: CGImage) -> [UInt8]? {
        guard let context = context(width: image.width, height: image.height) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let data = context.data else { return nil }
        let row = context.bytesPerRow
        let source = data.bindMemory(to: UInt8.self, capacity: row * image.height)
        var result = [UInt8](repeating: 0, count: image.width * image.height * 4)
        for y in 0..<image.height {
            for x in 0..<(image.width * 4) { result[y * image.width * 4 + x] = source[y * row + x] }
        }
        return result
    }

    /// One frame of what it does: in a sign's pose, lifted, squashed, swayed
    /// or with its sign popping in.
    private struct Frame {
        let name: String
        var lift = false
        var squash: CGFloat = 0
        var sway = 0
        var signDrop = 0
        var stretch = false
    }

    /// The frames it reaches furthest in: the most a landing squashes it, a
    /// step to either side as it sways to music, landing a little squashed,
    /// and as high as it hops or stretches.
    private static let frames: [Frame] = [
        Frame(name: "still"),
        Frame(name: "hop", lift: true),
        Frame(name: "stretch", stretch: true),
        Frame(name: "squash", squash: 0.14),
        Frame(name: "sway right", squash: 0.07, sway: 1),
        Frame(name: "sway left", squash: 0.07, sway: -1),
        Frame(name: "sign popping in", signDrop: 2),
        Frame(name: "sign rising", signDrop: 1),
    ]

    private static func rig(for track: NotchMascotTrack, scale: CGFloat) -> NotchMascotRig {
        let rig = rig(size: track.size, scale: scale, mood: .idle)
        rig.headroom = track.headroom
        rig.showsSigns = track.signSide != 0
        rig.signSide = track.signSide == 0 ? 1 : track.signSide
        return rig
    }

    /// Draws `island` with the companion in it, every sign on each side it
    /// rests on, and checks every frame. Returns how many it checked.
    private static func draw(_ island: Island, to folder: URL, failures: inout [String]) -> Int {
        let layout = layout(island)
        let geometry = island.geometry
        let scale = geometry.scale
        let shown: [NotchMascotSign?] = [nil] + NotchMascotSign.allCases
        let gap: CGFloat = 6
        let tracks = layout.tracks
        if tracks.isEmpty {
            failures.append("\(island.name): no room for the companion at all")
            return 0
        }
        let canvas = CALayer()
        canvas.frame = CGRect(x: 0, y: 0, width: (layout.size.width + gap) * CGFloat(tracks.count) + gap,
                              height: (layout.size.height + gap) * CGFloat(shown.count) + gap)
        canvas.isGeometryFlipped = true
        canvas.backgroundColor = CGColor(gray: 0.55, alpha: 1)
        var checked = 0
        var strayFrames: [String] = []
        for (column, track) in tracks.enumerated() {
            guard let room = allowed(island, size: layout.size, outline: layout.outline, track: track, scale: scale)
            else { continue }
            let side = track.mirrored ? "right" : track.hidden == nil ? "middle" : "left"
            for (row, sign) in shown.enumerated() {
                let pose = sign.map { NotchMascotPixel.look($0).pose } ?? .rest
                for frame in frames {
                    let strip = CALayer()
                    strip.frame = CGRect(origin: .zero, size: layout.size)
                    strip.isGeometryFlipped = true
                    let rig = rig(for: track, scale: scale)
                    let figure = CGFloat(NotchMascotPixel.figureRows) * track.cell
                    let squash = frame.stretch ? -track.headroom / max(0.001, figure) : frame.squash
                    rig.hold(pose: pose, sign: sign, signDrop: frame.signDrop, lift: frame.lift ? track.headroom : 0,
                             squash: squash, sway: frame.sway, shadow: false)
                    place(rig, at: CGPoint(x: track.rest, y: track.baseline), scale: scale, in: strip)
                    checked += 1
                    guard let picture = image(strip, size: layout.size, scale: scale, background: nil) else { continue }
                    var overlay: CGImage?
                    let count = strays(picture, room: room, picture: &overlay)
                    if count != 0 {
                        let name = "\(side) \(sign?.rawValue ?? "no sign") \(frame.name)"
                        strayFrames.append("\(name): \(count) px")
                        // The first few, in red over the room it has, large.
                        if strayFrames.count <= 3, let overlay {
                            let file = "stray-\(island.name)-\(name.replacingOccurrences(of: " ", with: "-")).png"
                            _ = write(overlay, magnify: 6, to: folder.appendingPathComponent(file))
                        }
                    }
                }
                // The picture: the island, the room it keeps shaded, and the
                // companion with its sign at its place.
                // Inside the flipped canvas, so it counts from the top as it is.
                let tile = CALayer()
                tile.frame = CGRect(origin: CGPoint(x: gap + (layout.size.width + gap) * CGFloat(column),
                                                    y: gap + (layout.size.height + gap) * CGFloat(row)), size: layout.size)
                let shape = CAShapeLayer()
                shape.path = layout.outline
                shape.fillColor = CGColor(gray: 0, alpha: 1)
                tile.addSublayer(shape)
                let shade = CALayer()
                shade.frame = tile.bounds
                shade.contents = room
                shade.opacity = 0.12
                tile.addSublayer(shade)
                let rig = rig(for: track, scale: scale)
                rig.hold(pose: pose, sign: sign)
                place(rig, at: CGPoint(x: track.rest, y: track.baseline), scale: scale, in: tile)
                canvas.addSublayer(tile)
            }
        }
        let first = tracks[0]
        print("companion probe: \(island.name): strip \(layout.size.width)x\(layout.size.height) at \(scale)x, "
              + "cell \(first.cell), figure \(CGFloat(NotchMascotPixel.figureRows) * first.cell) tall, "
              + "headroom \(first.headroom), sign side \(tracks.map(\.signSide)), \(strayFrames.count) frames out of room")
        if !strayFrames.isEmpty {
            failures.append("\(island.name): " + strayFrames.prefix(6).joined(separator: "; "))
        }
        let url = folder.appendingPathComponent("island-\(island.name).png")
        // A 1x island is drawn with each pixel doubled, so it can be looked at.
        guard let picture = image(canvas, size: canvas.bounds.size, scale: scale),
              write(picture, magnify: scale < 2 ? 2 : 1, to: url) else {
            failures.append("could not write \(url.lastPathComponent)")
            return checked
        }
        return checked
    }

    // MARK: Settings

    /// The Settings page as it opens, from a scratch suite, light and dark.
    private static func settings(to url: URL, failures: inout [String]) {
        let suite = UserDefaults(suiteName: "com.openbar.tests.companion-probe")!
        suite.register(defaults: Defaults.registeredDefaults.merging([
            DefaultsKey.notchEnabled: true,
            DefaultsKey.notchMascotEnabled: true,
            DefaultsKey.notchSilhouette: NotchSilhouette.notch.rawValue,
        ]) { $1 })
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let view = NSHostingView(rootView: NotchMascotSettings().defaultAppStorage(suite))
            view.appearance = NSAppearance(named: appearance)
            view.frame = CGRect(x: 0, y: 0, width: 720, height: 1000)
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = view.appearance
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(1.2))
            view.layoutSubtreeIfNeeded()
            guard let layer = view.layer else { failures.append("the Settings page has no layer"); continue }
            let name = appearance == .darkAqua ? url.deletingPathExtension().lastPathComponent + "-dark.png" : url.lastPathComponent
            let background = appearance == .darkAqua ? CGColor(gray: 0.12, alpha: 1) : CGColor(gray: 0.96, alpha: 1)
            guard let picture = image(layer, size: view.frame.size, scale: 2, background: background),
                  write(picture, to: url.deletingLastPathComponent().appendingPathComponent(name)) else {
                failures.append("could not write \(name)")
                continue
            }
        }
    }
}
#endif
