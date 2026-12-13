// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import AppKit
import Foundation

/// La página de GitHub de la isla (fork VanguardIA). Lee con `gh`, como proceso y con la sesión que ya tiene: no pide,
/// guarda ni lee claves, y la consulta es solo de lectura (`GitHubSupport.query`). Lo leído vive en memoria y se
/// olvida al apagar la página. Lee cada 2 min con la página a la vista, cada 3 con alguna CI en curso y cada 15 en
/// reposo, y espera al reinicio cuando la cuota de GitHub baja de la reserva.
@MainActor
final class NotchGitHubService: ObservableObject {
    static let shared = NotchGitHubService()

    @Published private(set) var snapshot: GitHubSnapshot?
    @Published private(set) var problem: GitHubProblem?
    @Published private(set) var refreshing = false

    private var running = false
    private var pageShown = false
    private var lastAttempt: Date?
    private var timer: Timer?

    private init() {}

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        NotchSupport.isEnabled(in: defaults) && NotchSupport.modules(in: defaults).contains(.github)
    }

    // MARK: Marcha

    func syncWithPreferences() {
        guard Self.isEnabled() else { stop(); return }
        guard !running else { return }
        running = true
        refresh()
    }

    /// Apagada: nada se lee y lo leído se olvida.
    func stop() {
        running = false
        timer?.invalidate()
        timer = nil
        snapshot = nil
        problem = nil
        lastAttempt = nil
    }

    func pageAppeared() {
        pageShown = true
        if GitHubSupport.refreshesOnOpen(lastRead: lastAttempt, now: Date()) { refresh() } else { schedule() }
    }

    func pageDisappeared() {
        pageShown = false
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard running, !refreshing,
              let delay = GitHubSupport.nextDelay(pageShown: pageShown, snapshot: snapshot, problem: problem, now: Date())
        else { return }
        let timer = Timer(timeInterval: delay, repeats: false) { _ in
            Task { @MainActor in NotchGitHubService.shared.refresh() }
        }
        timer.tolerance = min(30, delay / 10)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: Lectura

    enum Reading {
        case snapshot(GitHubSnapshot)
        case problem(GitHubProblem)
    }

    /// Lee ya; una lectura en marcha se deja acabar.
    func refresh() {
        guard running, !refreshing else { return }
        refreshing = true
        lastAttempt = Date()
        timer?.invalidate()
        timer = nil
        Task.detached(priority: .utility) {
            let reading = NotchGitHubService.read(now: Date())
            await MainActor.run { NotchGitHubService.shared.apply(reading) }
        }
    }

    private func apply(_ reading: Reading) {
        refreshing = false
        guard running else { return }
        switch reading {
        case .snapshot(let new):
            let changes = GitHubSupport.changes(from: snapshot, to: new)
            snapshot = new
            problem = nil
            announce(changes)
        case .problem(let found):
            // Sin red o sin respuesta se queda lo último leído, con el aviso encima; sin gh o sin sesión, no.
            if found == .noGH || found == .noSession { snapshot = nil }
            problem = found
        }
        schedule()
    }

    /// Sin preguntas, sin colores, sin avisos de versión: solo el JSON. No se añade ninguna clave al entorno.
    nonisolated static func environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["GH_PROMPT_DISABLED"] = "1"
        environment["GH_NO_UPDATE_NOTIFIER"] = "1"
        environment["GH_PAGER"] = ""
        environment["NO_COLOR"] = "1"
        environment["PATH"] = [environment["PATH"], "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ":")
        return environment
    }

    nonisolated static func read(now: Date) -> Reading {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let gh = GitHubSupport.locate(path: ProcessInfo.processInfo.environment["PATH"], home: home) else { return .problem(.noGH) }
        guard GitHubSupport.isReadOnly(GitHubSupport.query) else { return .problem(.unreadable) }
        // Nil es que no arrancó o que pasó el tiempo: casi siempre la red.
        guard let output = ClaudeCLI.run(gh, GitHubSupport.arguments, environment: environment(), timeout: 20) else {
            return .problem(.offline)
        }
        // Un error parcial de GraphQL sale con código 1 pero trae `data`: se usa lo que llegó.
        if let snapshot = GitHubSupport.parse(output.out, now: now) { return .snapshot(snapshot) }
        let problem = GitHubSupport.problem(status: output.status, error: output.error)
        DiagnosticsLog.info("github", "gh api graphql: status \(output.status), \(problem)")
        return .problem(problem)
    }

    // MARK: Avisos

    /// Un aviso breve en la isla cerrada por el cambio más importante; nada si la página ya está a la vista.
    private func announce(_ changes: [GitHubChange]) {
        guard let first = changes.first else { return }
        let notch = NotchService.shared
        if notch.expanded, notch.selected == .github { return }
        let text = GitHubStrings.of(L10n.shared.language.rawValue)
        let more = changes.count > 1 ? " · +\(changes.count - 1)" : ""
        let notice: NotchNotice
        switch first {
        case .broke:
            notice = NotchNotice(event: .github, title: text.brokeTitle, detail: first.line + more,
                                 symbol: NotchGitHubStyle.symbol(.failure), tint: NotchGitHubStyle.rgb(.failure))
        case .reviewed(let pr):
            notice = NotchNotice(event: .github, title: text.review(pr.lastReview), detail: first.line + more,
                                 symbol: NotchGitHubStyle.reviewSymbol(pr.lastReview),
                                 tint: NotchGitHubStyle.reviewRGB(pr.lastReview))
        case .reviewRequested:
            notice = NotchNotice(event: .github, title: text.requestedTitle, detail: first.line + more,
                                 symbol: NotchGitHubStyle.waitingSymbol, tint: NotchGitHubStyle.waitingRGB)
        }
        notch.show(notice)
    }

    // MARK: Abrir

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func copy(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }
}
