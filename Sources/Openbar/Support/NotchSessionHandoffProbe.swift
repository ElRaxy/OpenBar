// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

#if OPENBAR_DEVELOPMENT
import AppKit
import SwiftUI

/// `--handoff-probe <folder>` draws the session handoff (#404) on a made-up
/// finished session into PNGs, offscreen, and quits: the session's page with
/// the open list folded and shown, with previews off, after a clean turn,
/// enlarged, the turn's changes, a row of the list, the finished notice and
/// the closed strip's counts, in the app's language (`-appLanguage de` picks
/// one for a run). It reads no session and writes no preference: the pages
/// get scratch suites that are only registered, never saved.
enum NotchSessionHandoffProbe {
    static func isRequested(by arguments: [String]) -> Bool { arguments.contains("--handoff-probe") }

    static func runAndExit() {
        let arguments = CommandLine.arguments
        let folder = arguments.firstIndex(of: "--handoff-probe")
            .flatMap { arguments.dropFirst($0 + 1).first }
            .map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        var failures: [String] = []
        MainActor.assumeIsolated { draw(to: folder, failures: &failures) }
        if failures.isEmpty {
            print("handoff probe: ok, \(folder.path)")
            exit(0)
        }
        failures.forEach { print("handoff probe: \($0)") }
        exit(1)
    }

    private static func defaults(previews: Bool) -> UserDefaults {
        let suite = UserDefaults(suiteName: "com.openbar.tests.handoff-probe.\(previews)")!
        suite.register(defaults: Defaults.registeredDefaults.merging([
            DefaultsKey.notchSessionsContentPreview: previews,
            DefaultsKey.notchSessionsSidebarHidden: false,
        ]) { $1 })
        return suite
    }

    static let now = Date()
    static let cwd = "/Users/me/code/openbar"
    static let reply = """
        The retry now backs off and the tests for it pass.

        ## Next steps
        - Deploy to staging
        - Watch the error rate for an hour
        """

    static func diffs() -> [ClaudeFileDiff] {
        ClaudeFileDiffs.patch(path: "Sources/Net/Retry.swift", """
            @@ -12,6 +12,9 @@
             struct Retry {
            -    let attempts = 3
            +    let attempts = 5
            +    /// Waits twice as long after each failure.
            +    var backoff: TimeInterval = 0.5
                 func run() async throws {
            -        try await once()
            +        try await withBackoff { try await once() }
                 }
             }
            """) + ClaudeFileDiffs.patch(path: "Tests/RetryTests.swift", """
            @@ -1,3 +1,6 @@
             import XCTest
            +
            +final class RetryTests: XCTestCase {
            +    func testBacksOff() async throws { XCTAssertEqual(Retry().attempts, 5) }
             }
            """)
    }

    static func handoff(previews: Bool, clean: Bool = false, unchecked: Bool = false) -> SessionHandoff {
        var handoff = SessionHandoff()
        handoff.changed = [SessionHandoff.File(path: previews ? "Sources/Net/Retry.swift" : nil, added: 4, removed: 2),
                           SessionHandoff.File(path: previews ? "Tests/RetryTests.swift" : nil, added: 3, removed: 0),
                           SessionHandoff.File(path: previews ? "README.md" : nil, added: 5, removed: 4)]
        handoff.changedCount = 3
        handoff.added = 12
        handoff.removed = 6
        handoff.checks = [
            SessionHandoff.Check(kind: .test, label: previews ? "swift test" : nil, outcome: .passed),
            SessionHandoff.Check(kind: .lint, label: previews ? "swiftlint" : nil, outcome: clean ? .passed : .failed, exitCode: 2),
            SessionHandoff.Check(kind: .build, label: previews ? "./build.sh" : nil, outcome: .passed),
        ]
        if unchecked { handoff.checks = [] }
        handoff.replyRead = previews
        if !clean {
            handoff.open = [SessionHandoff.Open(source: .task, text: previews ? "Update the changelog" : nil),
                            SessionHandoff.Open(source: .check, text: previews ? "swiftlint" : nil)]
            if previews {
                handoff.open += [SessionHandoff.Open(source: .reply, text: "Deploy to staging"),
                                 SessionHandoff.Open(source: .reply, text: "Watch the error rate for an hour")]
            }
        }
        if previews { handoff.diffs = diffs() }
        return handoff
    }

