// SPDX-License-Identifier: GPL-3.0-or-later
//
// One check per island page that had no render: it draws the page with sample
// data and keeps the picture. Where a service keeps its state private, the
// page is composed from its own public cards, as each function says.

import SwiftUI

@MainActor
enum NotchPageRenders {
    static func run() {
        controls()
        mixer()
        music()
        captures()
        files()
        system()
        tools()
        notifications()
        agents()
        sessions()
        watch()
        rss()
        weather()
        github()
        downloads()
        timer()
    }

    /// The Mac's own readings: the monitor samples while the page is "visible",
    /// twice, so the network has a rate.
    static func system() {
        SystemMonitor.shared.setNotchVisible(true)
        RunLoop.main.run(until: Date().addingTimeInterval(3.5))
        defer { SystemMonitor.shared.setNotchVisible(false) }
        PageRender.render("system") {
            NotchSystemView(size: PageRender.pageSize) { _ in }
        }
    }

    /// A red pull request among green ones, from the GitHub tests' fixture.
    static func github() {
        let data = try? Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/github/algo-rojo.json"))
        let snapshot = data.flatMap { GitHubSupport.parse($0, now: Date()) }
        PageRender.expect(snapshot != nil, "github: the fixture algo-rojo.json parses")
        PageRender.render("github") {
            NotchGitHubPage(snapshot: snapshot, problem: nil, refreshing: false, text: .es, now: nil,
                            size: PageRender.pageSize)
                .notchBand(trailing: { NotchGitHubActions() })
        }
    }

