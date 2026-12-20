// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

enum SettingsRevealTests {
    @MainActor static func run(_ suite: TestSuite) {
        sectionFocus(suite)
        sidebarReveals(suite)
    }

    @MainActor private static func sectionFocus(_ suite: TestSuite) {
        let router = SettingsRouter.shared
        let previousPage = router.page
        defer { router.page = previousPage }
        let anchor = SettingsSectionAnchor.clipboardHistory
        let page = anchor.page
        let content = ScrollView {
            VStack {
                ForEach(0..<40) { index in
                    let row = SnippetLibraryRevealContract.Marker(id: "section-\(index)")
                        .frame(width: 180, height: 32)
                    if index == 37 {
                        row.settingsSectionAnchor(anchor)
                    } else {
                        row
                    }
                }
            }
        }
        .settingsSectionFocus(for: page)

        RevealViewport.run(suite, content) { viewport in
            viewport.moveAway(from: ["section-37"], showing: "section-0")
            router.request(FeatureSettingsDestination(page, sectionAnchor: anchor))
            viewport.expectVisible("section-37", attempts: 4)
        }
    }

    @MainActor private static func sidebarReveals(_ suite: TestSuite) {
        let model = SidebarModel()
        let router = SettingsRouter()
        let clearTarget = model.items[38]
        let externalTarget = model.items[39]
        let lastSearchIndex = model.group.suggestions.count - 1
        let lastSearch = model.group.suggestions[lastSearchIndex].title
        let firstSearch = model.group.suggestions[0].title
        router.request(clearTarget.destination)

        RevealViewport.run(suite, Sidebar(model: model, router: router)) { viewport in
            viewport.moveAway(from: [clearTarget.title], showing: model.items[0].title)
            model.searchQuery = "fixture"
            viewport.moveAway(from: [lastSearch], showing: firstSearch)
            model.activeSearchIndex = lastSearchIndex
            viewport.expectVisible(lastSearch)

            viewport.moveAway(from: [lastSearch, clearTarget.title], showing: firstSearch)
            model.searchQuery = ""
            viewport.expectVisible(clearTarget.title)

            viewport.moveAway(from: [externalTarget.title], showing: model.items[0].title)
            router.request(externalTarget.destination)
            viewport.expectVisible(externalTarget.title)
        }
    }

    final class SidebarModel: ObservableObject {
        @Published var searchQuery = ""
        @Published var activeSearchIndex: Int?
        let items = SettingsSectionAnchor.allCases.prefix(40).enumerated().map { index, anchor in
            SettingsSidebarItem(id: .setting(anchor),
                                destination: FeatureSettingsDestination(anchor.page, sectionAnchor: anchor),
                                title: "sidebar-\(index)", icon: "")
        }
        let group: SettingsSearchGroup = {
            let item = SettingsSearchItem(id: .page(.clipboard), destination: FeatureSettingsDestination(.clipboard),
                                          title: "Clipboard", icon: "")
            let suggestions = (0..<40).map { index in
                SettingsSearchSuggestion(id: .keyword(.clipboard, index), title: "search-\(index)", icon: "", item: item)
            }
            return SettingsSearchGroup(pageItem: item, parentMatches: false, suggestions: suggestions)
        }()
    }

    struct Sidebar: View {
        @ObservedObject var model: SidebarModel
        @ObservedObject var router: SettingsRouter
        @State var navigationFromSidebar = false
        var hasSearchQuery: Bool { !model.searchQuery.isEmpty }
        var activeSearchIndex: Int? { model.activeSearchIndex }
        var sidebarItems: [SettingsSidebarItem] { model.items }
        // Keep List selection from moving the viewport on its own.
        let sidebarSelection: Binding<SettingsSidebarItem.ID?> = .constant(nil)
        let sidebarPick: SettingsSidebarItem.ID? = nil
        let sidebarSearchFocused = false

        func routeSidebarPick(_ id: SettingsSidebarItem.ID?) {}
        func expandSelectedSection() {}
        func handleSearchKey(_ keyCode: UInt16, searchResults: [SettingsSearchSuggestion]) -> Bool { false }

