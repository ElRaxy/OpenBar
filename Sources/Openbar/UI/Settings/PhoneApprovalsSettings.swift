// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import CoreImage.CIFilterBuiltins
import SwiftUI

/// Settings › Sessions › Notifications away from the computer, #214: what
/// leaves the Mac and where to, when messages go out, Telegram (a bot's token
/// from BotFather and the one-time code that links the phone) and the other
/// channels.
struct PhoneApprovalsSettings: View {
    @ObservedObject private var bridge = TelegramBridge.shared
    @AppStorage(DefaultsKey.notchSessionsPhoneEnabled) private var enabled = false
    @AppStorage(DefaultsKey.notchSessionsPhoneAwayMinutes) private var awayMinutes = 5
    @AppStorage(DefaultsKey.notchSessionsPhoneSendAlways) private var sendAlways = false
    @AppStorage(DefaultsKey.notchSessionsPhoneHideCode) private var hideCode = false
    @AppStorage(DefaultsKey.notchSessionsPhoneEvents) private var events = AwayEvent.text(AwayEvent.all)
    @AppStorage(DefaultsKey.notchSessionsPhoneFeed) private var feed = true
    @AppStorage(DefaultsKey.notchSessionsPhoneScreenshots) private var screenshots = true
    @State private var draft = ""
    @State private var confirmingUnlink = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsRow(symbol: "iphone.gen3", title: PhoneApprovalStrings.title, caption: PhoneApprovalStrings.hint) {
                Link(PhoneApprovalStrings.howTo, destination: URL(string: PhoneApprovalStrings.guide)!).font(.callout)
                    .buttonStyle(.link)
            }
            Group {
                Label(PhoneApprovalStrings.privacy, systemImage: "paperplane")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                when
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(PhoneApprovalStrings.telegramTitle).font(.headline)
                        Text(PhoneApprovalStrings.telegramHint).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if bridge.link != nil {
                        Toggle(PhoneApprovalStrings.enable, isOn: $enabled).labelsHidden().toggleStyle(.switch)
                    }
                }
                if let link = bridge.link {
                    linked(link)
                } else if let linking = bridge.linking, let bot = bridge.bot {
                    code(linking, bot: bot)
                } else if let bot = bridge.bot {
                    ready(bot)
                } else {
                    setup
                }
                if let problem = bridge.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                AwayChannelsSettings()
            }
            .padding(.leading, settingsRowTextInset)
        }
        .alert(PhoneApprovalStrings.unlinkConfirmTitle, isPresented: $confirmingUnlink) {
            Button(PhoneApprovalStrings.cancel, role: .cancel) {}
            Button(PhoneApprovalStrings.unlink, role: .destructive) { bridge.unlink() }
        } message: {
            Text(PhoneApprovalStrings.unlinkConfirm)
        }
    }

    // MARK: States

    /// When anything goes out, on every channel.
    private var when: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(PhoneApprovalStrings.whenTitle).font(.headline)
            HStack(spacing: 6) {
                Text(PhoneApprovalStrings.awayAfter)
                Picker(PhoneApprovalStrings.awayAfter, selection: $awayMinutes) {
                    ForEach(PhoneSettings.awayChoices, id: \.self) { minutes in
                        Text(String(format: PhoneApprovalStrings.awayMinutes, minutes)).tag(minutes)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(sendAlways)
            }
            Text(PhoneApprovalStrings.awayHint).font(.caption).foregroundStyle(.secondary)
            Toggle(PhoneApprovalStrings.sendAlways, isOn: $sendAlways).toggleStyle(.checkbox)
            Text(PhoneApprovalStrings.quietHint).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 6) {
            step(1, PhoneApprovalStrings.step1)
            // The links get a line of their own, so the step keeps its width.
            HStack(spacing: 12) {
                Link(PhoneApprovalStrings.openBotFather, destination: URL(string: "https://t.me/BotFather")!)
                    .buttonStyle(.link)
                Link(PhoneApprovalStrings.howTo, destination: PhoneApprovalStrings.guide("telegram"))
                    .buttonStyle(.link)
            }
            .font(.callout)
            .padding(.leading, 18)
            step(2, PhoneApprovalStrings.step2)
            step(3, PhoneApprovalStrings.step3)
            HStack(spacing: 6) {
                SecureField(PhoneApprovalStrings.tokenPlaceholder, text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .onSubmit(useToken)
                if bridge.checking {
                    ProgressView().controlSize(.small)
                } else {
                    Button(PhoneApprovalStrings.useToken, action: useToken)
                        .controlSize(.small)
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func ready(_ bot: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(format: PhoneApprovalStrings.botReady, bot)).font(.callout)
            HStack(spacing: 8) {
                Button(PhoneApprovalStrings.linkPhone) { bridge.startLinking() }.controlSize(.small)
                Button(PhoneApprovalStrings.forgetBot) { bridge.unlink() }.controlSize(.small)
            }
        }
    }

    private func code(_ linking: TelegramBridge.Linking, bot: String) -> some View {
        // Side by side where the column is wide enough; the QR code above the
        // words where it isn't, so the code never breaks across lines.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 14) {
                qr
                // An ideal width, so the long line of text doesn't make the pair look too wide to fit.
                codeDetails(linking, bot: bot).frame(idealWidth: 300, maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 10) {
                qr
                codeDetails(linking, bot: bot)
            }
        }
    }

    @ViewBuilder private var qr: some View {
        if let url = bridge.linkURL, let image = Self.qrCode(url) {
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .frame(width: 132, height: 132)
                .padding(6)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityLabel(PhoneApprovalStrings.openInTelegram)
        }
    }

    private func codeDetails(_ linking: TelegramBridge.Linking, bot: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(format: PhoneApprovalStrings.codeIntro, bot))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Text(linking.code)
                .font(.system(size: 22, weight: .semibold, design: .monospaced))
                .tracking(3)
                .fixedSize()
                .textSelection(.enabled)
            Text(PhoneApprovalStrings.codeExpires).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                if let url = bridge.linkURL.flatMap(URL.init(string:)) {
                    Link(PhoneApprovalStrings.openInTelegram, destination: url).font(.callout).fixedSize()
                        .buttonStyle(.link)
                }
                Button(PhoneApprovalStrings.copyCode) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(linking.code, forType: .string)
                }
                .controlSize(.small)
                .fixedSize()
                Button(PhoneApprovalStrings.cancel) { bridge.cancelLinking() }.controlSize(.small).fixedSize()
            }
        }
        .frame(minWidth: 250, alignment: .leading)
    }

    private func linked(_ link: PhoneLink) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // The names keep their whole width; the actions sit below them.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(enabled ? Color.green : Color.secondary).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(String(format: PhoneApprovalStrings.linkedFormat, link.name, bridge.bot ?? "bot"))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            threadsNote
            HStack(spacing: 8) {
                Button(PhoneApprovalStrings.sendTest) { bridge.sendTest() }.controlSize(.small).disabled(!enabled)
                // Unlinking works with Telegram switched off too: it is how the token leaves the keychain.
                Button(PhoneApprovalStrings.unlink) { confirmingUnlink = true }.controlSize(.small)
            }
            Group {
                AwayEventToggles(events: eventSet)
                Toggle(PhoneApprovalStrings.feed, isOn: $feed)
                Toggle(PhoneApprovalStrings.screenshots, isOn: $screenshots)
                Text(PhoneApprovalStrings.screenshotsHint).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(PhoneApprovalStrings.hideCode, isOn: $hideCode)
                Text(PhoneApprovalStrings.hideCodeHint).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(!enabled)
        }
        .toggleStyle(.checkbox)
    }

    /// Whether each session gets its own thread, and how to turn that on.
    @ViewBuilder private var threadsNote: some View {
        if bridge.threads {
            Text(PhoneApprovalStrings.threadsOn).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(PhoneApprovalStrings.threadsOff).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link(PhoneApprovalStrings.openBotFather, destination: URL(string: "https://t.me/BotFather")!).font(.caption)
                    .buttonStyle(.link)
            }
        }
    }

    // MARK: Helpers

    private var eventSet: Binding<Set<AwayEvent>> {
        Binding(get: { AwayEvent.parse(events) ?? [] }, set: { events = AwayEvent.text($0) })
    }

    private func step(_ number: Int, _ text: String, @ViewBuilder trailing: () -> some View = { EmptyView() }) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(number).").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            trailing()
        }
    }

    private func useToken() {
        let token = draft
        Task {
            await bridge.useToken(token)
            if bridge.bot != nil { draft = "" }
        }
    }

    /// The link as a QR code a phone's camera opens in Telegram.
    static func qrCode(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }
}

/// Which events a channel is told of, one checkbox each (#214).
struct AwayEventToggles: View {
    @Binding var events: Set<AwayEvent>

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(PhoneApprovalStrings.eventsTitle).font(.callout)
            ForEach(AwayEvent.allCases, id: \.self) { event in
                Toggle(PhoneApprovalStrings.event(event), isOn: Binding(
                    get: { events.contains(event) },
                    set: { on in if on { events.insert(event) } else { events.remove(event) } }))
            }
        }
        .toggleStyle(.checkbox)
    }
}