    static func session(previews: Bool, clean: Bool = false, unchecked: Bool = false,
                        phase: ClaudeSessionPhase = .finished) -> ClaudeSession {
        let reply = clean ? "The retry now backs off, and the tests, lint and build pass." : Self.reply
        let started = now.addingTimeInterval(-260)
        var session = ClaudeSession(
            id: "handoff-probe", pid: 0, cwd: cwd, project: "openbar", name: "openbar", branch: "feat/retry",
            model: "claude-opus-5-5", host: .terminal(tty: "/dev/ttys001"), phase: phase, phaseSince: now.addingTimeInterval(-20),
            turnStarted: started, waitingFor: nil, currentTool: nil, permission: nil,
            timeline: [ClaudeToolUse(id: "1", name: "Edit", summary: previews ? "Retry.swift" : nil, started: started, finished: started),
                       ClaudeToolUse(id: "2", name: "Bash", summary: previews ? "swift test" : nil, started: started, finished: started),
                       ClaudeToolUse(id: "3", name: "Bash", summary: previews ? "swiftlint" : nil, started: started,
                                     finished: started, failed: !clean)],
            subagents: [], tasks: ClaudeTaskProgress(done: clean ? 4 : 3, total: 4), tokens: AgentTokens(input: 4000, output: 18000), cost: 1.84,
            title: previews ? "Back off between retries" : nil, lastText: previews ? reply : nil, hooked: true)
        session.turnEndedAt = now.addingTimeInterval(-20)
        session.turnCompleted = true
        if previews {
            session.chat = [ClaudeChatMessage(id: 1, role: .user, text: "Make the retry back off, and test it.", at: started),
                            ClaudeChatMessage(id: 2, role: .assistant, text: "Looking at the retry first.", at: started.addingTimeInterval(4)),
                            ClaudeChatMessage(id: 3, role: .assistant, text: reply, at: now.addingTimeInterval(-20), endsTurn: true)]
        }
        session.handoff = handoff(previews: previews, clean: clean, unchecked: unchecked)
        var whole = handoff(previews: previews, clean: clean)
        whole.changedCount = 7
        whole.added = 64
        whole.removed = 21
        whole.checks.append(SessionHandoff.Check(kind: .typecheck, outcome: .passed))
        session.sessionHandoff = whole
        return session
    }

    @MainActor private static func draw(to folder: URL, failures: inout [String]) {
        let text = FeatureStrings.notchClaudeSessions(L10n.shared.language)
        func save<V: View>(_ name: String, _ view: V, size: CGSize, previews: Bool = true) {
            let root = view
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .padding(14)
                .background(Color.black)
                .environment(\.colorScheme, .dark)
                .defaultAppStorage(defaults(previews: previews))
            let host = NSHostingView(rootView: root)
            host.frame = CGRect(x: 0, y: 0, width: size.width + 28, height: size.height + 28)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
            window.orderFrontRegardless()
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(1.4))
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                failures.append("no image for \(name)")
                return
            }
            host.cacheDisplay(in: host.bounds, to: rep)
            window.orderOut(nil)
            guard let data = rep.representation(using: .png, properties: [:]),
                  (try? data.write(to: folder.appendingPathComponent(name + ".png"))) != nil else {
                failures.append("could not write \(name)")
                return
            }
        }
        let page = CGSize(width: 540, height: 560)
        NotchSessionHandoffBlock.probeOpen = false
        save("detail-collapsed", NotchClaudeSessionDetailView(session: session(previews: true), size: page), size: page)
        NotchSessionHandoffBlock.probeOpen = true
        save("detail-expanded", NotchClaudeSessionDetailView(session: session(previews: true), size: page), size: page)
        NotchSessionHandoffBlock.probeOpen = false
        save("detail-previews-off", NotchClaudeSessionDetailView(session: session(previews: false), size: page), size: page,
             previews: false)
        save("detail-clean", NotchClaudeSessionDetailView(session: session(previews: true, clean: true), size: page), size: page)
        save("detail-nothing-checked", NotchClaudeSessionDetailView(session: session(previews: true, unchecked: true), size: page),
             size: page)
        save("detail-idle", NotchClaudeSessionDetailView(session: session(previews: true, phase: .idle), size: page), size: page)
        let large = CGSize(width: 1180, height: 680)
        NotchSessionHandoffBlock.probeOpen = true
        save("large", NotchClaudeSessionLargeView(session: session(previews: true), text: text, open: {}, showDiff: {}),
             size: large)
        NotchSessionHandoffBlock.probeOpen = false
        save("large-previews-off", NotchClaudeSessionLargeView(session: session(previews: false), text: text, open: {}),
             size: large, previews: false)
        save("turn-diff", NotchSessionTurnDiffPage(handoff: handoff(previews: true), text: text) {}, size: page)
        save("turn-diff-large", NotchSessionTurnDiffPage(handoff: handoff(previews: true), text: text, large: true) {},
             size: CGSize(width: 900, height: 560))
        let finished = session(previews: true)
        let row = VStack(spacing: 8) {
            NotchClaudeSessionRow(session: finished, name: "openbar", now: now, text: text, open: {})
            NotchClaudeSessionRow(session: session(previews: true, clean: true), name: "site", now: now, text: text, open: {})
            NotchClaudeSessionRow(session: session(previews: false), name: "api", now: now, text: text, open: {})
        }
        save("session-rows", row, size: CGSize(width: 520, height: 170))
        let geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                                     cameraWidth: 180, layout: .spacious)
        let notice = NotchNotice(event: .sessions, title: "openbar", detail: "\(text.finishedAfter("4m")) · \(text.handoffOpen(2))",
                                 symbol: NotchClaudeSessionsSupport.symbol(.finished), agent: .claude, sessionID: "handoff-probe",
                                 accent: text.handoffOpen(2))
        let wings = notice.wings(in: geometry)
        let width = wings.leading + geometry.noticeCameraGap + wings.trailing
        save("finished-notice", NotchNoticeView(notice: notice, geometry: geometry)
                .frame(width: width, height: geometry.stripHeight)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 10))
                .overlay { Capsule().fill(Color(white: 0.16)).frame(width: geometry.noticeCameraGap - 20, height: 8) },
             size: CGSize(width: width, height: geometry.stripHeight))
        var counts = ClaudeSessionCounts(working: 1, finished: 2)
        counts.open = 3
        save("strip-counts", NotchClaudeSessionStripCounts(counts: counts, size: 13), size: CGSize(width: 140, height: 24))
    }
}
#endif
