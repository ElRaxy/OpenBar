// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The mark of a session that runs in its agent's no-ask mode (#234), beside
/// its name, so it is seen at a glance that the island does not hold it.
struct NotchSessionAutoBadge: View {
    let provider: ClaudeSessionProvider
    let text: NotchClaudeSessionStrings
    var size: CGFloat = 9.5
    /// The capsule behind it; the list's rows go without (VanguardIA fork, 15-12).
    var filled = true

    var body: some View {
        Label(text.autoMark, systemImage: "forward.fill")
            .labelStyle(NotchClaudeSessionInlineLabel())
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(provider.tint)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(provider.tint.opacity(filled ? 0.16 : 0), in: Capsule())
            .padding(.horizontal, filled ? 0 : -5)
            .help(text.autoMarkHelp(provider))
            .accessibilityLabel(text.autoMarkHelp(provider))
    }
}

/// What the island allowed for a session without asking (#234), newest
/// first, so the person can see afterwards what ran; what approval rules
/// allowed or denied (#513) is listed apart, under its own title.
struct NotchSessionLetThroughList: View {
    let session: ClaudeSession
    let text: NotchClaudeSessionStrings
    static let shown = 5

    var body: some View {
        let all = Array(session.letThrough.reversed())
        let plain = all.filter { $0.reason != .rule }
        let ruled = all.filter { $0.reason == .rule }
        VStack(alignment: .leading, spacing: 8) {
            if !plain.isEmpty { list(text.letThroughTitle, plain) }
            if !ruled.isEmpty { list(text.byRuleTitle, ruled) }
        }
    }

    private func list(_ title: String, _ entries: [ClaudeLetThrough]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.white.opacity(0.45))
            ForEach(entries.prefix(Self.shown)) { entry in
                HStack(spacing: 6) {
                    Image(systemName: NotchSessionRuleMark.symbol(entry))
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(NotchSessionRuleMark.tint(entry, session: session))
                        .frame(width: 12)
                    Text(entry.tool)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                    if let summary = entry.summary {
                        Text(summary)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    if let note = NotchSessionRuleMark.note(entry, text: text) {
                        Text(note)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Text(entry.at, style: .time)
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if entries.count > Self.shown {
                Text(text.moreLetThrough(entries.count - Self.shown))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// How a let-through row marks what answered it: a rule's allow or deny
/// (#513), Always proceed, or the session's no-ask mode.
enum NotchSessionRuleMark {
    static func symbol(_ entry: ClaudeLetThrough) -> String {
        guard entry.reason == .rule else { return "forward.fill" }
        return entry.denied ? "xmark" : "checkmark"
    }

    static func tint(_ entry: ClaudeLetThrough, session: ClaudeSession) -> Color {
        entry.reason == .rule && entry.denied ? Color(red: 1, green: 0.27, blue: 0.23) : session.provider.tint.opacity(0.8)
    }

    static func note(_ entry: ClaudeLetThrough, text: NotchClaudeSessionStrings) -> String? {
        switch entry.reason {
        case .rule:
            let rule = entry.rule ?? entry.tool
            return entry.denied ? text.deniedByRule(rule) : text.allowedByRule(rule)
        case .alwaysProceed: return text.letThroughAlways
        case .autoMode: return nil
        }
    }
}
