// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// An in-place destination gallery. It only observes navigation, never the
/// contents or services of the sections represented by its buttons.
struct NotchSectionsView: View {
    @ObservedObject var service: NotchService
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        let sections = service.filteredSections
        let cells = service.sectionCells
        Group {
            if cells.isEmpty {
                NotchEmptyView(symbol: "magnifyingglass", message: FeatureStrings.clipboard(l10n.language).noResults)
            } else {
                NotchSectionGallery(cells: cells, count: sections.count, columns: service.geometry.sectionColumns,
                                    visibleRows: service.geometry.sectionRows(count: cells.count),
                                    firstRow: service.sectionRow, current: service.selected,
                                    highlighted: service.highlightedCell, language: l10n.language,
                                    highlight: service.highlightSectionCell, activate: service.activateSectionCell,
                                    showRow: service.showSectionRow, scroll: service.scrollSections(by:))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: cells) { _, visible in
            if let choice = service.highlightedCell, visible.contains(choice) { return }
            if let first = visible.first { service.highlightSectionCell(first) }
        }
    }
}

struct NotchSectionGallery: View {
    let cells: [NotchSectionCell]
    let count: Int
    let columns: Int
    let visibleRows: Int
    let firstRow: Int
    let current: NotchModule
    let highlighted: NotchSectionCell?
    let language: AppLanguage
    let highlight: (NotchSectionCell) -> Void
    let activate: (NotchSectionCell) -> Void
    let showRow: (Int) -> Void
    let scroll: (Int) -> Void
    var animateEntrance = true
    @Namespace private var selection
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var text: NotchStrings { FeatureStrings.notch(language) }