        struct SearchKeyMonitor: View {
            let customSearchFocused: Bool
            let handleKey: (UInt16) -> Bool
            var body: some View { EmptyView() }
        }

        func searchResultRows(_ results: SearchResultsSnapshot) -> some View {
            ForEach(results.items) { item in
                // Natural sidebar rows: the List estimates unbuilt rows at this height.
                Label(item.title, systemImage: "circle")
                    .background(SnippetLibraryRevealContract.Marker(id: item.title))
                    .id(item.id)
            }
        }

        var normalSidebarRows: some View {
            ForEach(sidebarItems) { item in
                // Natural sidebar rows: the List estimates unbuilt rows at this height.
                Label(item.title, systemImage: "circle")
                    .background(SnippetLibraryRevealContract.Marker(id: item.title))
                    .id(item.id)
            }
        }

        var body: some View {
            sidebarList(searchResults: SearchResultsSnapshot(query: model.searchQuery,
                                                             groups: hasSearchQuery ? [model.group] : []))
        }
    }

    @MainActor
    private struct RevealViewport {
        let suite: TestSuite
        let hosting: NSView
        let window: NSWindow
        var scroll: NSScrollView? { SwitcherScrollContract.scrollView(in: hosting) }

        static func run<Content: View>(_ suite: TestSuite, _ content: Content, test: (Self) -> Void) {
            let size = CGSize(width: 360, height: 260)
            _ = NSApplication.shared
            let previousPolicy = NSApp.activationPolicy()
            NSApp.setActivationPolicy(.prohibited)
            defer { NSApp.setActivationPolicy(previousPolicy) }

            let hosting = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = hosting
            defer { window.close() }
            test(Self(suite: suite, hosting: hosting, window: window))
        }

        private func settle(until condition: () -> Bool) {
            var drained = false
            DispatchQueue.main.async { DispatchQueue.main.async { drained = true } }
            let deadline = Date().addingTimeInterval(0.5)
            repeat {
                hosting.layoutSubtreeIfNeeded()
                if drained && condition() { return }
                RunLoop.main.run(until: min(deadline, Date().addingTimeInterval(0.012)))
            } while Date() < deadline
            hosting.layoutSubtreeIfNeeded()
        }

        private func frame(of id: String, in scroll: NSScrollView) -> CGRect? {
            guard let frame = SnippetLibraryRevealContract.frame(of: id, in: scroll) else { return nil }
            return scroll.contentView.convert(frame, from: scroll)
        }

        private func fullyVisible(_ id: String) -> Bool {
            guard let scroll, let row = frame(of: id, in: scroll), !row.isEmpty else { return false }
            return scroll.contentView.bounds.insetBy(dx: -0.5, dy: -0.5).contains(row)
        }

        func expectVisible(_ id: String, attempts: Int = 1) {
            for _ in 0..<attempts {
                settle { fullyVisible(id) }
                if fullyVisible(id) { break }
            }
            let row = scroll.flatMap { frame(of: id, in: $0) }
            suite.expect(fullyVisible(id) && !window.isVisible,
                         "\(id) at \(String(describing: row)) must fit in the hidden Settings viewport")
        }

        func moveAway(from targets: [String], showing edge: String) {
            settle { scroll?.documentView != nil }
            // With a display awake, the previous animated reveal is still running and
            // pulls the list back down, so the top is set again on every pass.
            func moveToTop() {
                guard let scroll else { return }
                let clip = scroll.contentView
                clip.scroll(to: CGPoint(x: clip.bounds.minX, y: clip.documentRect.minY))
                scroll.reflectScrolledClipView(clip)
            }
            moveToTop()
            func movedAway() -> Bool {
                guard let scroll, fullyVisible(edge) else { return false }
                return targets.allSatisfy { id in
                    guard let row = frame(of: id, in: scroll) else { return true }
                    return !scroll.contentView.bounds.intersects(row)
                }
            }
            settle {
                if movedAway() { return true }
                moveToTop()
                return false
            }
            suite.expect(movedAway(), "\(targets) must be outside the viewport with \(edge) visible before revealing")
        }
    }
}
