// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The folded groups, as stored: keys joined by new lines (#233).
enum NotchSessionGroupStore {
    static func keys(_ raw: String) -> [String] {
        raw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    static func raw(_ keys: [String]) -> String { keys.joined(separator: "\n") }
}

/// One list, by project, by agent: three marks in the band, one press each
/// (windows/src/sessions/SessionGroups.tsx).
struct NotchSessionGroupingSwitch: View {
    let text: NotchClaudeSessionStrings
    @AppStorage(DefaultsKey.notchSessionsGrouping) private var groupingRaw = NotchSessionGrouping.none.rawValue

    /// 28 × 26 pt, the island's own button size (VanguardIA fork, 15-12; it was 24 × 22).
    static let cell = CGSize(width: 28, height: 26)
    private var grouping: NotchSessionGrouping { NotchSessionGrouping(rawValue: groupingRaw) ?? .none }
    private var index: Int { NotchSessionGrouping.allCases.firstIndex(of: grouping) ?? 0 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(NotchSessionGrouping.allCases, id: \.self) { choice in
                let on = choice == grouping
                Button {
                    groupingRaw = choice.rawValue
                } label: {
                    symbol(choice)
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 15, height: 15)
                        .foregroundStyle(.white.opacity(on ? 1 : 0.5))
                        .animation(PanelMotion.selection, value: on)
                        .frame(width: Self.cell.width, height: Self.cell.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(NotchGroupingButtonStyle())
                .help(label(choice))
                .accessibilityLabel(label(choice))
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        // One pill that slides to the choice on the panels' tab spring, as
        // the Windows island's SlidingHighlight does. It moves by its index,
        // so it slides even when the band around it is rebuilt.
        .background(alignment: .leading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(.white.opacity(0.18))
                .frame(width: Self.cell.width, height: Self.cell.height)
                .offset(x: CGFloat(index) * Self.cell.width)
                .animation(PanelMotion.tab, value: index)
        }
        .padding(2)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text.groupSessions)
    }

    @ViewBuilder private func symbol(_ choice: NotchSessionGrouping) -> some View {
        switch choice {
        case .none: Image(systemName: "list.bullet")
        case .project: Image(systemName: "folder")
        case .agent: SymbolImage(OpenbarSymbol.agentFace)
        }
    }

    private func label(_ choice: NotchSessionGrouping) -> String {
        switch choice {
        case .none: return text.groupNone
        case .project: return text.groupByProject
        case .agent: return text.groupByAgent
        }
    }
}

/// A press that gives a little, without the band buttons' wash.
private struct NotchGroupingButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.92 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// A group's header: what it is, how many, whether someone waits, and the fold.
/// VanguardIA fork: `inline` goes after the count, `accessory` after the
/// waiting mark (both fold the group when pressed), and `actions` at the
/// far right, with buttons of their own over the fold.
struct NotchSessionGroupHeader<Inline: View, Accessory: View, Actions: View>: View {
    let group: NotchSessionGroup
    let collapsed: Bool
    let text: NotchClaudeSessionStrings
    /// A symbol in place of the project's first letter, and its color.
    var symbol: String? = nil
    var symbolTint: Color? = nil
    /// The count, when the group holds more than its rows.
    var count: Int? = nil
    /// Read after the rest of the header.
    var detail: String? = nil
    /// Members folded away that have no session to show a face for: they add to «+N» (VanguardIA fork).
    var extraFaces = 0
    let toggle: () -> Void
    @ViewBuilder var inline: Inline
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var actions: Actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color {
        if let symbolTint { return symbolTint }
        if let provider = group.provider { return provider.tint }
        return NotchClaudeProjectTag.color(group.title)
    }

    private var shownCount: Int { count ?? group.sessions.count }

