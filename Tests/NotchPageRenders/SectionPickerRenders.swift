// SPDX-License-Identifier: GPL-3.0-or-later
//
// The section gallery (⌘K) as it is today and three candidate layouts, drawn
// in the island with the real tile face, symbols, titles, shortcuts, band and
// search. Thirteen sections, Sessions open, as on the 14-12 screenshot. The
// candidates live only here until one is chosen; the app is unchanged.
//
// Besides the pictures it prints the facts each layout is judged on: the
// island's height, the click target, the keys from the open page to every
// other one (computed with the island's own grid walk and Tab order) and the
// letters the filter needs before a page comes first.

import AppKit
import SwiftUI

@MainActor
enum SectionPickerRenders {
    /// The default order without clipboard, captures, system, tools, notes, RSS and weather.
    static let modules: [NotchModule] = [.controls, .mixer, .music, .files, .calendar, .notifications, .timer,
                                         .camera, .downloads, .agents, .sessions, .watch, .github]
    static let current: NotchModule = .sessions
    static let language: AppLanguage = .es

    /// "Spacious" beside a 14-inch MacBook Pro's camera, as the page renders.
    static let geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                                        cameraWidth: PageRender.cameraWidth, layout: .spacious)

    /// Variant B: what each section is for, in three short groups.
    static let groups: [(String, [NotchModule])] = [
        ("Ahora", [.music, .calendar, .timer, .notifications]),
        ("Agentes", [.sessions, .agents, .watch, .github]),
        ("Mac", [.controls, .mixer, .files, .downloads, .camera]),
    ]

    static let launcherColumns = 7
    static let listColumns = 2

    static func title(_ module: NotchModule) -> String { module.title(language) }

    /// The candidates' names: the page's own title where it is one or two
    /// words, a shorter one where it would be cut under a 56 pt square. New
    /// copy (Spanish only here); the filter still reads the full title.
    static func shortTitle(_ module: NotchModule) -> String {
        switch module {
        case .mixer: return "Sonido"
        case .music: return "Música"
        case .notifications: return "Avisos"
        case .camera: return "Cámara"
        case .agents: return "Uso de IA"
        default: return title(module)
        }
    }
    static func shortcut(_ module: NotchModule) -> String { "⌥⌘" + module.shortcutKey.uppercased() }

    static func run() {
        let antesRows = NotchSectionPaging.rows(count: modules.count, columns: geometry.sectionColumns)
        let antesHeight = NotchLayout.railHeight(rows: antesRows, rowHeight: NotchLayout.sectionTileHeight,
                                                 spacing: NotchLayout.sectionSpacing)
        let shown = [
            ("selector-antes", antesHeight, AnyView(SelectorToday())),
            ("selector-a", SelectorLauncher.height, AnyView(SelectorLauncher())),
            ("selector-b", SelectorGrouped.height, AnyView(SelectorGrouped())),
            ("selector-c", SelectorList.height, AnyView(SelectorList())),
        ]
        for (name, height, page) in shown {
            let image = PageRender.render(name, height: height) { page }
            if let image { print("hecho \(name) alto_isla_pt=\(image.height / 2) alto_pagina_pt=\(Int(height))") }
        }
        facts(antesHeight: antesHeight)
    }

    // MARK: Facts

    static func facts(antesHeight: CGFloat) {
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        for module in modules {
            let width = (title(module) as NSString).size(withAttributes: [.font: font]).width
            let short = (shortTitle(module) as NSString).size(withAttributes: [.font: font]).width
            print("hecho titulo \(module.rawValue) «\(title(module))» \(shortcut(module)) ancho_12pt=\(Int(width.rounded(.up))) "
                  + "corto «\(shortTitle(module))» ancho_corto_12pt=\(Int(short.rounded(.up)))")
        }
        print("hecho antes columnas=\(geometry.sectionColumns) filas_visibles_amplio=\(geometry.sectionRows(count: modules.count)) "
              + "pagina_amplio_pt=\(Int(geometry.sectionPickerSize(count: modules.count).height)) alto_todas_filas_pt=\(Int(antesHeight))")
        let order = groups.flatMap(\.1)
        let layouts: [(String, [NotchModule], Int?)] = [
            ("antes", modules, geometry.sectionColumns),
            ("a", modules, launcherColumns),
            ("b", order, nil),
            ("c", modules, listColumns),
        ]
        for (name, list, columns) in layouts {
            let keys = list.map { keySteps(from: current, to: $0, in: list, columns: columns) }
            let letters = list.map { lettersUntilFirst($0, in: list) }
            let shortLetters = list.map { lettersUntilFirst($0, in: list, short: true) }
            let others = keys.enumerated().filter { list[$0.offset] != current }.map(\.element)
            let mean = Double(others.reduce(0, +)) / Double(others.count)
            print("hecho teclas \(name) flechas=\(columns != nil) media=\(String(format: "%.2f", mean)) max=\(others.max() ?? 0) "
                  + "letras_media=\(String(format: "%.2f", Double(letters.reduce(0, +)) / Double(letters.count))) letras_max=\(letters.max() ?? 0) "
                  + "letras_corto_media=\(String(format: "%.2f", Double(shortLetters.reduce(0, +)) / Double(shortLetters.count))) "
                  + "letras_corto_max=\(shortLetters.max() ?? 0)")
            for (index, module) in list.enumerated() {
                print("hecho teclas \(name) \(module.rawValue) movimientos=\(keys[index]) letras=\(letters[index]) "
                      + "letras_corto=\(shortLetters[index])")
            }
        }
    }

    /// The fewest arrow, Tab or Shift-Tab presses from one tile to another,
    /// with the island's own moves (handleSectionKey). Without columns, Tab only.
    static func keySteps(from start: NotchModule, to target: NotchModule, in list: [NotchModule], columns: Int?) -> Int {
        guard let from = list.firstIndex(of: start), let to = list.firstIndex(of: target) else { return -1 }
        var distance = [from: 0], queue = [from]
        while !queue.isEmpty {
            let index = queue.removeFirst()
            if index == to { return distance[index]! }
            var next = [true, false].compactMap { backwards in
                NotchSupport.adjacentModule(to: list[index], modules: list, backwards: backwards).flatMap { list.firstIndex(of: $0) }
            }
            if let columns {
                let directions: [QuickToolsSupport.GridDirection] = [.left, .right, .up, .down]
                next += directions.map {
                    QuickToolsSupport.gridIndex(after: index, count: list.count, flow: .rows(columns: columns), direction: $0)
                }
            }
            for candidate in next where distance[candidate] == nil {
                distance[candidate] = distance[index]! + 1
                queue.append(candidate)
            }
        }
        return -1
    }

    /// Letters of the page's own name typed before it is the first match, so
    /// Return opens it (the island's filter and its highlighted first match).
    /// With `short`, the name typed is the candidates' and the filter reads it
    /// too, which the island does not do today.
    static func lettersUntilFirst(_ module: NotchModule, in list: [NotchModule], short: Bool = false) -> Int {
        let name = Array(short ? shortTitle(module) : title(module))
        for count in 1...name.count {
            let query = String(name.prefix(count))
            let matches = NotchSupport.filteredModules(list, query: query) { item in
                let music = item == .music ? FeatureStrings.notch(language).music : ""
                return [item.title(language), item.rawValue, music, short ? shortTitle(item) : ""].joined(separator: " ")
            }
            if matches.first == module { return count }
        }
        return name.count
    }

    /// One colour per section, dark enough that a white glyph keeps 3:1.
    static func tint(_ module: NotchModule) -> Color {
        switch module {
        case .controls: return Color(red: 0.42, green: 0.44, blue: 0.5)
        case .mixer: return Color(red: 0.66, green: 0.24, blue: 0.62)
        case .music: return Color(red: 0.85, green: 0.17, blue: 0.38)
        case .files: return Color(red: 0.6, green: 0.42, blue: 0.08)
        case .calendar: return Color(red: 0.78, green: 0.17, blue: 0.2)
        case .notifications: return Color(red: 0.16, green: 0.38, blue: 0.76)
        case .timer: return Color(red: 0.72, green: 0.48, blue: 0.0)
        case .camera: return Color(red: 0.05, green: 0.45, blue: 0.68)
        case .downloads: return Color(red: 0.13, green: 0.55, blue: 0.25)
        case .agents: return Color(red: 0.55, green: 0.28, blue: 0.8)
        case .sessions: return Color(red: 0.8, green: 0.36, blue: 0.22)
        case .watch: return Color(red: 0.0, green: 0.5, blue: 0.45)
        case .github: return Color(red: 0.24, green: 0.27, blue: 0.33)
        default: return Color(red: 0.42, green: 0.44, blue: 0.5)
        }
    }
}

