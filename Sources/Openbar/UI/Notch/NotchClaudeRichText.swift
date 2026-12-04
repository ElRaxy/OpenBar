// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// What Claude wrote, laid out by AppKit as its Markdown means it (#363), so
/// headings, lists, quotes, code blocks and tables read as such and links
/// act as links: blue, a pointing hand over them and opened at a click,
/// while the rest stays selectable. The island's panel never activates the
/// app, so the cursor is set from the view's own tracking rather than cursor
/// rectangles, which only an active app's key window gets.
struct NotchClaudeRichText: NSViewRepresentable {
    /// The agent's text as written.
    let markdown: String
    let size: CGFloat
    var color: NSColor = .white.withAlphaComponent(0.88)
    var lineSpacing: CGFloat = 0
    /// Lines shown at most; none for all of them.
    var maxLines = 0

    static let linkColor = NSColor(red: 0.42, green: 0.66, blue: 1.0, alpha: 1)

    /// What the view last laid out, so the page's every-second refresh
    /// neither parses again nor drops a selection.
    final class Coordinator {
        var shown: (markdown: String, size: CGFloat, color: NSColor, lineSpacing: CGFloat, unboxed: Bool)?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NotchLinkTextView {
        // TextKit 1, which lays out the tables and boxes code and quotes sit in.
        let view = NotchLinkTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.linkTextAttributes = [.foregroundColor: Self.linkColor, .cursor: NSCursor.pointingHand]
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateNSView(_ view: NotchLinkTextView, context: Context) {
        let shown = context.coordinator.shown
        // A line limit over boxed text can hang TextKit 1 for good, so text
        // cut to a few lines goes without its boxes.
        let unboxed = maxLines > 0
        if shown?.markdown != markdown || shown?.size != size || shown?.color != color || shown?.lineSpacing != lineSpacing
            || shown?.unboxed != unboxed {
            // No limit while the text changes, so boxed text never meets one.
            view.textContainer?.maximumNumberOfLines = 0
            view.textStorage?.setAttributedString(
                NotchClaudeMarkdown.attributed(markdown, size: size, color: color, lineSpacing: lineSpacing, maxLines: maxLines))
            context.coordinator.shown = (markdown, size, color, lineSpacing, unboxed)
        }
        view.textContainer?.maximumNumberOfLines = maxLines
        view.textContainer?.lineBreakMode = maxLines > 0 ? .byTruncatingTail : .byWordWrapping
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NotchLinkTextView, context: Context) -> CGSize? {
        guard let container = view.textContainer, let layout = view.layoutManager else { return nil }
        let width = max(1, proposal.width ?? 400)
        container.containerSize = CGSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(layout.usedRect(for: container).height))
    }
}

/// A text view that shows a pointing hand over its links even in a panel
/// that never becomes the active app's.
final class NotchLinkTextView: NSTextView {
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        (link(at: convert(event.locationInWindow, from: nil)) == nil ? NSCursor.iBeam : NSCursor.pointingHand).set()
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        // A link opens at once; the panel would otherwise take the first
        // click only to come forward.
        if let url = link(at: convert(event.locationInWindow, from: nil)) {
            NSWorkspace.shared.open(url)
            return
        }
        super.mouseDown(with: event)
    }

    /// The link under a point, only where a glyph of it actually is.
    func link(at point: NSPoint) -> URL? {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage, storage.length > 0 else {
            return nil
        }
        var fraction: CGFloat = 0
        let glyph = layout.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: &fraction)
        guard layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(point) else {
            return nil
        }
        let index = layout.characterIndexForGlyph(at: glyph)
        guard index < storage.length else { return nil }
        let value = storage.attribute(.link, at: index, effectiveRange: nil)
        return (value as? URL) ?? (value as? String).flatMap(URL.init(string:))
    }
}