    private var waitingTint: Color { ClaudeSessionPhase.waitingPermission.tint }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.45))
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.62), value: collapsed)
                mark
                Text(group.title)
                    // 13 pt: the group reads before its rows (VanguardIA fork, 15-12; it was 11).
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let remote = group.remote { NotchRemoteHostBadge(alias: remote) }
                Text("\(shownCount)")
                    .font(.system(size: FilaSesion.marca, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.horizontal, 6)
                    .frame(minWidth: 18, minHeight: 17)
                    .background(.white.opacity(0.1), in: Capsule())
                inline
                Spacer(minLength: 4)
                if collapsed {
                    NotchSessionFaceStack(sessions: group.sessions, extra: extraFaces)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 6)))
                }
                if group.waiting > 0 {
                    HStack(spacing: 2) {
                        Image(systemName: "hand.raised.fill").font(.system(size: 10, weight: .semibold))
                        Text("\(group.waiting)").font(.system(size: FilaSesion.marca, weight: .bold)).monospacedDigit()
                    }
                    .foregroundStyle(waitingTint)
                    .padding(.horizontal, 7)
                    .frame(height: 18)
                    .background(waitingTint.opacity(0.16), in: Capsule())
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
                }
                // Last before the actions, so the agents' quotas line up at the right edge (VanguardIA fork).
                accessory
                // Keeps the room the actions take over the header.
                actions.hidden().accessibilityHidden(true)
            }
            .padding(.leading, 4)
            .padding(.trailing, 6)
            .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
            .background {
                // Folded with someone inside waiting: the header keeps the amber the row had.
                if collapsed, group.waiting > 0 {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(waitingTint.opacity(0.07))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(waitingTint.opacity(0.45), lineWidth: 1)
                        }
                }
            }
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82), value: collapsed)
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.6), value: group.waiting > 0)
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 10, lifts: false))
        .accessibilityLabel(accessibilityText)
        .accessibilityValue(collapsed ? text.groupFolded : text.groupOpen)
        .accessibilityHint(collapsed ? text.groupOpenHint : text.groupFoldHint)
        .overlay(alignment: .trailing) { actions.padding(.trailing, 6) }
    }

    /// A project's first letter on its color, or the agent's own mark.
    @ViewBuilder private var mark: some View {
        if let symbol {
            SymbolImage(symbol)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 18, height: 18)
                .background(tint.opacity(0.22), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .accessibilityHidden(true)
        } else if let provider = group.provider {
            NotchSessionAgentGlyph(provider: provider, size: 10, working: false)
                .frame(width: 18, height: 18)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .accessibilityHidden(true)
        } else {
            Text(group.title.first.map { String($0).uppercased() } ?? "?")
                .font(.system(size: FilaSesion.marca, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 18, height: 18)
                .background(tint.opacity(0.22), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .accessibilityHidden(true)
        }
    }

    private var accessibilityText: String {
        var parts = [group.title, text.groupCount(shownCount)]
        if let remote = group.remote { parts.append("On " + remote + ", over SSH") }
        if group.waiting > 0 { parts.append(text.groupWaiting(group.waiting)) }
        if let detail { parts.append(detail) }
        return parts.joined(separator: ", ")
    }
}

extension NotchSessionGroupHeader where Inline == EmptyView, Actions == EmptyView {
    /// A header with nothing of its own but, maybe, an accessory.
    init(group: NotchSessionGroup, collapsed: Bool, text: NotchClaudeSessionStrings, detail: String? = nil,
         toggle: @escaping () -> Void, @ViewBuilder accessory: () -> Accessory) {
        self.init(group: group, collapsed: collapsed, text: text, detail: detail, toggle: toggle,
                  inline: { EmptyView() }, accessory: accessory, actions: { EmptyView() })
    }
}

extension NotchSessionGroupHeader where Inline == EmptyView, Accessory == EmptyView, Actions == EmptyView {
    init(group: NotchSessionGroup, collapsed: Bool, text: NotchClaudeSessionStrings, toggle: @escaping () -> Void) {
        self.init(group: group, collapsed: collapsed, text: text, toggle: toggle, accessory: { EmptyView() })
    }
}

/// A folded group's sessions as small faces ringed in their phase's color.
struct NotchSessionFaceStack: View {
    let sessions: [ClaudeSession]
    /// More members than sessions, for «+N» (VanguardIA fork).
    var extra = 0

    var body: some View {
        let shown = Array(sessions.prefix(4))
        HStack(spacing: -4) {
            ForEach(shown) { session in
                NotchSessionAgentGlyph(provider: session.provider, size: 9, working: false)
                    .frame(width: 16, height: 16)
                    .background(Color(white: 0.067), in: Circle())
                    .overlay { Circle().strokeBorder(session.tint, lineWidth: 1.5) }
                    .background(Circle().fill(.black).padding(-1.5))
            }
            if sessions.count + extra > shown.count {
                Text("+\(sessions.count + extra - shown.count)")
                    .font(.system(size: FilaSesion.marca, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.leading, 8)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The row's branch, cut in the middle, with the worktree's name when the
/// branch doesn't carry it. The whole of it shows under the pointer.
struct NotchSessionBranchChip: View {
    let branch: String?
    let cwd: String
    var size: CGFloat = 10.5
    var maxWidth: CGFloat = 150

    init(session: ClaudeSession, size: CGFloat = 10.5, maxWidth: CGFloat = 150) {
        self.init(branch: session.branch, cwd: session.cwd, size: size, maxWidth: maxWidth)
    }

    /// For a session that isn't running, as Recent lists it (#332).
    init(branch: String?, cwd: String, size: CGFloat = 10.5, maxWidth: CGFloat = 150) {
        self.branch = branch
        self.cwd = cwd
        self.size = size
        self.maxWidth = maxWidth
    }

    var body: some View {
        if let label = NotchSessionGroups.branchLabel(branch: branch, cwd: cwd) {
            HStack(spacing: 3) {
                Image(systemName: label.inWorktree ? "folder" : "arrow.triangle.branch")
                    .font(.system(size: size - 1.5, weight: .semibold))
                    .imageScale(.small)
                if let worktree = label.worktree {
                    Text(worktree).lineLimit(1).truncationMode(.middle)
                    if label.branch != nil { Text("·").opacity(0.5) }
                }
                if let branch = label.branch {
                    Text(branch).lineLimit(1).truncationMode(.middle)
                }
            }
            .font(.system(size: size))
            .foregroundStyle(.white.opacity(0.5))
            // As wide as the name, up to the cap, where the middle gives way.
            .frame(maxWidth: maxWidth, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .help(label.full)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label.full)
        }
    }
}