// MARK: Today

/// NotchSectionsView's gallery with every row in view, as on the screenshot:
/// the same columns, tile face, button style, band and search.
private struct SelectorToday: View {
    private let look = NotchIslandLook()
    @AppStorage(DefaultsKey.notchShowSectionTileLabels) private var showsLabels = false

    var body: some View {
        let modules = SectionPickerRenders.modules
        let columns = SectionPickerRenders.geometry.sectionColumns
        let rows = NotchSectionPaging.rows(count: modules.count, columns: columns)
        HStack(spacing: 0) {
            VStack(spacing: NotchLayout.sectionSpacing) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: NotchLayout.sectionSpacing) {
                        ForEach(0..<columns, id: \.self) { column in
                            let index = row * columns + column
                            if index < modules.count {
                                tile(modules[index])
                            } else {
                                Color.clear.frame(maxWidth: .infinity).frame(height: NotchLayout.sectionTileHeight)
                            }
                        }
                    }
                }
            }
            Color.clear.frame(width: NotchLayout.sectionIndicatorWidth)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .notchBand(leading: {
            HStack(spacing: 6) {
                NotchIconButton(symbol: "chevron.left", title: L10n.shared.s.obBack) {}
                NotchSectionSearch(service: .shared, maximumFieldWidth: .infinity)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        })
    }

    private func tile(_ module: NotchModule) -> some View {
        let current = module == SectionPickerRenders.current
        return Button {} label: {
            NotchSectionTileFace(module: module, title: SectionPickerRenders.title(module),
                                 shortcut: SectionPickerRenders.shortcut(module), style: look.style,
                                 showsLabels: showsLabels, highlighted: current, current: current,
                                 lit: !look.liquidGlassIsland)
                .frame(maxWidth: .infinity)
                .frame(height: NotchLayout.sectionTileHeight)
        }
        .modifier(NotchSectionTileButton(style: look.style))
    }
}

