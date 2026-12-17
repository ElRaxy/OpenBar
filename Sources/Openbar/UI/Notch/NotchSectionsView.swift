// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// An in-place destination gallery. It only observes navigation, never the
/// contents or services of the sections represented by its buttons.
struct NotchSectionsView: View {
    @ObservedObject var service: NotchService
    @ObservedObject private var l10n = L10n.shared
    private var sections: [NotchModule] { service.filteredSections }

    var body: some View {
        Group {
            if sections.isEmpty {
                NotchEmptyView(symbol: "magnifyingglass", message: FeatureStrings.clipboard(l10n.language).noResults)
            } else {
                NotchSectionGallery(sections: sections, columns: service.geometry.sectionColumns,
                                    visibleRows: service.geometry.sectionRows(count: sections.count),
                                    firstRow: service.sectionRow, current: service.selected,
                                    highlighted: service.highlightedSection, language: l10n.language,
                                    select: service.select, showRow: service.showSectionRow,
                                    scroll: service.scrollSections(by:))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: sections) { _, visible in
            if !visible.contains(where: { $0 == service.highlightedSection }) {
                service.highlightedSection = visible.first
            }
        }
    }
}

/// The gallery's tiles: each page's colour square with its name under it.
/// The open page's name sits on a white pill; the keyboard's choice wears a
/// white ring around its square.
///
/// Rows step in whole, so the grid always rests on a row boundary; a dot per
/// resting position shows where it is and that more rows follow. Rows that
/// have stepped away keep their place for the motion but take no clicks.
struct NotchSectionGallery: View {
    let sections: [NotchModule]
    let columns: Int
    let visibleRows: Int
    let firstRow: Int
    let current: NotchModule
    let highlighted: NotchModule?
    let language: AppLanguage
    let select: (NotchModule) -> Void
    let showRow: (Int) -> Void
    let scroll: (Int) -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var text: NotchStrings { FeatureStrings.notch(language) }
    private static let pitch = NotchLayout.sectionTileHeight + NotchLayout.sectionSpacing

