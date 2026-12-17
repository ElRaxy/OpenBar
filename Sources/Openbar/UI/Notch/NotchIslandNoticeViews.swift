// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import SwiftUI
#if canImport(IslandProtocol)
import IslandProtocol
#endif

/// The mark and color of a notice or question from outside the agents
/// (#410), the same on its row and in the island's notice.
enum IslandNoticeStyle {
    static func symbol(_ notice: IslandNotice) -> String {
        switch notice.kind {
        case .question: "questionmark"
        case .notice(.info): "bell.fill"
        case .notice(.success): "checkmark"
        case .notice(.error): "exclamationmark"
        }
    }

    /// A question waits in a session's amber; a notice wears its level's
    /// color: a blue no phase uses, a finished turn's green, a limit's coral.
    static func rgb(_ notice: IslandNotice) -> NotchArtworkTint {
        switch notice.kind {
        case .question: NotchArtworkTint(red: 1.0, green: 0.78, blue: 0.28)
        case .notice(.info): NotchArtworkTint(red: 0.42, green: 0.64, blue: 1.0)
        case .notice(.success): NotchArtworkTint(red: 0.36, green: 0.84, blue: 0.52)
        case .notice(.error): NotchArtworkTint(red: 1.0, green: 0.46, blue: 0.42)
        }
    }

    static func tint(_ notice: IslandNotice) -> Color { rgb(notice).color }
}

/// Notices and questions at the top of the list, or of their project's
/// group, each arriving from above.
struct NotchIslandNoticeStack: View {
    let notices: [IslandNotice]
    let now: Date
    let text: NotchClaudeSessionStrings
    var inProject = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 6) {
            ForEach(notices) { notice in
                NotchIslandNoticeRow(notice: notice, now: now, text: text, inProject: inProject)
                    .transition(reduceMotion ? .opacity
                                : .asymmetric(insertion: .move(edge: .top).combined(with: .opacity),
                                              removal: .opacity.combined(with: .scale(scale: 0.98))))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: notices.map(\.id))
    }
}

/// One notice or question: its mark, who sent it, the words, and for a
/// question its choices and how long it still waits.
struct NotchIslandNoticeRow: View {
    let notice: IslandNotice
    let now: Date
    let text: NotchClaudeSessionStrings
    /// In its project's group, whose header names the project.
    var inProject = false
    var answer: (String) -> Void = { _ in }
    var dismiss: () -> Void = {}
    @State private var hovered = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(notice: IslandNotice, now: Date, text: NotchClaudeSessionStrings, inProject: Bool = false,
         answer: ((String) -> Void)? = nil, dismiss: (() -> Void)? = nil) {
        self.notice = notice
        self.now = now
        self.text = text
        self.inProject = inProject
        let id = notice.id
        self.answer = answer ?? { IslandNoticeService.shared.answer(id, with: $0) }
        self.dismiss = dismiss ?? { IslandNoticeService.shared.dismiss(id) }
    }

    private var tint: Color { IslandNoticeStyle.tint(notice) }

    var body: some View {
        content
            .padding(.leading, 11)
            .padding(.trailing, 9)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .modifier(NotchControlSurface(cornerRadius: 14, interactive: !notice.isQuestion))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(tint.opacity(notice.isQuestion ? 0.55 : 0), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            // A notice goes when clicked; a question only through its buttons.
            .onTapGesture { if !notice.isQuestion { dismiss() } }
            .onHover { hovered = $0 }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(notice.isQuestion ? [] : .isButton)
            .accessibilityAction(named: text.noticeDismiss) { dismiss() }
    }

    /// Only the heading: previews off, and no project to name here.
    private var oneLine: Bool { !notice.isQuestion && notice.text == nil && (inProject || notice.projectName == nil) }

    private var content: some View {
        HStack(alignment: oneLine ? .center : .top, spacing: 10) {
            badge.padding(.top, oneLine ? 0 : 1)
            VStack(alignment: .leading, spacing: 3) {
                header
                if !oneLine, notice.text != nil || (!inProject && notice.projectName != nil) { words(of: notice) }
                if notice.isQuestion { choices.padding(.top, 3) }
            }
        }
    }

    private var badge: some View {
        ZStack {
            Circle().fill(tint.opacity(0.16))
            Image(systemName: IslandNoticeStyle.symbol(notice))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint)
        }
        .frame(width: 26, height: 26)
        .accessibilityHidden(true)
    }

    private var header: some View {
        HStack(spacing: 5) {
            Text(notice.heading(text))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(notice.muted ? 0.78 : 0.95))
                .lineLimit(1)
                .truncationMode(.tail)
            if let byline = notice.byline {
                Text("· " + byline)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)
            }
            if notice.muted { NotchSessionQuietMark(quiet: SessionQuiet.State(mode: .mute, byFolder: true), text: text) }
            Spacer(minLength: 4)
            clock
            closeButton
        }
    }

    @ViewBuilder private var clock: some View {
        if let deadline = notice.deadline {
            Text(IslandNoticeFormat.remaining(until: deadline, now: now))
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(tint)
                .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                .accessibilityLabel(text.noticeLeft(IslandNoticeFormat.remaining(until: deadline, now: now)))
        } else {
            Text(IslandNoticeFormat.age(since: notice.date, now: now, text: text))
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.45))
        }
    }

    /// Always there on a question, whose answer it gives up; on a notice
    /// under the pointer or the keyboard, as the click anywhere does the same.
    private var closeButton: some View {
        let shown = notice.isQuestion || hovered || focused
        return Button(action: dismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(.white.opacity(hovered ? 0.75 : 0.45))
                .frame(width: 18, height: 18)
                .contentShape(Circle())
                .notchHitMargin(NotchHitArea(width: 18, height: 18))
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 9, hitArea: NotchHitArea(width: 18, height: 18)))
        .notchHitMarginGivenBack(NotchHitArea(width: 18, height: 18))
        .focused($focused)
        .opacity(shown ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: shown)
        .help(text.noticeDismiss)
        .accessibilityLabel(text.noticeDismiss)
    }

    private func words(of notice: IslandNotice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if !inProject, let project = notice.projectName {
                NotchClaudeProjectTag(project: project).layoutPriority(2)
            }
            if let words = notice.text {
                Text(words)
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 10.5))
    }

    @ViewBuilder private var choices: some View {
        if notice.isYesNo {
            HStack(spacing: 6) {
                // Answered in the asker's own spelling ("No" for --options Yes,No).
                NotchClaudeDecisionButton(title: text.noticeNo, symbol: "xmark", role: .deny) { answer(notice.options[1]) }
                NotchClaudeDecisionButton(title: text.noticeYes, symbol: "checkmark", role: .allow) { answer(notice.options[0]) }
            }
        } else {
            FlowLayoutLite(spacing: 6) {
                ForEach(notice.options, id: \.self) { option in
                    NotchIslandOptionButton(title: option) { answer(option) }
                }
            }
        }
    }
}

/// One choice of a question with choices of its own.
struct NotchIslandOptionButton: View {
    let title: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(.white.opacity(hovered ? 0.18 : 0.11), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 14))
        .onHover { hovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}
