// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

#if OPENBAR_DEVELOPMENT
import AppKit
import SwiftUI

/// Shows the AI page's cards on sample usage in an ordinary window, for
/// screenshots and recordings of the usage cards while another island runs.
/// Reads no logs, starts no service and writes no preferences.
///
///     Openbar --agents-usage-probe [--used] [--replay] [--accounts] [--width 520]
enum NotchAgentsUsageProbe {
    static func isRequested(by arguments: [String]) -> Bool { arguments.contains("--agents-usage-probe") }

    static func runAndExit() {
        let arguments = CommandLine.arguments
        let width = arguments.firstIndex(of: "--width").flatMap { arguments.dropFirst($0 + 1).first }
            .flatMap(Double.init).map { CGFloat($0) } ?? 520
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        let content = ProbePage(width: width, display: arguments.contains("--used") ? .used : .remaining,
                                replay: arguments.contains("--replay"), accounts: arguments.contains("--accounts"))
        let host = NSHostingView(rootView: content)
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = "AI Agents usage probe"
        window.contentView = host
        window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        print("probe window \(window.windowNumber)")
        fflush(stdout)
        NSApp.run()
    }

    static func snapshot(now: Date) -> AgentUsageSnapshot {
        let hour: TimeInterval = 3600
        let claude = AgentLimits(provider: .claude, windows: [
            AgentLimitWindow(id: "claude.session", kind: .session, minutes: 300, scope: nil, usedPercent: 88,
                             resetsAt: now.addingTimeInterval(2.2 * hour)),
            AgentLimitWindow(id: "claude.week", kind: .weekly, minutes: 10_080, scope: nil, usedPercent: 71,
                             resetsAt: now.addingTimeInterval(4.6 * 24 * hour))
        ], observedAt: now.addingTimeInterval(-120), source: .account)
        let codex = AgentLimits(provider: .codex, windows: [
            AgentLimitWindow(id: "codex.300", kind: .session, minutes: 300, scope: nil, usedPercent: 12,
                             resetsAt: now.addingTimeInterval(3.8 * hour)),
            AgentLimitWindow(id: "codex.10080", kind: .weekly, minutes: 10_080, scope: nil, usedPercent: 34,
                             resetsAt: now.addingTimeInterval(6.1 * 24 * hour))
        ], observedAt: now.addingTimeInterval(-60), source: .sessionLog)
        var records: [AgentUsageRecord] = []
        for day in 0..<14 {
            for slot in 0..<6 {
                let date = now.addingTimeInterval(-Double(day) * 24 * hour - Double(slot) * 1.7 * hour)
                let scale = Double((day * 7 + slot * 3) % 11 + 2)
                for provider in [AgentProvider.claude, .codex] {
                    let weight = provider == .claude ? 1.0 : 0.45
                    let tokens = AgentTokens(input: Int(9_000 * scale * weight), cacheWrite: Int(14_000 * scale * weight),
                                             cacheRead: Int(190_000 * scale * weight), output: Int(6_000 * scale * weight))
                    records.append(AgentUsageRecord(provider: provider, date: date,
                                                    model: provider == .claude ? "claude-opus-5-5" : "gpt-6-astra",
                                                    project: ["openbar", "site", "api"][(day + slot) % 3],
                                                    session: "\(provider.rawValue)-\(day)", tokens: tokens,
                                                    cost: 0.21 * scale * weight, savings: 0.12 * scale * weight))
                }
            }
        }
        let live = AgentLiveSession(id: "live", provider: .claude, started: now.addingTimeInterval(-754),
                                    lastActivity: now, model: "claude-opus-5-5", project: "openbar",
                                    tokens: AgentTokens(input: 4_000, cacheWrite: 6_000, cacheRead: 80_000, output: 20_000),
                                    cost: 4.56)
        return AgentUsageSummary.snapshot(records: records, limits: [.claude: claude, .codex: codex], live: [live],
                                          plans: [.claude: AgentPlan(name: "Max 20×", monthlyPrice: 200),
                                                  .codex: AgentPlan(name: "Plus", monthlyPrice: 20)],
                                          providers: [.claude, .codex], now: now)
    }
}

private struct ProbePage: View {
    let width: CGFloat
    let display: NotchAgentLimitDisplay
    let replay: Bool
    let accounts: Bool
    @State private var generation = 0

    private var text: NotchAgentStrings { FeatureStrings.notchAgents(L10n.shared.language) }

    var body: some View {
        let now = Date()
        let snapshot = NotchAgentsUsageProbe.snapshot(now: now)
        let pairs = width >= NotchAgentSupport.pairWidth
        VStack(spacing: NotchAgentSupport.spacing) {
            row(index: 0, pairs: pairs, height: accounts ? NotchAgentSupport.accountLimitsCardHeight
                : NotchAgentSupport.limitsCardHeight) {
                NotchAgentLimitsCard(provider: .claude, snapshot: snapshot, now: now, display: display, text: text)
            } second: {
                if accounts {
                    NotchAgentLimitsCard(provider: .codex, snapshot: snapshot, now: now, display: display, text: text,
                                         account: NotchAgentAccount(name: "Work", limits: snapshot.limits[.codex],
                                                                    plan: "Pro", checking: false, failure: nil,
                                                                    refreshHint: "Refresh", checkLabel: "Check") {})
                } else {
                    NotchAgentLimitsCard(provider: .codex, snapshot: snapshot, now: now, display: display, text: text)
                }
            }
            row(index: 1, pairs: pairs, height: NotchAgentSupport.cardHeight) {
                NotchAgentSpendCard(snapshot: snapshot, providers: [.claude, .codex], period: .week, text: text)
            } second: {
                NotchAgentLiveCard(snapshot: snapshot, providers: [.claude, .codex], text: text)
            }
            NotchAgentTrendCard(snapshot: snapshot, providers: [.claude, .codex], period: .week, text: text)
                .modifier(NotchAgentEntrance(index: pairs ? 4 : 2))
                .frame(height: NotchAgentSupport.chartHeight)
        }
        .id(generation)
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .frame(width: width + 40)
        .background(.black)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, L10n.shared.language.formattingLocale())
        .task {
            guard replay else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                generation += 1
            }
        }
    }

    @ViewBuilder
    private func row<First: View, Second: View>(index: Int, pairs: Bool, height: CGFloat,
                                                @ViewBuilder first: () -> First,
                                                @ViewBuilder second: () -> Second) -> some View {
        if pairs {
            HStack(spacing: NotchAgentSupport.spacing) {
                first().modifier(NotchAgentEntrance(index: index * 2))
                second().modifier(NotchAgentEntrance(index: index * 2 + 1))
            }
            .frame(height: height)
        } else {
            first().modifier(NotchAgentEntrance(index: index * 2)).frame(height: height)
            second().modifier(NotchAgentEntrance(index: index * 2 + 1)).frame(height: height)
        }
    }
}
#endif