    /// Three downloads in the page's own list of cards. The service publishes
    /// its items privately, so the list repeats NotchDownloadsView's body with
    /// the same cards and fade.
    static func downloads() {
        let now = Date()
        let items = [
            NotchDownloadItem(id: "1", url: URL(fileURLWithPath: "/tmp/Volantazo-V40-final.mp4"),
                              name: "Volantazo-V40-final.mp4", receivedBytes: 1_240_000_000, fraction: 0.47,
                              completed: false, date: now),
            NotchDownloadItem(id: "2", url: URL(fileURLWithPath: "/tmp/modelos-comfyui.zip"), name: "modelos-comfyui.zip",
                              receivedBytes: 380_000_000, fraction: nil, completed: false, date: now),
            NotchDownloadItem(id: "3", url: URL(fileURLWithPath: "/tmp/Factura-diciembre.pdf"),
                              name: "Factura-diciembre.pdf", receivedBytes: 182_000, fraction: 1, completed: true,
                              active: false, date: now.addingTimeInterval(-90)),
        ]
        PageRender.render("downloads") {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(items) { NotchDownloadCard(item: $0) }
                }
            }
            .scrollIndicators(.automatic)
            .notchScrollEdgeFade()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .notchBand(leading: { NotchBandMenuLabel(title: "Descargas", symbol: "folder") })
        }
    }

    /// A Pomodoro running in memory: the page reads the live session.
    static func timer() {
        let settings = PageRender.settings([DefaultsKey.notchTimerMode: NotchTimerMode.pomodoro.rawValue,
                                            DefaultsKey.notchTimerSoundEnabled: false])
        NotchTimerService.shared.syncWithPreferences()
        NotchTimerService.shared.start(mode: .pomodoro, minutes: 25)
        defer { NotchTimerService.shared.stop() }
        PageRender.expect(NotchTimerService.shared.session.hasSession, "timer: the Pomodoro starts in memory")
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        let height = NotchLayout.timer(mode: .pomodoro, hasSession: true, height: PageRender.contentHeight)
        PageRender.render("timer", height: height, settings: settings) {
            NotchTimerView(size: CGSize(width: PageRender.contentWidth, height: height))
        }
    }

    /// The default controls. Volume and brightness read the live services,
    /// which the renders leave stopped, so their rows show their setup state.
    static func controls() {
        PageRender.render("controls") {
            NotchControlsView(service: .shared, size: PageRender.pageSize)
        }
    }

    /// The mixer with its audio services stopped: no app is playing.
    static func mixer() {
        PageRender.render("mixer", preview: true) {
            NotchMixerView(size: PageRender.pageSize)
        }
    }

    /// The player with nothing playing, as Settings previews it.
    static func music() {
        PageRender.render("music", preview: true) {
            NotchMusicView(size: PageRender.pageSize, extrasHeight: 0)
        }
    }

    static func captures() {
        PageRender.render("captures") {
            RecentCapturesView(onClose: nil, notchSize: PageRender.pageSize)
                .notchBand(trailing: { NotchClearCapturesButton() })
        }
    }

    static func files() {
        PageRender.render("files", preview: true) {
            NotchFilesView(service: .shared)
        }
    }

    static func tools() {
        PageRender.render("tools") {
            QuickLauncherView(notchSize: PageRender.pageSize)
        }
    }

    /// Without Accessibility for the render, the page asks for it.
    static func notifications() {
        PageRender.render("notifications") {
            NotchNotificationsView(size: PageRender.pageSize)
                .notchBand(trailing: { NotchClearNotificationsButton() })
        }
    }

    /// The AI page's first cards on the Developer build's sample usage
    /// (NotchAgentsUsageProbe): the service's snapshot is private.
    static func agents() {
        let now = Date()
        let snapshot = NotchAgentsUsageProbe.snapshot(now: now)
        let text = FeatureStrings.notchAgents(L10n.shared.language)
        PageRender.render("agents") {
            ScrollView {
                VStack(spacing: NotchAgentSupport.spacing) {
                    HStack(spacing: NotchAgentSupport.spacing) {
                        NotchAgentLimitsCard(provider: .claude, snapshot: snapshot, now: now, display: .remaining, text: text)
                        NotchAgentLimitsCard(provider: .codex, snapshot: snapshot, now: now, display: .remaining, text: text)
                    }
                    .frame(height: NotchAgentSupport.limitsCardHeight)
                    HStack(spacing: NotchAgentSupport.spacing) {
                        NotchAgentSpendCard(snapshot: snapshot, providers: [.claude, .codex], period: .week, text: text)
                        NotchAgentLiveCard(snapshot: snapshot, providers: [.claude, .codex], text: text)
                    }
                    .frame(height: NotchAgentSupport.cardHeight)
                }
            }
            .notchScrollEdgeFade()
        }
    }

    /// Four sessions in the list's own rows: one asks to run a command, one
    /// runs a tool, a Codex one writes, one has finished.
    static func sessions() {
        let now = Date()
        func session(_ id: String, _ project: String, _ provider: ClaudeSessionProvider, _ phase: ClaudeSessionPhase,
                     since: TimeInterval, tool: ClaudeToolUse? = nil) -> ClaudeSession {
            var session = ClaudeSession(id: id, pid: 7, cwd: "/Users/demo/Projects/\(project)", project: project,
                                        name: project, branch: "main",
                                        host: .terminal(tty: "/dev/ttys00\(id)"), phase: phase,
                                        phaseSince: now.addingTimeInterval(since), turnStarted: now.addingTimeInterval(since),
                                        currentTool: tool, timeline: [], subagents: [], tokens: AgentTokens(), cost: 0,
                                        hooked: true)
            session.provider = provider
            return session
        }
        let sessions = [
            ClaudeSessionSample.waiting(round: 1, home: URL(fileURLWithPath: "/Users/demo"), now: now),
            session("2", "kairo", .claude, .runningTool, since: -95,
                    tool: ClaudeToolUse(id: "t", name: "Bash", summary: "swift build", started: now.addingTimeInterval(-8))),
            session("3", "mapa", .codex, .generating, since: -40),
            session("4", "web", .claude, .finished, since: -600),
        ]
        let text = FeatureStrings.notchClaudeSessions(L10n.shared.language)
        PageRender.render("sessions", preview: true) {
            ScrollView {
                VStack(spacing: FilaSesion.entreFilas) {
                    ForEach(sessions) { session in
                        NotchClaudeSessionRow(session: session, name: session.name, now: now, text: text, open: {})
                    }
                }
            }
            .notchScrollEdgeFade()
        }
    }

    /// The four templates, with Screen Recording granted.
    static func watch() {
        PageRender.render("watch", preview: true) {
            NotchWatchSetupContent(enabled: .constant(true), granted: true, allow: {}, start: { _ in })
        }
    }

    /// The feed's state is private and only fills from the network, so the
    /// page shows its first-run state.
    static func rss() {
        PageRender.render("rss", preview: true) {
            NotchRSSView(size: PageRender.pageSize)
                .notchBand(leading: { NotchRSSFilterMenu() }, trailing: { NotchRSSActions() })
        }
    }

    /// Madrid with a forecast cached a minute ago, so the store never fetches.
    static func weather() {
        let now = Date()
        let hour = floor(now.timeIntervalSince1970 / 3600) * 3600
        let day = floor(now.timeIntervalSince1970 / 86_400) * 86_400
        let hours = (0..<30).map { hour + Double($0) * 3600 }
        let temps = hours.indices.map { 9 + 5 * sin(Double($0) / 4) }
        let codes = hours.indices.map { [1, 2, 3, 61, 2, 0][$0 % 6] }
        let days = (0..<6).map { day + Double($0) * 86_400 }
        let forecast: [String: Any] = [
            "timezone": "Europe/Madrid",
            "current": ["time": now.timeIntervalSince1970, "temperature_2m": 11.4, "apparent_temperature": 9.8,
                        "weather_code": 2, "is_day": 1, "relative_humidity_2m": 62, "wind_speed_10m": 3.4,
                        "wind_direction_10m": 230, "wind_gusts_10m": 7.1],
            "hourly": ["time": hours, "weather_code": codes, "temperature_2m": temps,
                       "is_day": hours.map { Int($0) % 86_400 / 3600 >= 8 && Int($0) % 86_400 / 3600 < 18 ? 1 : 0 },
                       "precipitation": hours.indices.map { $0 % 6 == 3 ? 0.6 : 0 },
                       "precipitation_probability": hours.indices.map { [5, 10, 20, 60, 30, 5][$0 % 6] },
                       "uv_index": hours.indices.map { Double($0 % 6) }, "visibility": hours.map { _ in 24_000 }],
            "daily": ["time": days, "weather_code": [2, 3, 61, 1, 0, 2],
                      "temperature_2m_min": [4, 6, 7, 3, 2, 5], "temperature_2m_max": [13, 12, 10, 14, 15, 13],
                      "sunrise": days.map { $0 + 7.6 * 3600 }, "sunset": days.map { $0 + 16.9 * 3600 }],
        ]
        let place: [String: Any] = ["name": "Madrid", "latitude": 40.4168, "longitude": -3.7038,
                                    "admin1": "Comunidad de Madrid", "country": "España"]
        let cache: [String: Any] = ["date": now.addingTimeInterval(-60).timeIntervalSinceReferenceDate,
                                    "forecast": forecast, "schema": 1]
        let encode = { (object: Any) in (try? JSONSerialization.data(withJSONObject: object)) ?? Data() }
        UserDefaults.standard.register(defaults: [
            DefaultsKey.notchWeatherEnabled: true,
            DefaultsKey.notchWeatherPlace: encode(place),
            "notchWeatherCache.40.4168,-3.7038": encode(cache),
        ])
        WeatherStore.shared.sync()
        PageRender.render("weather") {
            NotchWeatherView(size: PageRender.pageSize)
        }
    }
}
