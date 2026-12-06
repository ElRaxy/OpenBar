// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import QuartzCore

/// A named folder on the shelf. Click opens it; tiles and outside drops
/// land in it. On hover (or while something is dragged over it) the front
/// flap tips forward and up to three of its items fan out above it, the
/// same motion as the Windows and Linux shelf (React Bits Folder Float).
final class ShelfFolderTileView: NSView {
    private let item: ShelfService.Item
    private let isPinned: Bool
    private var isOpen = false
    private var isHovered = false
    private var isDropTargeted = false
    private var pendingRebuildAfterDrag = false

    private let front = CALayer()
    private let frontFill = CAGradientLayer()
    private let paper = CAGradientLayer()
    private var previews: [CALayer] = []
    private let nameLayer = CATextLayer()
    private let countLayer = CATextLayer()

    /// Angles and timing from the Windows shelf's files.css.
    private static let restAngle: CGFloat = -16
    private static let openAngle: CGFloat = -34
    private static let openDuration: CFTimeInterval = 0.52
    private static let closeDuration: CFTimeInterval = 0.312
    private static let stagger: CFTimeInterval = 0.045
    private static let flapEase = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
    private static let fanEase = CAMediaTimingFunction(controlPoints: 0.34, 1.57, 0.64, 1)

    init(item: ShelfService.Item, isPinned: Bool) {
        self.item = item
        self.isPinned = isPinned
        super.init(frame: NSRect(origin: .zero, size: ShelfTilesView.tileSize))
        wantsLayer = true
        layer?.cornerRadius = 10
        registerForDraggedTypes(ShelfService.tileDropTypes)
        buildLayers()
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(item.title), \(countText)")
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private var countText: String {
        FeatureStrings.shelfFolders(L10n.shared.language)
            .itemCount(item.leafCount, agreement: L10n.shared.language.countAgreement)
    }

    // MARK: Drawing

    private func buildLayers() {
        guard let view = layer else { return }
        // One layer of our own: AppKit may reorder sublayers it finds on a
        // view's backing layer, which put the back's tab over the first card.
        let root = CALayer()
        root.frame = view.bounds
        view.addSublayer(root)
        let scale = NSScreen.main?.backingScaleFactor ?? 2

        // The back panel and its tab.
        let back = CAGradientLayer()
        back.frame = CGRect(x: 8, y: 20, width: 62, height: 48)
        back.colors = [NSColor(hex: 0x3c3e45).cgColor, NSColor(hex: 0x232429).cgColor]
        back.cornerRadius = 7
        back.zPosition = 0
        root.addSublayer(back)
        let tab = CALayer()
        tab.frame = CGRect(x: 8, y: 15, width: 25, height: 9)
        tab.backgroundColor = NSColor(hex: 0x3c3e45).cgColor
        tab.cornerRadius = 4
        tab.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        tab.zPosition = 0
        root.addSublayer(tab)

        let leaves = previewItems(item.containedItems)
        if !leaves.isEmpty {
            paper.frame = CGRect(x: 13, y: 23, width: 52, height: 23)
            paper.colors = [NSColor(hex: 0xe3e3e5).cgColor, NSColor(hex: 0x9b9ba0).cgColor]
            paper.cornerRadius = 4
            paper.opacity = 0
            paper.transform = CATransform3DMakeTranslation(0, 3.5, 0)
            paper.zPosition = 1
            root.addSublayer(paper)
        }

        for leaf in leaves {
            let card = CALayer()
            card.bounds = CGRect(x: 0, y: 0, width: 26, height: 25)
            card.position = CGPoint(x: bounds.midX, y: 33 + 12.5)
            card.cornerRadius = 5
            card.masksToBounds = true
            card.backgroundColor = NSColor(hex: 0xcccdd2).cgColor
            let picture = CALayer()
            if leaf.hasContentThumbnail {
                picture.frame = card.bounds
                picture.contentsGravity = .resizeAspectFill
            } else {
                picture.frame = card.bounds.insetBy(dx: 5, dy: 4.5)
                picture.contentsGravity = .resizeAspect
            }
            picture.contents = leaf.icon
            picture.contentsScale = scale
            card.addSublayer(picture)
            card.opacity = 0
            card.transform = Self.previewRest
            card.zPosition = 2
            root.addSublayer(card)
            previews.append(card)
        }

        // The front flap tips around its bottom edge.
        let frontFrame = CGRect(x: 4, y: 29, width: 70, height: 44)
        front.anchorPoint = CGPoint(x: 0.5, y: 1)
        front.bounds = CGRect(origin: .zero, size: frontFrame.size)
        front.position = CGPoint(x: frontFrame.midX, y: frontFrame.maxY)
        front.transform = Self.flap(Self.restAngle)
        frontFill.frame = front.bounds
        frontFill.colors = [NSColor(hex: 0x555760).cgColor, NSColor(hex: 0x36373f).cgColor]
        frontFill.startPoint = CGPoint(x: 0.3, y: 0)
        frontFill.endPoint = CGPoint(x: 0.7, y: 1)
        frontFill.cornerRadius = 8
        frontFill.borderWidth = 0.5
        frontFill.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        front.addSublayer(frontFill)

        for (text, layer, size, weight, color, y) in [
            (item.title, nameLayer, CGFloat(9), NSFont.Weight.semibold, NSColor(hex: 0xf2f2f3), CGFloat(19)),
            (countText, countLayer, CGFloat(8), NSFont.Weight.regular, NSColor(hex: 0xb6b7be), CGFloat(31)),
        ] {
            layer.string = text
            layer.font = NSFont.systemFont(ofSize: size, weight: weight)
            layer.fontSize = size
            layer.foregroundColor = color.cgColor
            layer.truncationMode = .end
            layer.contentsScale = scale
            layer.frame = CGRect(x: 7, y: y, width: isPinned ? 50 : 56, height: size + 4)
            front.addSublayer(layer)
        }
        if isPinned {
            let pin = CALayer()
            pin.frame = CGRect(x: 58, y: 5, width: 8, height: 8)
            let symbol = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 7, weight: .semibold))
            pin.contents = symbol?.tinted(NSColor(hex: 0xf2f2f3))
            pin.contentsGravity = .resizeAspect
            pin.contentsScale = scale
            front.addSublayer(pin)
        }
        front.zPosition = 10
        root.addSublayer(front)
    }

    /// Up to three items, piles opened up, for the fan.
    private func previewItems(_ items: [ShelfService.Item]) -> [ShelfService.Item] {
        var result: [ShelfService.Item] = []
        func walk(_ items: [ShelfService.Item]) {
            for item in items where result.count < 3 {
                if item.isBatch { walk(item.batchItems) } else { result.append(item) }
            }
        }
        walk(items)
        return result
    }

    private static func flap(_ degrees: CGFloat) -> CATransform3D {
        var transform = CATransform3DIdentity
        transform.m34 = -1 / 210
        return CATransform3DRotate(transform, degrees * .pi / 180, 1, 0, 0)
    }

    private static let previewRest: CATransform3D = {
        let moved = CATransform3DMakeTranslation(0, 6, 0)
        return CATransform3DScale(moved, 0.6, 0.6, 1)
    }()

    /// Where each card lands: one straight up, two or three fanned.
    private func previewOpen(_ index: Int) -> CATransform3D {
        let count = previews.count
        let (x, y, turn): (CGFloat, CGFloat, CGFloat)
        if count > 1, index == 0 {
            (x, y, turn) = (-19, -21, -12)
        } else if (count == 2 && index == 1) || index == 2 {
            (x, y, turn) = (19, -21, 12)
        } else {
            (x, y, turn) = (0, -26, 0)
        }
        return CATransform3DRotate(CATransform3DMakeTranslation(x, y, 0), turn * .pi / 180, 0, 0, 1)
    }

    private func syncOpen() {
        let open = isHovered || isDropTargeted
        guard open != isOpen else { return }
        isOpen = open
        let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && window != nil
        let now = CACurrentMediaTime()

        func set(_ layer: CALayer, _ key: String, _ value: Any, duration: CFTimeInterval,
                 delay: CFTimeInterval = 0, ease: CAMediaTimingFunction) {
            if animated {
                let animation = CABasicAnimation(keyPath: key)
                animation.fromValue = layer.presentation()?.value(forKeyPath: key) ?? layer.value(forKeyPath: key)
                animation.toValue = value
                animation.duration = duration
                animation.beginTime = now + delay
                animation.timingFunction = ease
                animation.fillMode = .backwards
                layer.add(animation, forKey: key)
            }
            layer.setValue(value, forKeyPath: key)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let duration = open ? Self.openDuration : Self.closeDuration
        set(front, "transform", Self.flap(open ? Self.openAngle : Self.restAngle),
            duration: Self.openDuration, ease: Self.flapEase)
        set(paper, "opacity", Float(open ? 1 : 0), duration: open ? 0.2 : duration, ease: Self.flapEase)
        set(paper, "transform", open ? CATransform3DIdentity : CATransform3DMakeTranslation(0, 3.5, 0),
            duration: duration, ease: Self.flapEase)
        let last = previews.count - 1
        for (index, card) in previews.enumerated() {
            let delay = open ? Double(index) * Self.stagger : Double(last - index) * Self.stagger / 2
            set(card, "transform", open ? previewOpen(index) : Self.previewRest,
                duration: duration, delay: delay, ease: open ? Self.fanEase : Self.flapEase)
            set(card, "opacity", Float(open ? 1 : 0), duration: 0.16,
                delay: open ? delay : delay + 0.14, ease: CAMediaTimingFunction(name: .easeInEaseOut))
        }
        frontFill.colors = isDropTargeted
            ? [NSColor(hex: 0x6a6c76).cgColor, NSColor(hex: 0x42434d).cgColor]
            : [NSColor(hex: 0x555760).cgColor, NSColor(hex: 0x36373f).cgColor]
        frontFill.borderColor = NSColor.white.withAlphaComponent(isDropTargeted ? 0.65 : 0.12).cgColor
        frontFill.borderWidth = isDropTargeted ? 1 : 0.5
        CATransaction.commit()
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        syncOpen()
        ShelfTooltipPopover.shared.scheduleShow(text: item.title, for: self)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        syncOpen()
        ShelfTooltipPopover.shared.hide()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        ShelfService.shared.noteInteraction()
        window?.makeKey()
        ShelfTooltipPopover.shared.hide()
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        ShelfService.shared.openFolder(item.id)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        ShelfService.shared.noteInteraction()
        ShelfTooltipPopover.shared.hide()
        let strings = L10n.shared.s
        let menu = NSMenu()
        let pin = NSMenuItem(title: isPinned ? strings.shelfActionUnpin : strings.shelfActionPin,
                             action: #selector(togglePin), keyEquivalent: "")
        pin.target = self
        pin.image = NSImage(systemSymbolName: isPinned ? "pin.slash" : "pin", accessibilityDescription: nil)
        menu.addItem(pin)
        let ungroup = NSMenuItem(title: FeatureStrings.shelfFolders(L10n.shared.language).dissolveFolder,
                                 action: #selector(dissolve), keyEquivalent: "")
        ungroup.target = self
        ungroup.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        menu.addItem(ungroup)
        return menu
    }

    override func accessibilityPerformPress() -> Bool {
        ShelfService.shared.openFolder(item.id)
        return true
    }

    @objc private func togglePin() { ShelfService.shared.toggleItemPin(item.id) }
    @objc private func dissolve() { ShelfService.shared.dissolveFolder(item.id) }

    // MARK: Drops

    private func dropOperation(for sender: NSDraggingInfo) -> NSDragOperation {
        let shelf = ShelfService.shared
        guard shelf.canMergePasteboard(sender.draggingPasteboard, into: item.id) else { return [] }
        return shelf.isInternalDragActive ? .move : .copy
    }

    private func setDropTargeted(_ targeted: Bool) {
        guard isDropTargeted != targeted else { return }
        isDropTargeted = targeted
        syncOpen()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = dropOperation(for: sender)
        setDropTargeted(operation != [])
        if operation != [] { ShelfService.shared.noteInteraction() }
        return operation
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = dropOperation(for: sender)
        setDropTargeted(operation != [])
        return operation
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { setDropTargeted(false) }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        ShelfService.shared.canMergePasteboard(sender.draggingPasteboard, into: item.id)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let merged = ShelfService.shared.merge(draggingInfo: sender, into: item.id)
        setDropTargeted(false)
        pendingRebuildAfterDrag = merged
        return merged
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        setDropTargeted(false)
        // The same late rebuild as ShelfTileView: SwiftUI lags while the drag unwinds.
        guard pendingRebuildAfterDrag, let scroll = superview?.enclosingScrollView else { return }
        pendingRebuildAfterDrag = false
        let shelf = ShelfService.shared
        ShelfTilesView.rebuildTiles(scroll: scroll, items: shelf.visibleItems, selection: shelf.selection,
                                   expandedBatches: shelf.expandedBatches, pinnedIDs: shelf.pinnedIDs)
    }
}

private extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
                  green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
}

private extension NSImage {
    func tinted(_ color: NSColor) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        return image
    }
}
