// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Stop a session's turn, and compact its conversation, from the island
/// (#309). Stop is held for half a second, so a stray click never stops anything.
enum NotchSessionStopCompact {
    static let hold: TimeInterval = 0.5
    /// The fill that runs while Stop is held.
    static let fill = Color(red: 1, green: 0.42, blue: 0.37)
    static let failed = Color(red: 1, green: 0.54, blue: 0.5)
}

/// A hold that fires once, after `NotchSessionStopCompact.hold`; a release,
/// the pointer straying off or a second press before then ends it with
/// nothing done.
@MainActor
final class NotchHoldTimer: ObservableObject {
    @Published private(set) var holding = false
    private var work: DispatchWorkItem?

    func start(_ done: @escaping () -> Void) {
        guard work == nil else { return }
        holding = true
        let item = DispatchWorkItem { [weak self] in
            self?.work = nil
            self?.holding = false
            done()
        }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + NotchSessionStopCompact.hold, execute: item)
    }

    func cancel() {
        work?.cancel()
        work = nil
        holding = false
    }
}

/// Hold to stop the session's turn. Nothing is drawn where the island can't.
struct NotchSessionStopButton: View {
    enum Variant { case row, page, large }

    let session: ClaudeSession
    let variant: Variant
    var text: NotchClaudeSessionStrings = .enUS
    @StateObject private var hold = NotchHoldTimer()
    @State private var hovered = false
    @State private var failed = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if session.canStop, session.phase.isWorking {
            HStack(spacing: 6) {
                button
                if failed, variant != .row {
                    Text(text.stopFailed)
                        .font(.system(size: variant == .large ? 12 : 10.5))
                        .foregroundStyle(NotchSessionStopCompact.failed)
                        .lineLimit(1)
                        .transition(.opacity)
                }
            }
            .onChange(of: session.phase) { _, _ in hold.cancel() }
            .onDisappear { hold.cancel() }
        }
    }

    private var button: some View {
        let shape = Capsule(style: .continuous)
        return label
            .frame(width: variant == .row ? 22 : nil, height: variant == .row ? 22 : variant == .large ? 26 : 22)
            .padding(.horizontal, variant == .row ? 0 : variant == .large ? 11 : 9)
            .background(.white.opacity(hovered || focused ? 0.15 : 0.09), in: shape)
            .background(alignment: .leading) {
                // The fill runs from the left for as long as Stop is held.
                GeometryReader { box in
                    NotchSessionStopCompact.fill.opacity(0.85)
                        .frame(width: hold.holding ? box.size.width : 0)
                        .animation(reduceMotion ? nil : .linear(duration: hold.holding ? NotchSessionStopCompact.hold : 0.12),
                                   value: hold.holding)
                }
            }
            .clipShape(shape)
            .overlay {
                // With reduced motion the held state shows at once, without the run.
                if reduceMotion, hold.holding { shape.strokeBorder(NotchSessionStopCompact.fill, lineWidth: 1.5) }
            }
            .contentShape(shape)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        // Dragged well off the button, the hold ends as a release would.
                        if abs(drag.translation.width) > 24 || abs(drag.translation.height) > 16 {
                            hold.cancel()
                        } else {
                            hold.start(stop)
                        }
                    }
                    .onEnded { _ in hold.cancel() }
            )
            .onHover { hovering in
                hovered = hovering
                (hovering ? NSCursor.pointingHand : NSCursor.arrow).set()
                if !hovering { hold.cancel() }
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.return, .space], phases: [.down, .up]) { press in
                if press.phase == .down { hold.start(stop) } else { hold.cancel() }
                return .handled
            }
            .help(text.stopHold)
            .accessibilityElement()
            .accessibilityLabel(text.stop)
            .accessibilityHint(text.stopHold)
            .accessibilityAddTraits(.isButton)
            // VoiceOver's press is deliberate, so it stops at once.
            .accessibilityAction { stop() }
    }

    private var label: some View {
        HStack(spacing: 5) {
            Image(systemName: "stop.fill")
                .font(.system(size: variant == .row ? 8 : variant == .large ? 10 : 8.5, weight: .bold))
            if variant != .row {
                Text(text.stop)
                    .font(.system(size: variant == .large ? 12.5 : 10.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .foregroundStyle(.white.opacity(hovered || hold.holding ? 1 : 0.8))
    }

    private func stop() {
        withAnimation(.easeOut(duration: 0.15)) { failed = false }
        ClaudeSessionService.shared.stop(session.id) { refusal in
            // A turn that ended by itself meanwhile needed no stop.
            let didFail = refusal != nil && refusal != .idle
            withAnimation(.easeOut(duration: 0.15)) { failed = didFail }
            if didFail {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { withAnimation(.easeOut(duration: 0.2)) { failed = false } }
            }
        }
    }
}

/// What the page says about stopping: "Stopped by you" after the person
/// stopped a turn, "Stop it in its terminal" where the island can't.
struct NotchSessionStopNote: View {
    let session: ClaudeSession
    var text: NotchClaudeSessionStrings = .enUS
    var size: CGFloat = 10.5

    var body: some View {
        if let note {
            Text(note)
                .font(.system(size: size))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
        }
    }

    private var note: String? {
        if session.phase.isWorking {
            let reachable = session.host.remoteAlias == nil && session.background == nil && session.origin == nil
            return session.provider == .claude && !session.canStop && reachable && !session.phase.isWaiting
                && session.permission == nil ? text.stopInTerminal : nil
        }
        return session.stoppedAt != nil && !session.phase.isWaiting ? text.stoppedByYou : nil
    }
}

/// Compact, with an optional note on what the summary should keep, while
/// the session isn't working. It sits under how full the context is.
struct NotchSessionCompactControl: View {
    let session: ClaudeSession
    var text: NotchClaudeSessionStrings = .enUS
    var large = false
    @State private var open = false
    @State private var note = ""
    @State private var sending = false
    @State private var failed = false
    @FocusState private var fieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fontSize: CGFloat { large ? 12.5 : 10.5 }

    var body: some View {
        if session.canCompact {
            HStack(spacing: 8) {
                if open { form } else { pill(text.compact, symbol: "rectangle.compress.vertical", action: begin) }
                if failed {
                    Text(text.stopFailed)
                        .font(.system(size: fontSize))
                        .foregroundStyle(NotchSessionStopCompact.failed)
                        .lineLimit(1)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: open)
            .onChange(of: session.id) { _, _ in close() }
        }
    }

    private var form: some View {
        HStack(spacing: 6) {
            TextField(text.compactInstructions, text: $note)
                .textFieldStyle(.plain)
                .font(.system(size: large ? 13 : 11))
                .focused($fieldFocused)
                .onSubmit(send)
                .onExitCommand(perform: close)
                .padding(.horizontal, 9)
                .frame(height: large ? 28 : 24)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.white.opacity(fieldFocused ? 0.28 : 0.12), lineWidth: 1)
                }
                .accessibilityLabel(text.compactInstructions)
                .onAppear { fieldFocused = true }
            pill(text.compact, symbol: nil, action: send)
                .disabled(sending)
        }
        .frame(maxWidth: large ? 520 : .infinity)
        .transition(.opacity.combined(with: .move(edge: .leading)))
    }

    private func pill(_ title: String, symbol: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: fontSize - 1, weight: .semibold)) }
                Text(title).font(.system(size: fontSize, weight: .semibold)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, large ? 11 : 9)
            .frame(height: large ? 26 : 22)
            .background(.white.opacity(0.09), in: Capsule(style: .continuous))
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 11))
    }

    private func begin() {
        failed = false
        open = true
    }

    private func close() {
        open = false
        note = ""
        sending = false
    }

    private func send() {
        guard !sending else { return }
        sending = true
        ClaudeSessionService.shared.compact(session.id, note: note) { refusal in
            sending = false
            if refusal == nil { close() } else { failed = true }
        }
    }
}