// MARK: Shared parts of the candidates

/// "‹ Ir a…" where the page's name goes, and the same search as today.
private struct SelectorBand: ViewModifier {
    var search = true

    func body(content: Content) -> some View {
        content.notchBand(leading: {
            NotchBandBackButton(title: "Ir a…") {}
        }, trailing: {
            if search { NotchSectionSearch(service: .shared) }
        })
    }
}

/// A section's colour square with its white glyph. The keyboard's choice wears
/// a white ring a little outside it.
private struct SelectorIcon: View {
    let module: NotchModule
    let side: CGFloat
    var highlighted = false

    var body: some View {
        let radius = side * 0.28
        SymbolImage(module.symbol)
            .font(.system(size: side * 0.43, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(SectionPickerRenders.tint(module), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                if highlighted {
                    RoundedRectangle(cornerRadius: radius + 3.5, style: .continuous)
                        .strokeBorder(.white, lineWidth: 2.5)
                        .padding(-3.5)
                }
            }
            .accessibilityHidden(true)
    }
}

/// A section's name under its icon. The open page's name is black on a white
/// pill, so where one is reads without looking for a small mark.
private struct SelectorName: View {
    let module: NotchModule
    var size: CGFloat = 12

    var body: some View {
        let current = module == SectionPickerRenders.current
        Text(SectionPickerRenders.shortTitle(module))
            .font(.system(size: size, weight: current ? .bold : .medium))
            .foregroundStyle(current ? Color.black : Color.white.opacity(0.92))
            .lineLimit(1)
            // A name a little wider than its cell keeps its size and reaches
            // into the gap; its neighbours' names are short.
            .fixedSize()
            .padding(.horizontal, current ? 7 : 0)
            .padding(.vertical, current ? 1.5 : 0)
            .background { if current { Capsule().fill(.white) } }
    }
}

// MARK: A · Compact launcher

/// Two rows of 56 pt colour squares with the name under each.
private struct SelectorLauncher: View {
    static let icon: CGFloat = 56
    static let spacing: CGFloat = 10
    static let cell: CGFloat = icon + 6 + 18
    static let height: CGFloat = cell * 2 + spacing

    var body: some View {
        let modules = SectionPickerRenders.modules
        let columns = SectionPickerRenders.launcherColumns
        VStack(spacing: Self.spacing) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 2) {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = row * columns + column
                        if index < modules.count { cell(modules[index]) } else { Color.clear.frame(maxWidth: .infinity) }
                    }
                }
                .frame(height: Self.cell)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(SelectorBand())
    }

