// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI
import ServiceManagement

/// App-wide startup and appearance settings.
struct GeneralSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var appearance = AppAppearanceController.shared
    @ObservedObject private var hotkeys = HotkeyManager.shared
    // Seeded from the stored choice so the switch does not flash off while
    // the status read is still on its way.
    @State private var loginRegistration: LaunchAtLoginSupport.Registration =
        UserDefaults.standard.bool(forKey: DefaultsKey.launchAtLoginWanted) ? .enabled : .off
    @State private var loginError: String?
    @State private var loginPending = false
    @State private var loginRefreshID = UUID()
    @AppStorage(DefaultsKey.hotkeyEnabled) private var hotkeyEnabled = true
    @AppStorage(DefaultsKey.feedbackAttachDiagnostics) private var attachDiagnostics = false
    @AppStorage(DefaultsKey.shareUsageStats) private var shareUsageStats = true

    private var text: GeneralSettingsStrings { FeatureStrings.generalSettings(l10n.language) }
    private var appearanceStrings: AppearanceStrings { FeatureStrings.appearance(l10n.language) }
    private var feedbackStrings: FeedbackStrings { FeatureStrings.feedback(l10n.language) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(l10n.s.tabGeneral).font(.title2.bold())
                basicsCard
                appearanceCard
                if AppFeature.keepAwake.isAvailable {
                    shortcutCard
                }
                feedbackCard
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .onAppear { refreshLaunchAtLogin() }
        .onReceive(NotificationCenter.default.publisher(
            for: LaunchAtLoginSupport.settingsRefreshRequested)) { _ in
            refreshLaunchAtLogin()
        }
    }

    private var basicsCard: some View {
        SettingsCard {
            SettingsRow(symbol: "laptopcomputer", title: l10n.s.launchAtLogin,
                        caption: text.launchAtLoginCaption) {
                HStack {
                    if loginPending { ProgressView().controlSize(.small) }
                    // Waiting on approval it is still registered, so it reads on and
                    // switching it off unregisters it, which also clears the note.
                    Toggle(l10n.s.launchAtLogin, isOn: Binding(
                        get: { loginRegistration != .off },
                        set: { setLaunchAtLogin($0) }
                    ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(loginPending)
                }
            }
            if loginRegistration == .needsApproval {
                Text(l10n.s.launchAtLoginNeedsApproval)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(l10n.s.permissionOpenSettings) {
                    SMAppService.openSystemSettingsLoginItems()
                }
            } else if let loginError {
                Text(loginError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            SettingsRow(symbol: "globe", title: l10n.s.languageLabel) {
                Picker(l10n.s.languageLabel, selection: $l10n.language) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
        }
    }

    private var appearanceCard: some View {
        SettingsCard(title: appearanceStrings.label) {
            HStack(spacing: 10) {
                ForEach(AppAppearance.allCases) { option in
                    AppearanceChoice(option: option,
                                     title: option.title(appearanceStrings),
                                     selected: appearance.appearance == option) {
                        appearance.appearance = option
                    }
                }
            }
            .disabled(appearance.designIsDark)
            Text(appearance.designIsDark ? appearanceStrings.designAlwaysDark : text.appearanceCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            SettingsRow(symbol: "sparkles", title: appearanceStrings.design,
                        caption: AppDesign.isSupported ? appearanceStrings.designCaption
                            : appearanceStrings.designNeedsMacOS26) { EmptyView() }
            HStack(spacing: 10) {
                ForEach(AppDesign.allCases) { option in
                    DesignChoice(design: option,
                                 title: option == .classic ? appearanceStrings.classic : appearanceStrings.liquidGlass,
                                 selected: appearance.design == option) {
                        appearance.design = option
                    }
                    .disabled(option == .liquidGlass && !AppDesign.isSupported)
                }
            }
            .padding(.leading, settingsRowTextInset)
        }
    }

    private var shortcutCard: some View {
        SettingsCard(title: l10n.s.globalHotkeySection) {
            SettingsRow(symbol: "keyboard", title: l10n.s.hotkeyToggle, caption: l10n.s.hotkeyCaption) {
                Toggle(l10n.s.hotkeyToggle, isOn: $hotkeyEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .onChange(of: hotkeyEnabled) { _, enabled in
                        HotkeyManager.shared.setEnabled(enabled)
                    }
            }
            ShortcutPreferenceRow(role: .keepAwake, isEnabled: hotkeyEnabled) {
                HotkeyManager.shared.syncWithPreferences()
            }
            .padding(.leading, settingsRowTextInset)
            if hotkeyEnabled, hotkeys.registrationFailed {
                Text(l10n.s.shortcutUnavailable)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.leading, settingsRowTextInset)
            }
        }
    }

    private var feedbackCard: some View {
        SettingsCard {
            SettingsRow(symbol: "bubble.left.and.text.bubble.right", title: feedbackStrings.sectionTitle,
                        caption: feedbackStrings.sectionCaption) {
                Button(feedbackStrings.openButton) {
                    appDelegate()?.openFeedbackWindow()
                }
            }
            let diagnostics = FeatureStrings.diagnostics(l10n.language)
            SettingsRow(symbol: "doc.zipper", title: diagnostics.attachTitle, caption: diagnostics.attachCaption) {
                Toggle(diagnostics.attachTitle, isOn: $attachDiagnostics)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            // The daily anonymous ping (#333); off deletes its id and counts.
            SettingsRow(symbol: "chart.bar.xaxis", title: diagnostics.statsTitle, caption: diagnostics.statsCaption) {
                HStack(spacing: 10) {
                    Link(diagnostics.statsDetails, destination: UsageStatsSupport.detailsURL)
                        .font(.caption)
                    Toggle(diagnostics.statsTitle, isOn: $shareUsageStats)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .onChange(of: shareUsageStats) { _, on in UsageStatsService.shared.settingChanged(on) }
                }
            }
        }
    }

    // Reads come with every visit and activation, so they update the switch
    // quietly; only a change makes it wait. A read that replaces a change's
    // answer runs after that change, so it frees the switch too.
    private func refreshLaunchAtLogin() {
        let requestID = UUID()
        loginRefreshID = requestID
        LaunchAtLogin.refresh { registration in
            guard loginRefreshID == requestID else { return }
            loginRegistration = registration
            loginError = nil
            loginPending = false
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let requestID = UUID()
        loginRefreshID = requestID
        // Hold the switch where the user put it while the system answers,
        // instead of letting it spring back until the change lands.
        loginRegistration = enabled ? .enabled : .off
        loginError = nil
        loginPending = true
        LaunchAtLogin.setEnabled(enabled) { registration, error in
            guard loginRefreshID == requestID else { return }
            loginRegistration = registration
            // Approval guidance follows current system status, including on a
            // fresh page, instead of retaining an error from a previous attempt.
            loginError = registration == .needsApproval ? nil : error?.localizedDescription
            loginPending = false
        }
    }

}

/// Three little desktops with a window on each: the same picture System
/// Settings uses, so the choice needs no reading.
private struct AppearanceChoice: View {
    let option: AppAppearance
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                thumbnail
                    .frame(height: 66)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(selected ? Color.brandAccent : Color.primary.opacity(0.12),
                                          lineWidth: selected ? 2 : 1)
                    }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(selected ? Color.brandAccent : .primary)
            }
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(selected ? Color.brandAccent.opacity(0.08) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var thumbnail: some View {
        switch option {
        case .light:
            DesktopThumbnail(dark: false)
        case .dark:
            DesktopThumbnail(dark: true)
        case .system:
            ZStack {
                DesktopThumbnail(dark: false)
                DesktopThumbnail(dark: true)
                    .mask(DiagonalHalf())
            }
        }
    }
}

/// Settings › General › Design: the island over a wallpaper and a window, in
/// the classic black or in Liquid Glass, so the choice is made by looking. The
/// same choice is on Windows and Linux (DesignPicker.tsx).
private struct DesignChoice: View {
    let design: AppDesign
    let title: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                DesignThumbnail(glass: design == .liquidGlass)
                    .frame(height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(selected ? Color.brandAccent : Color.primary.opacity(0.12),
                                          lineWidth: selected ? 2 : 1)
                    }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(selected ? Color.brandAccent : .primary)
            }
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(selected ? Color.brandAccent.opacity(0.08) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A wallpaper, a window with lines of text, and the island over them with
/// its tiles and floating buttons. In glass the window shows through blurred.
private struct DesignThumbnail: View {
    let glass: Bool

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let island = UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14, style: .continuous)
            ZStack(alignment: .topLeading) {
                wallpaper
                window
                    .frame(width: w * 0.5, height: h * 0.72)
                    .offset(x: w * 0.12, y: h * 0.16)
                tiles
                    .padding(EdgeInsets(top: 14, leading: 8, bottom: 8, trailing: 8))
                    .frame(width: w * 0.56, height: h * 0.68)
                    .background { surface(island) }
                    .offset(x: w * 0.22)
                ForEach([w * 0.22 - 22, w * 0.78 + 6], id: \.self) { x in
                    Color.clear
                        .frame(width: 16, height: 16)
                        .background { surface(Circle()) }
                        .offset(x: x, y: 10)
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var wallpaper: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.23, green: 0.11, blue: 0.38), Color(red: 0.07, green: 0.2, blue: 0.32)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(red: 1, green: 0.48, blue: 0.3), .clear],
                           center: UnitPoint(x: 0.18, y: 0.28), startRadius: 0, endRadius: 70)
            RadialGradient(colors: [Color(red: 0.44, green: 0.49, blue: 1), .clear],
                           center: UnitPoint(x: 0.82, y: 0.22), startRadius: 0, endRadius: 80)
            RadialGradient(colors: [Color(red: 0.18, green: 0.83, blue: 0.63), .clear],
                           center: UnitPoint(x: 0.52, y: 0.92), startRadius: 0, endRadius: 80)
        }
    }

    private var window: some View {
        VStack(alignment: .leading, spacing: 5) {
            Capsule().fill(Color(red: 0.16, green: 0.38, blue: 1)).frame(height: 3)
            Capsule().fill(Color(white: 0.11)).frame(width: 40, height: 3)
            Capsule().fill(Color(red: 1, green: 0.35, blue: 0.21)).frame(width: 52, height: 3)
            Capsule().fill(Color(white: 0.11)).frame(width: 32, height: 3)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color(white: 0.96), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
    }

    private var tiles: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            ForEach(0..<2, id: \.self) { _ in
                GridRow {
                    ForEach(0..<3, id: \.self) { _ in
                        shape.fill(.white.opacity(glass ? 0.08 : 0.06))
                            .overlay { shape.strokeBorder(.white.opacity(glass ? 0.12 : 0), lineWidth: 0.5) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func surface<S: Shape>(_ shape: S) -> some View {
        if glass {
#if compiler(>=6.2)
            if #available(macOS 26, *) {
                Color.clear.glassEffect(.regular.tint(.black.opacity(0.55)), in: shape)
            } else {
                shape.fill(Color.black.opacity(0.72))
            }
#else
            shape.fill(Color.black.opacity(0.72))
#endif
        } else {
            shape.fill(Color.black)
        }
    }
}

/// A desktop gradient with a sidebar window on it, painted in the
/// appearance it stands for; the colors are the subject, so they stay fixed.
private struct DesktopThumbnail: View {
    let dark: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: dark
                               ? [Color(red: 0.20, green: 0.22, blue: 0.34), Color(red: 0.07, green: 0.07, blue: 0.13)]
                               : [Color(red: 0.80, green: 0.88, blue: 1.00), Color(red: 0.58, green: 0.72, blue: 0.95)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 0) {
                HStack(spacing: 3) {
                    Circle().fill(Color(red: 1.00, green: 0.37, blue: 0.34))
                    Circle().fill(Color(red: 1.00, green: 0.74, blue: 0.18))
                    Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25))
                    Spacer(minLength: 0)
                }
                .frame(height: 5)
                .padding(.horizontal, 6)
                .frame(height: 12)
                .background(Color(white: dark ? 0.22 : 0.93))
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        bar(width: 18)
                        bar(width: 22)
                        bar(width: 14)
                    }
                    .padding(6)
                    .frame(width: 34, alignment: .topLeading)
                    .background(Color(white: dark ? 0.16 : 0.90))
                    VStack(alignment: .leading, spacing: 5) {
                        bar(width: 46)
                        bar(width: 34)
                        bar(width: 40)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .background(Color(white: dark ? 0.19 : 0.99))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .padding(.top, 12)
            .padding(.leading, 14)
        }
    }

    private func bar(width: CGFloat) -> some View {
        Capsule()
            .fill(Color(white: dark ? 0.40 : 0.76))
            .frame(width: width, height: 3)
    }
}

/// The lower-right half of a rectangle, cut corner to corner.
private struct DiagonalHalf: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The idle menu bar glyph, tinted white for dark surfaces.
struct MenuBarGlyph: View {
    /// Observed so the previews follow a newly chosen symbol right away.
    @AppStorage(DefaultsKey.menuBarIconSymbol) private var symbolName = ""

    var body: some View {
        Group {
            if let image = BlackHoleGlyph.mark(symbolName: Defaults.sanitizedMenuBarIconSymbol(symbolName)) {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "circle.fill")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }
        }
        .foregroundStyle(.white)
    }
}
