// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct NotchDownloadsSettingsControls: View {
    @ObservedObject private var downloads = NotchDownloadService.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.notchDownloadsEnabled) private var enabled = true
    private var text: NotchFilesStrings { FeatureStrings.notchFiles(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(text.downloadsTitle, isOn: $enabled)
                .disabled(!AppFeature.notchDownloads.isAvailable)
            Text(text.downloadsHint).font(.caption).foregroundStyle(.secondary)
            if downloads.folderUnavailable {
                Text(text.folderUnavailable).font(.caption).foregroundStyle(.orange)
            }
            ForEach(downloads.folders) { folder in
                HStack(spacing: 8) {
                    Image(systemName: folder.unavailable ? "exclamationmark.triangle" : "folder")
                        .font(.system(size: 11))
                        .foregroundStyle(folder.unavailable ? Color.orange : .secondary)
                        .frame(width: 16)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(folder.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Text(folder.unavailable ? text.folderUnavailable : NotchDownloadsSettingsControls.origin(of: folder, text))
                            .foregroundStyle(folder.unavailable ? Color.orange : .secondary)
                            .lineLimit(2)
                    }
                    .font(.caption)
                    .help(folder.url.path)
                    Spacer(minLength: 8)
                    if !folder.bookmarks.isEmpty {
                        Button { downloads.removeFolder(folder) } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(text.removeFolder)
                        .accessibilityLabel(text.removeFolder)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Button(action: downloads.chooseFolder) {
                Label(text.addFolder, systemImage: "plus")
            }
            .controlSize(.small)
            .disabled(!AppFeature.notchDownloads.isAvailable)
        }
        .onChange(of: enabled) { NotchService.shared.syncWithPreferences() }
    }

    /// Why a folder is watched: the Mac, the browsers that save there, or
    /// the person who added it.
    static func origin(of folder: NotchDownloadFolder, _ text: NotchFilesStrings) -> String {
        var parts: [String] = []
        if folder.sources.contains(.downloads) { parts.append(text.systemFolder) }
        parts += folder.browsers
        if !folder.bookmarks.isEmpty { parts.append(text.addedFolder) }
        return parts.joined(separator: ", ")
    }
}

/// With nothing to watch the page says what it will do and offers the one
/// step that starts it, in the same voice as the island's other empty pages.
private struct NotchDownloadsSetupView: View {
    @ObservedObject private var downloads = NotchDownloadService.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.notchDownloadsEnabled) private var enabled = true
    private var text: NotchFilesStrings { FeatureStrings.notchFiles(l10n.language) }
    /// Folders are listed, yet none of them can be watched.
    private var unavailable: Bool { downloads.folders.contains { $0.unavailable } }

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: 12) {
                glyph
                copy.multilineTextAlignment(.center)
                actions
            }
            HStack(spacing: 16) {
                glyph
                VStack(alignment: .leading, spacing: 10) {
                    copy.multilineTextAlignment(.leading)
                    actions
                }
            }
        }
        .frame(maxWidth: 360)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var glyph: some View {
        Image(systemName: unavailable ? "exclamationmark.triangle" : "arrow.down.circle")
            .font(.system(size: 26, weight: .light))
            .foregroundStyle(.white.opacity(0.65))
            .frame(width: 56, height: 56)
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityHidden(true)
    }

    private var copy: some View {
        // Off, the page says what Downloads does beside its switch; on, which
        // folder to add.
        Text(unavailable && enabled ? text.folderUnavailable
             : offersSwitchOnly ? text.downloadsTitle : enabled ? text.downloadsHint : text.downloadsDescription)
            .font(.system(size: 12))
            .foregroundStyle(unavailable && enabled ? Color.orange : .white.opacity(0.65))
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Off on a Mac without the feature: there is no folder to choose and
    /// nothing to switch, so the page only names itself.
    private var offersSwitchOnly: Bool { !enabled && !AppFeature.notchDownloads.isAvailable }

    @ViewBuilder private var actions: some View {
        if offersSwitchOnly {
            EmptyView()
        } else if !enabled {
            Toggle(text.downloadsTitle, isOn: $enabled)
                .toggleStyle(.switch)
                .onChange(of: enabled) { NotchService.shared.syncWithPreferences() }
        } else {
            chooseActions
        }
    }

    private var chooseActions: some View {
        Button(action: downloads.chooseFolder) {
            Text(text.addFolder)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(.white.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 14))
    }
}