    var body: some View {
        let rows = NotchSectionPaging.rows(count: sections.count, columns: columns)
        let positions = NotchSectionPaging.positions(rows: rows, visible: visibleRows)
        let first = NotchSectionPaging.clamped(firstRow, rows: rows, visible: visibleRows)
        let shown = first..<(first + visibleRows)
        return VStack(spacing: NotchLayout.sectionSpacing) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: NotchLayout.sectionColumnSpacing) {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = row * columns + column
                        if index < sections.count {
                            tile(sections[index], visible: shown.contains(row))
                        } else {
                            Color.clear.frame(maxWidth: .infinity).frame(height: NotchLayout.sectionTileHeight)
                        }
                    }
                }
                .allowsHitTesting(shown.contains(row))
                .accessibilityHidden(!shown.contains(row))
            }
        }
        .offset(y: -CGFloat(first) * Self.pitch)
        .frame(height: NotchLayout.railHeight(rows: visibleRows, rowHeight: NotchLayout.sectionTileHeight,
                                              spacing: NotchLayout.sectionSpacing), alignment: .top)
        // Rows that stepped away hide above and below; names keep the gap
        // beside the outer columns, as they do between columns.
        .mask { Rectangle().padding(.horizontal, -NotchLayout.sectionColumnSpacing / 2) }
        .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0), value: first)
        .accessibilityScrollAction { edge in
            if edge == .bottom { scroll(1) }
            else if edge == .top { scroll(-1) }
        }
        // In the island's margin, so the columns keep the page's width
        // whether or not more rows follow.
        .overlay(alignment: .topTrailing) {
            indicator(positions: positions, current: first)
                .frame(width: NotchLayout.sectionIndicatorWidth, alignment: .trailing)
                .offset(x: NotchLayout.sectionIndicatorWidth + 2)
        }
        .accessibilityHint(text.sectionKeyboardHint)
    }

    /// One dot per resting position, the current one lit. Clicking a dot
    /// rests the gallery there; the wheel and the arrow keys step rows.
    @ViewBuilder private func indicator(positions: Int, current: Int) -> some View {
        if positions > 1 {
            VStack(spacing: 5) {
                ForEach(0..<positions, id: \.self) { position in
                    Button { showRow(position) } label: {
                        Circle()
                            .fill(.white.opacity(position == current ? 0.9 : contrast == .increased ? 0.5 : 0.28))
                            .frame(width: 6, height: 6)
                            .frame(width: 12, height: 12)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: current)
            .accessibilityHidden(true)
        }
    }

    private func tile(_ module: NotchModule, visible: Bool) -> some View {
        let open = current == module
        let title = module.title(language)
        let shortcut = "⌥⌘" + module.shortcutKey.uppercased()
        return Button { select(module) } label: {
            VStack(spacing: 5) {
                NotchSectionIcon(module: module, ringed: highlighted == module)
                    .padding(.top, NotchLayout.sectionIconTop)
                NotchSectionName(name: module.galleryTitle(language), open: open)
                    .frame(height: NotchLayout.sectionTileHeight - NotchLayout.sectionIconTop
                           - NotchLayout.sectionIconSide - 5)
            }
            .frame(maxWidth: .infinity)
            .frame(height: NotchLayout.sectionTileHeight, alignment: .top)
            .contentShape(Rectangle())
        }
        // The square answers the pointer itself; a wash would frame the frame.
        .buttonStyle(NotchButtonStyle(cornerRadius: 14, lifts: false, highlights: false))
        .accessibilityLabel(title)
        .accessibilityAddTraits(open ? .isSelected : [])
        .accessibilityIdentifier("notch.module.\(module.rawValue)")
        // A stepped-away row sits under the header, clipped; it keeps no
        // tooltip there.
        .help(visible ? title + "  " + shortcut : "")
    }
}

/// A page's icon, as Raycast draws its modes (measured on raycast.com): the
/// same dark square for every page, lit from above along its edge, with a
/// grey glyph of one weight, never an app's icon or a colour. The keyboard's
/// choice is lit and grows upward, as Raycast's chosen mode does; the pointer
/// only warms a square a little.
struct NotchSectionIcon: View {
    let module: NotchModule
    var ringed = false
    @State private var hovered = false
    @Environment(\.colorSchemeContrast) private var contrast

    // Raycast: 0.11 to 0.075 at rest; the chosen one 0.49 to 0.17 with a 0.54 rim.
    static let tile = [Color(white: 0.115), Color(white: 0.075)]
    static let warmTile = [Color(white: 0.16), Color(white: 0.10)]
    static let litTile = [Color(white: 0.47), Color(white: 0.17)]
    static let rim = [Color.white.opacity(0.16), Color.white.opacity(0.06)]
    static let litRim = [Color.white.opacity(0.55), Color.white.opacity(0.12)]
    static let litScale: CGFloat = 1.1

    /// Drawn a little inside its cell, so each square reads with its name and not as one block.
    static let drawnSide: CGFloat = 50

    var body: some View {
        let side = Self.drawnSide
        let shape = RoundedRectangle(cornerRadius: side * 0.24, style: .continuous)
        let glyph = Color.white.opacity(ringed || contrast == .increased ? 1 : hovered ? 0.85 : 0.62)
        Group {
            if case .github? = module.realIcon {
                NotchGitHubMark().fill(glyph).frame(width: side * 0.34, height: side * 0.34)
            } else {
                SymbolImage(module.symbol).font(.system(size: 19, weight: .medium))
                    .foregroundStyle(glyph)
            }
        }
        .frame(width: side, height: side)
        .background(LinearGradient(colors: ringed ? Self.litTile : hovered ? Self.warmTile : Self.tile,
                                   startPoint: .top, endPoint: .bottom), in: shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: ringed ? Self.litRim : Self.rim,
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .shadow(color: .white.opacity(ringed ? 0.14 : 0), radius: 10)
        .scaleEffect(ringed ? Self.litScale : 1, anchor: .bottom)
        .onHover { hovered = $0 }
        .frame(width: NotchLayout.sectionIconSide, height: NotchLayout.sectionIconSide)
        .accessibilityHidden(true)
    }
}

/// A page's name under its square, light grey. It may use the gap beside its
/// column and shrinks to 11 points before it would be cut. The open page's
/// name is white and semibold.
struct NotchSectionName: View {
    let name: String
    let open: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Text(name)
            .font(.system(size: 12, weight: open ? .semibold : .medium))
            .foregroundStyle(.white.opacity(open || contrast == .increased ? 1 : 0.62))
            .lineLimit(1)
            .minimumScaleFactor(NotchLayout.sectionNameLeastSize / 12)
            .allowsTightening(true)
            .frame(maxWidth: .infinity)
        .padding(.horizontal, -NotchLayout.sectionColumnSpacing / 2)
    }
}

/// The gallery's search lives in the header as a magnifier: the field
/// unfolds under the pointer or as soon as something is typed, since the
/// keyboard already goes to it while the gallery is open.
struct NotchSectionSearch: View {
    @ObservedObject var service: NotchService
    /// Infinite fills the room its parent gives it, up to the camera.
    var maximumFieldWidth: CGFloat = 150
    @ObservedObject private var l10n = L10n.shared
    @FocusState private var searching: Bool
    @State private var hovered = false
    @State private var fieldWidth: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var text: NotchStrings { FeatureStrings.notch(l10n.language) }
    private var expanded: Bool { hovered || !service.sectionQuery.isEmpty }

    /// The whole prompt where it fits, otherwise the plain word, and no
    /// prompt where even that would be cut, so the placeholder never ends
    /// in a letter cut in half. The magnifier and the accessibility label
    /// still say what the field is for.
    private var prompt: String {
        let font = NSFont.systemFont(ofSize: 12)
        // The field's text sits a few points inside its frame.
        func fits(_ prompt: String) -> Bool {
            (prompt as NSString).size(withAttributes: [.font: font]).width + 6 <= fieldWidth
        }
        if fits(text.searchSections) { return text.searchSections }
        return fits(l10n.s.actionSearch) ? l10n.s.actionSearch : ""
    }

    var body: some View {
        HStack(spacing: expanded ? 4 : 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(expanded ? .white : .white.opacity(0.55))
                .frame(width: expanded ? 22 : 28, height: 28)
            // The field keeps its focus at a hair's width, so typing filters
            // the gallery before the field has even shown itself.
            TextField(prompt, text: Binding(get: { service.sectionQuery }, set: service.searchSections))
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($searching)
                .frame(maxWidth: expanded ? maximumFieldWidth : 1)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fieldWidth = $0 }
                .opacity(expanded ? 1 : 0)
                .accessibilityLabel(text.searchSections)
            if !service.sectionQuery.isEmpty {
                Button { service.searchSections(""); searching = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n.s.actionClear)
            }
        }
        .padding(.trailing, expanded ? 8 : 0)
        .frame(height: 28)
        .background(.white.opacity(expanded ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .clipped()
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { hovered = hovering }
        }
        .onTapGesture { searching = true }
        .onAppear { searching = true }
        .help(text.searchSections)
    }
}