    private func cell(_ module: NotchModule) -> some View {
        VStack(spacing: 6) {
            SelectorIcon(module: module, side: Self.icon, highlighted: module == SectionPickerRenders.current)
            SelectorName(module: module)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: B · Grouped

/// Three short rows with what they are for at the start of each.
private struct SelectorGrouped: View {
    static let icon: CGFloat = 44
    static let row: CGFloat = icon + 5 + 16
    static let gap: CGFloat = 14
    static let height: CGFloat = row * 3 + gap * 2
    static let labelWidth: CGFloat = 62

    var body: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            ForEach(SectionPickerRenders.groups, id: \.0) { group in
                HStack(alignment: .top, spacing: 0) {
                    Text(group.0)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.62))
                        .frame(width: Self.labelWidth, height: Self.icon, alignment: .leading)
                    HStack(spacing: 2) {
                        ForEach(group.1) { module in
                            VStack(spacing: 5) {
                                SelectorIcon(module: module, side: Self.icon,
                                             highlighted: module == SectionPickerRenders.current)
                                SelectorName(module: module)
                            }
                            .frame(width: 86)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: Self.row)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(SelectorBand())
    }
}

// MARK: C · List with search

/// The search field first, with the keyboard, and two columns of rows:
/// colour square, name and its direct shortcut.
private struct SelectorList: View {
    static let field: CGFloat = 38
    static let rowHeight: CGFloat = 30
    static let rowSpacing: CGFloat = 2
    static let rows = 7
    static let height: CGFloat = field + 10 + CGFloat(rows) * rowHeight + CGFloat(rows - 1) * rowSpacing

    var body: some View {
        let modules = SectionPickerRenders.modules
        let columns = SectionPickerRenders.listColumns
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                Text("Escribe para buscar una página")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: Self.field)
            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(0.5), lineWidth: 1.5)
            }
            VStack(spacing: Self.rowSpacing) {
                ForEach(0..<Self.rows, id: \.self) { row in
                    HStack(spacing: 8) {
                        ForEach(0..<columns, id: \.self) { column in
                            let index = row * columns + column
                            if index < modules.count { self.row(modules[index]) } else { Color.clear.frame(maxWidth: .infinity) }
                        }
                    }
                    .frame(height: Self.rowHeight)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(SelectorBand(search: false))
    }

    private func row(_ module: NotchModule) -> some View {
        let current = module == SectionPickerRenders.current
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return HStack(spacing: 9) {
            SelectorIcon(module: module, side: 24)
            SelectorName(module: module, size: 14)
            Spacer(minLength: 4)
            Text(SectionPickerRenders.shortcut(module))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if current { shape.fill(.white.opacity(0.14)) } }
        .overlay { if current { shape.strokeBorder(.white.opacity(0.85), lineWidth: 1.5) } }
    }
}