    var body: some View {
        let rows = NotchSectionPaging.rows(count: cells.count, columns: columns)
        let positions = NotchSectionPaging.positions(rows: rows, visible: visibleRows)
        let first = NotchSectionPaging.clamped(firstRow, rows: rows, visible: visibleRows)
        let shown = first..<(first + visibleRows)
        let height = CGFloat(visibleRows) * NotchLayout.sectionPitch
        return GeometryReader { proxy in
            let width = proxy.size.width
            VStack(spacing: NotchLayout.sectionNameGap - NotchLayout.sectionSpacing) {
                ZStack(alignment: .topLeading) {
                    ForEach(Array(cells.enumerated()), id: \.element) { index, cell in
                        let row = index / columns
                        tile(cell, index: index, visible: shown.contains(row))
                            .position(x: center(index, width: width),
                                      y: CGFloat(row) * NotchLayout.sectionPitch + NotchLayout.sectionIconSide / 2)
                            .allowsHitTesting(shown.contains(row))
                            .accessibilityHidden(!shown.contains(row))
                    }
                }
                .offset(y: -CGFloat(first) * NotchLayout.sectionPitch)
                .frame(width: width, height: height, alignment: .top)
                .clipped()
                .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0), value: first)
                if let highlighted, let index = cells.firstIndex(of: highlighted) {
                    NotchSectionName(name: name(highlighted), center: center(index, width: width), width: width)
                }
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.22, bounce: 0), value: highlighted)
        }
        .frame(height: NotchLayout.sectionTileHeight + CGFloat(visibleRows - 1) * NotchLayout.sectionPitch)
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

    private func center(_ index: Int, width: CGFloat) -> CGFloat {
        let gap = NotchLayout.sectionColumnSpacing
        let step = (width + gap) / CGFloat(columns)
        return (CGFloat(index % columns) + 0.5) * step - gap / 2
    }

    private func name(_ cell: NotchSectionCell) -> String {
        switch cell {
        case .section(let module): return module.galleryTitle(language)
        case .more: return FeatureStrings.notchClaudeSessions(language).showAll(count)
        case .less: return FeatureStrings.notchClaudeSessions(language).showLess
        }
    }

    /// One dot per resting position, the current one lit. Clicking a dot
    /// rests the gallery there; the wheel and the arrow keys step rows. Each
    /// dot takes clicks over 24 × 24 pt, so they stand 24 pt apart.
    @ViewBuilder private func indicator(positions: Int, current: Int) -> some View {
        if positions > 1 {
            let area = NotchHitArea(width: NotchLayout.sectionIndicatorWidth, height: NotchLayout.sectionIndicatorWidth)
            VStack(spacing: 2 * area.vertical) {
                ForEach(0..<positions, id: \.self) { position in
                    Button { showRow(position) } label: {
                        Circle()
                            .fill(.white.opacity(position == current ? 0.9 : contrast == .increased ? 0.5 : 0.28))
                            .frame(width: 6, height: 6)
                            .frame(width: NotchLayout.sectionIndicatorWidth, height: NotchLayout.sectionIndicatorWidth)
                            .notchHitMargin(area)
                    }
                    .buttonStyle(.plain)
                    .notchHitMarginGivenBack(area)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: current)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func tile(_ cell: NotchSectionCell, index: Int, visible: Bool) -> some View {
        let button = Button { activate(cell) } label: {
            NotchSectionIcon(cell: cell, chosen: cell == highlighted, selection: selection)
        }
        .buttonStyle(SectionCircleStyle(index: index, animateEntrance: animateEntrance) {
            if visible, cell != highlighted { highlight(cell) }
        })

        if case .section(let module) = cell {
            let title = module.title(language)
            let shortcut = "⌥⌘" + module.shortcutKey.uppercased()
            let open = current == module
            button
                // The open page wears a thin ring just outside its circle: one
                // mark fewer than a dot beside the pill and the white disc.
                .overlay {
                    if open {
                        Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5)
                            .frame(width: NotchSectionIcon.drawnSide + 6, height: NotchSectionIcon.drawnSide + 6)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .accessibilityLabel(title)
                .accessibilityAddTraits(open ? .isSelected : [])
                .accessibilityIdentifier("notch.module.\(module.rawValue)")
                .help(visible ? title + "  " + shortcut : "")
        } else {
            button.accessibilityLabel(name(cell))
        }
    }
}

private struct SectionCircleStyle: ButtonStyle {
    let index: Int
    let animateEntrance: Bool
    let hover: () -> Void
    @State private var hovered = false
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var entrance: Animation {
        reduceMotion ? .easeOut(duration: 0.15)
            : .timingCurve(0.23, 1, 0.32, 1, duration: 0.26).delay(Double(index) * 0.025)
    }

    func makeBody(configuration: Configuration) -> some View {
        let shown = appeared || !animateEntrance
        let scale: CGFloat = configuration.isPressed ? 0.94 : hovered ? 1.06 : 1
        let response = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.16)
        return configuration.label
            .background { glass.animation(response, value: hovered) }
            .animation(reduceMotion ? nil : response) { content in
                content.scaleEffect(reduceMotion ? 1 : scale)
            }
            .frame(width: NotchLayout.sectionIconSide, height: NotchLayout.sectionIconSide)
            .contentShape(Circle())
            .onHover { inside in
                hovered = inside
                if inside { hover() }
            }
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 0.9)
            .animation(entrance, value: appeared)
            .onAppear { appeared = true }
    }

    @ViewBuilder private var glass: some View {
#if compiler(>=6.2)
        if #available(macOS 26, *), !reduceTransparency {
            Circle().fill(.white.opacity(hovered ? 0.16 : 0.08))
                .glassEffect(.regular.interactive(), in: .circle)
        } else {
            drawnGlass
        }
#else
        drawnGlass
#endif
    }

    /// Light catches the top edge and, fainter, the bottom one.
    private var drawnGlass: some View {
        Circle()
            .fill(LinearGradient(colors: [.white.opacity(hovered ? 0.28 : 0.20),
                                          .white.opacity(hovered ? 0.16 : 0.10)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay {
                Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.06),
                                                               .white.opacity(0.20)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
    }
}

struct NotchSectionIcon: View {
    let cell: NotchSectionCell
    let chosen: Bool
    let selection: Namespace.ID
    @State private var bounces = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let drawnSide: CGFloat = 50

    private var symbol: String {
        switch cell {
        case .more: return "ellipsis"
        case .less: return "chevron.up"
        case .section(let module):
            switch module {
            case .controls: return "switch.2"
            case .mixer: return "speaker.wave.2.fill"
            case .files: return "folder.fill"
            case .notifications: return "bell.fill"
            case .camera: return "web.camera.fill"
            case .downloads: return "arrow.down.circle.fill"
            case .watch: return "eye.fill"
            default: return module.symbol
            }
        }
    }

    var body: some View {
        Group {
            if cell == .section(.github) {
                NotchGitHubMark().fill(.foreground).frame(width: 22, height: 22)
            } else {
                SymbolImage(symbol).font(.system(size: 22, weight: .semibold))
                    .symbolEffect(.bounce, options: .speed(1.3), value: bounces)
                    .symbolEffectsRemoved(reduceMotion)
            }
        }
        .onChange(of: chosen) { _, now in if now { bounces += 1 } }
        .foregroundStyle(chosen ? Color.accentColor : .white)
        .frame(width: Self.drawnSide, height: Self.drawnSide)
        .background {
            if chosen {
                Circle().fill(.white)
                    .matchedGeometryEffect(id: "disc", in: selection)
                    .transition(.identity)
            }
        }
        .accessibilityHidden(true)
    }
}

struct NotchSectionName: View {
    let name: String
    let center: CGFloat
    let width: CGFloat

    var body: some View {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let measured = (name as NSString).size(withAttributes: [.font: font]).width
        let pill = min(width, ceil(measured) + 24)
        let x = min(max(center, pill / 2), width - pill / 2)
        return Text(name)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .contentTransition(.opacity)
            .frame(width: pill, height: NotchLayout.sectionNameHeight)
            .background(.white.opacity(0.14), in: Capsule())
            .position(x: x, y: NotchLayout.sectionNameHeight / 2)
            .frame(width: width, height: NotchLayout.sectionNameHeight)
            .accessibilityHidden(true)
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
