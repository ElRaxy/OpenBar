// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import AppKit
import SwiftUI

/// What a session left running (#440): its dev servers and other commands,
/// with the ports they listen on, how long they have run, and Stop, held
/// like stopping a turn so a stray click ends nothing.
struct NotchSessionRunningSection: View {
    let session: ClaudeSession
    let now: Date
    var text: NotchClaudeSessionStrings = .enUS
    var large = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !session.running.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(text.running.uppercased())
                    .font(.system(size: large ? 10 : 9, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.white.opacity(0.45))
                ForEach(session.running) { task in
                    NotchSessionRunningRow(session: session, task: task, now: now, text: text, large: large)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.9), value: session.running.map(\.id))
        }
    }

    /// A port's color, the same in the list and on the row.
    static let portTint = Color(red: 0.39, green: 0.82, blue: 1)

    static func open(_ port: Int) {
        guard let url = URL(string: "http://localhost:\(port)") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// On a session's row, a small mark while it has something running (#440):
/// a lone server's port, which opens in the browser from there, else how
/// many run. The commands are in its tooltip.
struct NotchSessionRunningMark: View {
    let session: ClaudeSession
    let text: NotchClaudeSessionStrings
    @State private var hovered = false

    var body: some View {
        if let mark = SessionRunning.mark(session.running) {
            switch mark {
            case let .port(port):
                Button { NotchSessionRunningSection.open(port) } label: { label(":\(port)", port: true) }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hovered = hovering
                        (hovering ? NSCursor.pointingHand : NSCursor.arrow).set()
                    }
                    .animation(.easeOut(duration: 0.12), value: hovered)
                    .help(SessionRunning.markHelp(session.running))
                    .accessibilityLabel(text.runningOpenPort("localhost:\(port)"))
            case let .count(count):
                label(text.runningCount(count), port: false)
                    .help(SessionRunning.markHelp(session.running))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(text.runningCount(count))
            }
        }
    }

    /// What the row's mark says to VoiceOver, read with the row.
    static func spoken(_ session: ClaudeSession, text: NotchClaudeSessionStrings) -> String? {
        guard !session.running.isEmpty else { return nil }
        let ports = session.running.flatMap(\.ports).map { ":\($0)" }
        return ([text.runningCount(session.running.count)] + ports).joined(separator: " ")
    }

    private func label(_ title: String, port: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(NotchSessionProgress.finishedTint)
                .frame(width: 5, height: 5)
                .accessibilityHidden(true)
            Text(verbatim: title)
        }
        // 11 pt, as every mark in the row (VanguardIA fork, 15-12; it was 9.5).
        .font(.system(size: FilaSesion.marca, weight: .semibold, design: port ? .monospaced : .default))
        .monospacedDigit()
        .foregroundStyle(port ? NotchSessionRunningSection.portTint : .white.opacity(0.72))
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        // No capsule at rest: it says what the session left running, not what needs you (VanguardIA fork, 15-12).
        .background(Capsule().fill(port && hovered ? NotchSessionRunningSection.portTint.opacity(0.18) : .clear))
        .contentShape(Capsule())
        .fixedSize()
    }
}

private struct NotchSessionRunningRow: View {
    let session: ClaudeSession
    let task: ClaudeRunningTask
    let now: Date
    let text: NotchClaudeSessionStrings
    let large: Bool
    @StateObject private var hold = NotchHoldTimer()
    @State private var hovered = false
    @State private var stopping = false
    @State private var failed = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var size: CGFloat { large ? 11.5 : 11 }
    private var side: CGFloat { large ? 22 : 20 }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "terminal")
                .font(.system(size: size - 2, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 12)
            Text(task.command)
                .font(.system(size: size, design: .monospaced))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(task.command)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(task.ports, id: \.self) { port in
                NotchSessionPortChip(port: port, text: text, size: size - 0.5)
            }
            Text(AgentFormat.clock(max(0, now.timeIntervalSince(task.started))))
                .font(.system(size: size - 1))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.45))
            if task.guess { guessMark } else { stopButton }
        }
        .frame(minHeight: side + 2)
        .opacity(stopping ? 0.5 : 1)
        .animation(.easeOut(duration: 0.15), value: stopping)
    }

    /// A server matched by the session's folder, not its agent: no Stop,
    /// as it may be the person's own.
    private var guessMark: some View {
        Text(verbatim: "?")
            .font(.system(size: side * 0.45, weight: .semibold))
            .foregroundStyle(.white.opacity(0.55))
            .frame(width: side, height: side)
            .overlay(Circle().strokeBorder(.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
            .help(text.runningGuess)
            .accessibilityElement()
            .accessibilityLabel(text.runningGuess)
    }

    private var stopButton: some View {
        Image(systemName: "stop.fill")
            .font(.system(size: side * 0.36, weight: .bold))
            .foregroundStyle(failed ? NotchSessionStopCompact.failed : .white.opacity(hovered || hold.holding ? 1 : 0.8))
            .frame(width: side, height: side)
            .background(.white.opacity(hovered || focused ? 0.16 : 0.1), in: Circle())
            .background(alignment: .bottom) {
                // The fill rises for as long as Stop is held.
                NotchSessionStopCompact.fill.opacity(0.9)
                    .frame(height: hold.holding ? side : 0)
                    .animation(reduceMotion ? nil : .linear(duration: hold.holding ? NotchSessionStopCompact.hold : 0.12),
                               value: hold.holding)
            }
            .clipShape(Circle())
            .overlay {
                if reduceMotion, hold.holding { Circle().strokeBorder(NotchSessionStopCompact.fill, lineWidth: 1.5) }
            }
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if abs(drag.translation.width) > side || abs(drag.translation.height) > side {
                            hold.cancel()
                        } else if !stopping {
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
                if press.phase == .down, !stopping { hold.start(stop) } else { hold.cancel() }
                return .handled
            }
            .help(failed ? text.runningStopFailed : text.runningStopHold)
            .accessibilityElement()
            .accessibilityLabel("\(text.runningStop): \(task.command)")
            .accessibilityHint(text.runningStopHold)
            .accessibilityAddTraits(.isButton)
            // VoiceOver's press is deliberate, so it stops at once.
            .accessibilityAction { stop() }
            .onDisappear { hold.cancel() }
    }

    private func stop() {
        guard !stopping else { return }
        failed = false
        stopping = true
        ClaudeSessionService.shared.stopRunning(session.id, task: task.id) { refusal in
            stopping = false
            // One that ended by itself meanwhile needed no stop.
            failed = refusal != nil && refusal != .missing
        }
    }
}

/// A port a command listens on, as a link that opens it in the browser.
private struct NotchSessionPortChip: View {
    let port: Int
    let text: NotchClaudeSessionStrings
    let size: CGFloat
    @State private var hovered = false

    var body: some View {
        Button { NotchSessionRunningSection.open(port) } label: {
            Text(verbatim: ":\(port)")
                .font(.system(size: size, design: .monospaced))
                .foregroundStyle(NotchSessionRunningSection.portTint)
                .padding(.horizontal, 7)
                .frame(height: size + 7.5)
                .background(hovered ? NotchSessionRunningSection.portTint.opacity(0.18) : .white.opacity(0.08),
                            in: Capsule(style: .continuous))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hovered = hovering
            (hovering ? NSCursor.pointingHand : NSCursor.arrow).set()
        }
        .animation(.easeOut(duration: 0.12), value: hovered)
        .help(text.runningOpenPort("localhost:\(port)"))
        .accessibilityLabel(text.runningOpenPort("localhost:\(port)"))
    }
}
