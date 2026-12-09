// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import SwiftUI

/// The channels besides Telegram (#214): ntfy, Bark, Slack, Discord and a
/// webhook. Each one added shows its switch, the events it hears of, Don't
/// send code, Send test and Remove; adding one asks for what reaches it.
struct AwayChannelsSettings: View {
    @ObservedObject private var notifier = AwayNotifier.shared
    @AppStorage(DefaultsKey.notchSessionsAwayChannels) private var stored = "[]"
    @State private var adding: AwayChannelKind?
    @State private var draft = AwayChannelSecret()
    @State private var removing: AwayChannelKind?
    @State private var showingCode: Set<AwayChannelKind> = []

    private var channels: [AwayChannelSettings] {
        _ = stored
        return AwayChannelSettings.load()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(PhoneApprovalStrings.channelsTitle).font(.headline)
            ForEach(channels) { channel in
                row(channel)
                Divider().opacity(0.5)
            }
            if let adding {
                editor(adding)
            } else {
                let left = AwayChannelKind.allCases.filter { kind in !channels.contains { $0.kind == kind } }
                if !left.isEmpty {
                    Menu(PhoneApprovalStrings.addChannel) {
                        ForEach(left, id: \.self) { kind in
                            Button(kind.title) { startAdding(kind) }
                        }
                    }
                    .fixedSize()
                }
            }
        }
        .alert(String(format: PhoneApprovalStrings.removeConfirmTitle, removing?.title ?? ""),
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button(PhoneApprovalStrings.cancel, role: .cancel) { removing = nil }
            Button(PhoneApprovalStrings.remove, role: .destructive) {
                if let kind = removing { notifier.remove(kind) }
                removing = nil
            }
        } message: {
            Text(PhoneApprovalStrings.removeConfirm)
        }
    }

    // MARK: A channel

    private func row(_ channel: AwayChannelSettings) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.kind.title).font(.callout.weight(.semibold))
                    Text(PhoneApprovalStrings.channelHint(channel.kind)).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle(PhoneApprovalStrings.on, isOn: binding(channel, \.enabled)).labelsHidden().toggleStyle(.switch)
            }
            if notifier.secrets[channel.kind] == nil {
                // Settings brought over from another Mac, without the keychain item.
                Label(PhoneApprovalStrings.channelIncomplete(channel.kind), systemImage: "key")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let problem = notifier.problems[channel.kind] {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if channel.kind == .ntfy, showingCode.contains(.ntfy), let secret = notifier.secrets[.ntfy] {
                ntfyCode(secret)
            }
            Group {
                AwayEventToggles(events: Binding(get: { channel.eventSet }, set: { events in
                    var next = channel
                    next.events = AwayEvent.allCases.filter(events.contains).map(\.rawValue)
                    notifier.update(next)
                }))
                Toggle(PhoneApprovalStrings.hideCode, isOn: binding(channel, \.hideCode)).toggleStyle(.checkbox)
            }
            .disabled(!channel.enabled)
            HStack(spacing: 8) {
                if channel.kind == .ntfy {
                    Button(showingCode.contains(.ntfy) ? PhoneApprovalStrings.hidePhone : PhoneApprovalStrings.connectPhone) {
                        if showingCode.contains(.ntfy) { showingCode.remove(.ntfy) } else { showingCode.insert(.ntfy) }
                    }
                }
                if notifier.busy.contains(channel.kind) {
                    ProgressView().controlSize(.small)
                } else {
                    Button(PhoneApprovalStrings.sendTest) { notifier.sendTest(channel.kind) }
                        .disabled(!channel.enabled || notifier.secrets[channel.kind] == nil)
                }
                Button(PhoneApprovalStrings.remove) { removing = channel.kind }
                Link(PhoneApprovalStrings.howTo, destination: PhoneApprovalStrings.guide(channel.kind.rawValue)).font(.caption)
            }
            .controlSize(.small)
        }
    }

    private func binding(_ channel: AwayChannelSettings, _ path: WritableKeyPath<AwayChannelSettings, Bool>) -> Binding<Bool> {
        Binding(get: { channel[keyPath: path] }, set: { value in
            var next = channel
            next[keyPath: path] = value
            notifier.update(next)
        })
    }

    /// The QR code the ntfy app scans to subscribe, and the topic to type by hand.
    private func ntfyCode(_ secret: AwayChannelSecret) -> some View {
        let address = AwayNtfy.subscribeLink(secret)
        return HStack(alignment: .top, spacing: 14) {
            if let address, let image = PhoneApprovalsSettings.qrCode(address) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 120, height: 120)
                    .padding(6)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityLabel(PhoneApprovalStrings.connectPhone)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(PhoneApprovalStrings.ntfyScan).font(.callout).fixedSize(horizontal: false, vertical: true)
                Text(secret.topic ?? "").font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                if let server = secret.base(.ntfy)?.absoluteString, server != AwayChannelKind.ntfy.defaultServer {
                    Text(server).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Button(PhoneApprovalStrings.copyTopic) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(secret.topic ?? "", forType: .string)
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: Adding

    private func startAdding(_ kind: AwayChannelKind) {
        draft = AwayChannelSecret()
        if kind == .ntfy { draft.topic = AwayNtfy.makeTopic() }
        adding = kind
    }

    private func editor(_ kind: AwayChannelKind) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(kind.title).font(.callout.weight(.semibold))
            Text(PhoneApprovalStrings.channelHint(kind)).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            switch kind {
            case .ntfy:
                field(PhoneApprovalStrings.topic, text: $draft.topic)
                field(PhoneApprovalStrings.server, text: $draft.server, placeholder: kind.defaultServer)
                field(PhoneApprovalStrings.accessToken, text: $draft.token, secure: true)
            case .bark:
                field(PhoneApprovalStrings.deviceKey, text: $draft.key, secure: true)
                field(PhoneApprovalStrings.server, text: $draft.server, placeholder: kind.defaultServer)
            case .slack, .discord:
                field(PhoneApprovalStrings.webhookAddress, text: $draft.url, secure: true)
            case .webhook:
                field(PhoneApprovalStrings.address, text: $draft.url, secure: true)
            }
            if let problem = notifier.problems[kind] {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if notifier.busy.contains(kind) {
                    ProgressView().controlSize(.small)
                } else {
                    Button(PhoneApprovalStrings.save) { save(kind) }.keyboardShortcut(.defaultAction)
                }
                Button(PhoneApprovalStrings.cancel) { adding = nil }
                Link(PhoneApprovalStrings.howTo, destination: PhoneApprovalStrings.guide(kind.rawValue)).font(.caption)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func field(_ title: String, text: Binding<String?>, placeholder: String? = nil, secure: Bool = false) -> some View {
        let value = Binding(get: { text.wrappedValue ?? "" },
                            set: { text.wrappedValue = $0.isEmpty ? nil : $0 })
        return VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Group {
                if secure {
                    SecureField(placeholder ?? title, text: value)
                } else {
                    TextField(placeholder ?? title, text: value)
                }
            }
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .accessibilityLabel(title)
        }
    }

    private func save(_ kind: AwayChannelKind) {
        let secret = draft
        Task {
            if await notifier.save(kind, secret: secret) {
                adding = nil
                if kind == .ntfy { showingCode.insert(.ntfy) }
            }
        }
    }
}