struct NotchDownloadsView: View {
    let size: CGSize
    @ObservedObject private var downloads = NotchDownloadService.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.notchDownloadsEnabled) private var enabled = true
    @Environment(\.notchSettingsPreview) private var preview
    private var text: NotchFilesStrings { FeatureStrings.notchFiles(l10n.language) }

    /// Something has to be watched before the page can list anything.
    private var needsSetup: Bool { !enabled || !downloads.folders.contains { !$0.unavailable } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if needsSetup {
                NotchDownloadsSetupView()
            } else if downloads.items.isEmpty {
                NotchEmptyView(symbol: "arrow.down.circle", message: text.waiting)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(downloads.items) { item in
                            NotchDownloadCard(item: item)
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .notchScrollEdgeFade()
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The watched folder heads the island's top row, so the cards start at
        // the top of the page. The setup offers its own choice instead.
        .notchBand(leading: { if !needsSetup { folderMenu } })
        // Another section or a collapse takes the page away; its chooser
        // could no longer return the folder here. Settings keeps its own.
        .onDisappear { if !preview { downloads.cancelNotchFolderChoice() } }
    }

    /// The watched folder by name, or Downloads for several. Each opens in
    /// Finder; Settings removes them.
    private var folderMenu: some View {
        let watched = downloads.folders.filter { !$0.unavailable }
        let name = watched.count == 1 ? watched[0].url.lastPathComponent : text.downloadsTitle
        return NotchMenuButton(title: text.downloadsTitle, items: watched.map { folder in
            NotchMenuItem(title: folder.url.lastPathComponent, symbol: "folder") {
                NSWorkspace.shared.open(folder.url)
            }
        } + [.separator, NotchMenuItem(title: text.addFolder, action: downloads.chooseFolder)], cornerRadius: 9) {
            NotchBandMenuLabel(title: name, symbol: "folder", truncation: .middle)
        }
        .help(watched.map(\.url.path).joined(separator: "\n"))
        .accessibilityValue(name)
    }
}

/// One download as a tile (13-12, VanguardIA): a ring of how far it has come
/// around the file's icon, the name and what is known of it, and the
/// percentage large on the right. Once saved, the ring becomes a green check
/// and the right side holds Finder and the shelf.
struct NotchDownloadCard: View {
    let item: NotchDownloadItem
    @ObservedObject private var l10n = L10n.shared
    private var text: NotchFilesStrings { FeatureStrings.notchFiles(l10n.language) }

    static let markSize: CGFloat = 44

    var body: some View {
        HStack(spacing: 12) {
            if item.completed {
                Button {
                    if !NSWorkspace.shared.open(item.url) { NSSound.beep() }
                } label: {
                    label.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(NotchButtonStyle(cornerRadius: 10, lifts: false, highlights: false))
                .help(l10n.s.shelfActionOpen)
                .accessibilityHint(l10n.s.shelfActionOpen)
                NotchIconButton(symbol: "folder", title: l10n.s.mediaOpenInFinder) {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                }
                if AppFeature.shelf.isAvailable {
                    NotchIconButton(symbol: "tray.and.arrow.down", title: FeatureStrings.notch(l10n.language).files) {
                        _ = ShelfService.shared.addFiles([item.url])
                    }
                }
            } else {
                label
                if let fraction = item.fraction {
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .font(.system(size: 20, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1).fixedSize()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NotchCardFill(cornerRadius: 16))
        .accessibilityElement(children: .contain)
    }

    private var label: some View {
        HStack(spacing: 12) {
            mark
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(1).truncationMode(.middle)
                Text(detail)
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The ring with the file's own icon inside, or a check once it is saved.
    @ViewBuilder private var mark: some View {
        if item.completed {
            Image(systemName: "checkmark")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.green)
                .frame(width: Self.markSize, height: Self.markSize)
                .background(Color.green.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
        } else {
            ZStack {
                if let fraction = item.fraction {
                    NotchProgressRing(value: fraction, lineWidth: 3, tint: .white)
                } else {
                    Circle().stroke(.white.opacity(0.18), lineWidth: 3).padding(1.5)
                }
                Image(nsImage: icon).resizable().interpolation(.high)
                    .frame(width: 24, height: 24)
            }
            .frame(width: Self.markSize, height: Self.markSize)
            .accessibilityHidden(true)
        }
    }

    private var icon: NSImage {
        let ext = (item.name as NSString).pathExtension
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
    }

    /// Saved; or in progress with what has arrived; or, with no total, that it is unknown.
    private var detail: String {
        if item.completed { return text.saved }
        var parts: [String] = []
        if item.active { parts.append(text.inProgress) }
        if let bytes = item.receivedBytes, bytes > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
        } else if item.fraction == nil {
            parts.append(text.totalUnknown)
        }
        return parts.joined(separator: " · ")
    }
}

struct NotchDownloadStrip: View {
    @ObservedObject var service: NotchService
    /// Where the island draws it: its own strip as of the last update, or
    /// another display's when the island shows on every display.
    var displayGeometry: NotchGeometry? = nil
    @ObservedObject private var downloads = NotchDownloadService.shared
    @ObservedObject private var l10n = L10n.shared

    private var geometry: NotchGeometry { displayGeometry ?? service.compactActivityGeometry }
    /// The arrow keeps the shared gap from the top and bottom edges too.
    private var iconSize: CGFloat {
        min(17, geometry.compactActivityContentHeight - NotchLayout.compactEdgeGap * 2)
    }
    private var iconInset: CGFloat {
        geometry.compactActivityEdgeInset(boxHeight: iconSize, radius: iconSize / 2)
    }

    var body: some View {
        let item = downloads.items.first { $0.active && !$0.completed }
        Button { service.openActivity(.downloads) } label: {
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    if geometry.compactActivityWingWidth >= 40 {
                        Image(systemName: "arrow.down.circle.fill").font(.system(size: iconSize))
                        if NotchDownloadSupport.showsCompactName(in: geometry) {
                            Text(item?.name ?? FeatureStrings.notchFiles(l10n.language).downloadsTitle)
                                .font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
                .padding(.leading, geometry.compactActivityWingWidth >= 40 ? iconInset : 0)
                .padding(.trailing, 4)
                // Each wing anchors to its own edge, so the silhouette's curve
                // decides the margin instead of the content's own width.
                .frame(width: geometry.compactActivityWingWidth, alignment: .leading).clipped()
                Color.clear.frame(width: geometry.compactActivityCameraGap)
                HStack(spacing: 6) {
                    // The name widens both wings; the bar fills the side the
                    // percentage alone would leave as a band of black.
                    if NotchDownloadSupport.showsCompactName(in: geometry), let fraction = item?.fraction {
                        NotchMeter(value: fraction, height: 4).padding(.leading, 4)
                    } else {
                        Spacer(minLength: 0)
                    }
                    if geometry.compactActivityWingWidth >= 36 {
                        if let fraction = item?.fraction {
                            Text(fraction, format: NotchDownloadSupport.percentFormat(l10n.language))
                                .font(.system(size: NotchDownloadSupport.percentSize, weight: .medium))
                                .monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(NotchDownloadSupport.percentMinimumScale)
                                .layoutPriority(1)
                        } else {
                            ProgressView().controlSize(.mini)
                        }
                    }
                }
                .padding(.trailing, geometry.compactActivityWingWidth >= 36
                                    ? NotchDownloadSupport.percentInset(in: geometry) : 0)
                .frame(width: geometry.compactActivityWingWidth, alignment: .trailing).clipped()
            }
            .frame(height: geometry.compactActivityContentHeight)
            .padding(.horizontal, geometry.compactActivityHorizontalPadding)
            .padding(.top, geometry.compactActivityTopPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item?.name ?? FeatureStrings.notchFiles(l10n.language).downloadsTitle)
        .accessibilityHint(FeatureStrings.notch(l10n.language).open)
    }
}
