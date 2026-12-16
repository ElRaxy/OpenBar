// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy
//
// The Sessions page as the list draws it (VanguardIA fork, 15-12): the Map's
// group folded on top, the sessions grouped by agent with the quotas left
// out, and «Olvidadas» folded last. The list's own view reads its sessions
// from the running service, so the page is composed here from the same
// public pieces, in the same order and with the same gaps.

import SwiftUI

@MainActor
enum SessionsPageRender {
    /// A fixed moment, so every clock in the picture reads the same each run.
    static let now = Date(timeIntervalSince1970: 1_797_000_000)

    static func session(_ id: String, _ name: String, _ phase: ClaudeSessionPhase, since: TimeInterval,
                        project: String = "VanguardIA", branch: String = "main", provider: ClaudeSessionProvider = .claude,
                        title: String? = nil, tool: ClaudeToolUse? = nil, permission: ClaudePermission? = nil,
                        tasks: ClaudeTaskProgress? = nil, auto: Bool = false, context: Int? = nil) -> ClaudeSession {
        let start = now.addingTimeInterval(-since)
        var session = ClaudeSession(
            id: id, pid: 7, cwd: "/Users/demo/" + project, project: project, name: name, branch: branch,
            model: provider == .codex ? "gpt-5.5-codex" : "claude-opus-5-5", host: .ghostty(tty: "/dev/ttys00\(id.count)"),
            phase: phase, phaseSince: start, turnStarted: phase.isWorking ? start : nil, waitingFor: nil,
            currentTool: tool, permission: permission, timeline: [], subagents: [], tasks: tasks,
            tokens: AgentTokens(input: 4000, output: 9000), cost: 0, title: title, lastText: nil, hooked: true)
        session.provider = provider
        session.autoMode = auto
        if let context { session.context = ClaudeContextUse(used: context, window: 200_000) }
        return session
    }

    static func ended(_ session: ClaudeSession, ago: TimeInterval) -> ClaudeSession {
        var session = session
        session.phase = .idle
        session.phaseSince = now.addingTimeInterval(-ago + 600)
        session.turnStarted = now.addingTimeInterval(-ago - 900)
        session.turnEndedAt = now.addingTimeInterval(-ago)
        session.turnCompleted = true
        session.lastActive = session.turnEndedAt
        return session
    }

    static func running(_ command: String, ports: [Int]) -> ClaudeRunningTask {
        ClaudeRunningTask(id: command, command: command, ports: ports, started: now.addingTimeInterval(-3600))
    }

    /// Ten sessions as on Alex's island on 14-12: one asks to run a command, one
    /// asks a question, four work, one waits on the plan, one has finished, and
    /// two have waited hours on a reply.
    static let sessions: [ClaudeSession] = {
        let push = session("deploy", "Deploy de Volantazo", .waitingPermission, since: 3 * 60 + 40, title: "Subir el build",
                           permission: ClaudePermission(requestID: "r1", tool: "Bash", summary: "git push origin main",
                                                        detail: "git push origin main", offersAlways: true,
                                                        since: now.addingTimeInterval(-(3 * 60 + 40))))
        var question = session("intro", "Intro de LHFM v5", .waitingInput, since: 7 * 60, title: "¿Curva A o B?")
        question.permission = ClaudePermission(requestID: "q1", tool: ClaudeQuestion.tool, summary: "¿Seguimos con la curva B?",
                                               offersAlways: false, since: now.addingTimeInterval(-7 * 60),
                                               questions: [ClaudeQuestion(question: "¿Seguimos con la curva B?",
                                                                          options: [.init(label: "Sí"), .init(label: "No")])])
        var migration = session("android", "Migración de cuentas Android-iPhone", .runningTool, since: 5 * 60 + 50,
                                tool: ClaudeToolUse(id: "t1", name: "Read", summary: "i_s.png",
                                                    started: now.addingTimeInterval(-4), finished: nil),
                                auto: true, context: 168_000)
        migration.running = [running("python3 -m http.server 8100", ports: [8100])]
        var bots = session("bots", "BotsTrading", .background, since: 85 * 60, title: "Esperar al siguiente mensaje de #claudes",
                           auto: true, context: 152_000)
        bots.backgroundLabel = "Esperar al siguiente mensaje de #claudes"
        bots.running = [running("python3 vigilar.py", ports: []), running("node bot.js", ports: []),
                        running("tail -f registro.log", ports: [])]
        let notch = session("muster", "Asistente del notch de Muster", .runningTool, since: 77, branch: "sesiones-1215",
                            tool: ClaudeToolUse(id: "t2", name: "Bash", summary: "python3 -I /tmp/qa_sesiones.py",
                                                started: now.addingTimeInterval(-20), finished: nil),
                            tasks: ClaudeTaskProgress(done: 3, total: 5))
        let voice = session("voz", "Voz local para vídeo PUJ", .generating, since: 2 * 60 + 57, title: "Vigilar la corriente")
        let limited = session("seo", "Auditoría SEO de Brumly", .limited, since: 25 * 60, project: "brumly",
                              title: "Encabezados de las fichas")
        let finished = session("kairo", "Kairo: tokens de diseño", .finished, since: 4 * 60, project: "kairo",
                               branch: "feat/tokens", title: "Tokens de color para Inicio")
        let codex = session("yt", "Subida auditable a YouTube", .generating, since: 4 * 60 + 5, branch: "feat/subida",
                            provider: .codex, title: "Reserva de tramos atómica")
        var old = session("miniaturas", "Miniaturas PG ronda 5", .waitingInput, since: 3 * 3600 + 300, project: "lasthourfm")
        old.permission = ClaudePermission(requestID: "q2", tool: ClaudeQuestion.tool, summary: "¿Seguimos con el estilo B?",
                                          offersAlways: false, since: now.addingTimeInterval(-(3 * 3600 + 300)),
                                          questions: [ClaudeQuestion(question: "¿Seguimos con el estilo B?",
                                                                     options: [.init(label: "Sí"), .init(label: "No")])])
        let older = ended(session("brumly", "Brumly: importar catálogo", .idle, since: 0, project: "brumly",
                                  branch: "feat/catalogo", provider: .codex, title: "Importar 40 productos"), ago: 5 * 3600)
        return NotchClaudeSessionsSupport.sorted([push, question, migration, bots, notch, voice, limited, finished, codex,
                                                  old, older])
    }()

    /// The Map with six Codex delegates and no central orchestrator (its lead is «suelta»), from the fixture.
    static let tarjeta: MapaTarjeta? = {
        let url = URL(fileURLWithPath: "Tests/Fixtures/mapa/estado-orquestador-6codex.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        var conexion = MapaConexion()
        return MapaTarjeta.componer(conexion.registrar(MapaLectura.de(hayToken: true, codigo: 200, cuerpo: data)), ahora: now)
    }()

    static func card(_ file: String) -> MapaTarjeta? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/mapa/\(file).json")) else { return nil }
        var conexion = MapaConexion()
        return MapaTarjeta.componer(conexion.registrar(MapaLectura.de(hayToken: true, codigo: 200, cuerpo: data)), ahora: now)
    }

    static func render() {
        let text = FeatureStrings.notchClaudeSessions(L10n.shared.language)
        let settings = PageRender.settings([DefaultsKey.notchSessionsGrouping: NotchSessionGrouping.agent.rawValue])
        PageRender.expect(tarjeta != nil, "sessions: the Map's fixture composes a card")
        let page = Page(sessions: sessions, tarjeta: tarjeta, text: text)
        // As Alex sees it without scrolling, and the whole list.
        PageRender.render("sessions", settings: settings) { page }
        PageRender.render("sessions-entera", height: page.height, settings: settings) { page.fixedSize(horizontal: false, vertical: true) }
        // The Map and «Olvidadas» unfolded: the orchestrator, its delegates and the forgotten rows.
        let open = Page(sessions: sessions, tarjeta: tarjeta, text: text, unfolded: true)
        PageRender.render("sessions-abiertas", height: open.height, settings: settings) { open.fixedSize(horizontal: false, vertical: true) }
        // The quota rings in a group header: the 5 h window at 80 % halfway (runs out first, amber) and the week at
        // 30 % halfway, each with the even-pace notch.
        let quota = NotchSessionLimitsSupport.GroupQuota(
            provider: .claude,
            session: AgentLimitWindow(id: "5h", kind: .session, minutes: 300, scope: nil, usedPercent: 80,
                                      resetsAt: now.addingTimeInterval(9000)),
            weekly: AgentLimitWindow(id: "sem", kind: .weekly, minutes: 10080, scope: nil, usedPercent: 30,
                                     resetsAt: now.addingTimeInterval(302_400)),
            resets: nil)
        PageRender.expect(NotchSessionGroupQuotas.lectura(quota, now: now, locale: Locale(identifier: "es_ES"))
            .contains("a este ritmo se acaba"), "sessions: the fast 5 h window says when it runs out")
        PageRender.render("cuotas-ritmo", height: 60, settings: settings) {
            NotchSessionGroupQuotas(quota: quota, now: now).scaleEffect(2.5).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // The Map's group alone, unfolded, from the fixtures with a central orchestrator and with bypass and OKs.
        for (name, file) in [("mapa-central", "estado-f2"), ("mapa-bypass", "estado-oks-bypass")] {
            let card = card(file)
            PageRender.expect(card != nil, "sessions: \(file) composes a card")
            guard let card else { continue }
            PageRender.render(name, height: 260, settings: settings) {
                NotchMapaGroupView(tarjeta: card, sesion: nil, collapsed: false, now: now, text: text, toggle: {},
                                   abrirSesion: { _ in }, abrirMapa: { _ in })
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        // The voice hint at the list's foot, with the voice on and never used. The registration is the process's,
        // so the voice goes back off for the pages after this one.
        let voz = PageRender.settings([DefaultsKey.notchAssistantVoice: true])
        PageRender.render("pista-voz", height: 70, settings: voz) {
            NotchVoiceHintFooter(text: text, now: now).frame(maxHeight: .infinity, alignment: .top)
        }
        _ = PageRender.settings([DefaultsKey.notchAssistantVoice: false])
    }

    struct Page: View {
        let sessions: [ClaudeSession]
        let tarjeta: MapaTarjeta?
        let text: NotchClaudeSessionStrings
        var unfolded = false

        /// Tall enough for every row: the Map, two group headers, ten rows and «Olvidadas».
        var height: CGFloat { unfolded ? 1000 : 740 }

        private func row(_ session: ClaudeSession, inProject: Bool = false, atenuada: Bool = false) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                NotchClaudeSessionRow(session: session, name: session.name, now: SessionsPageRender.now, text: text,
                                      inProject: inProject, atenuada: atenuada, open: {})
                NotchTeamRows(session: session, text: text, open: {})
            }
        }

        var body: some View {
            let filas = MapaTarjeta.sesionesDebajo(sessions, orquestador: tarjeta?.orquestador?.id)
            let reparto = SesionesOlvidadas.separar(filas, ahora: SessionsPageRender.now)
            let groups = NotchSessionGroups.groups(reparto.resto, by: .agent)
            VStack(spacing: FilaSesion.entreGrupos) {
                if let tarjeta {
                    NotchMapaGroupView(tarjeta: tarjeta, sesion: tarjeta.sesionDelOrquestador(sessions), collapsed: !unfolded,
                                       now: SessionsPageRender.now, text: text, toggle: {}, abrirSesion: { _ in },
                                       abrirMapa: { _ in })
                }
                LazyVStack(alignment: .leading, spacing: FilaSesion.entreGrupos) {
                    ForEach(groups) { group in
                        // As the list's `grouped`: the project most rows share goes once in the header.
                        let comun = FilaSesion.proyectoComun(group.sessions.map(\.project))
                        VStack(spacing: FilaSesion.bajoCabecera) {
                            NotchSessionGroupHeader(group: group, collapsed: false, text: text, toggle: {}, inline: {
                                if let comun { NotchClaudeProjectTag(project: comun, size: FilaSesion.marca) }
                            }, accessory: { EmptyView() }, actions: { EmptyView() })
                            VStack(spacing: FilaSesion.entreFilas) {
                                ForEach(group.sessions) { session in row(session, inProject: session.project == comun) }
                            }
                        }
                    }
                }
                if !reparto.olvidadas.isEmpty {
                    NotchOlvidadasGroupView(sesiones: reparto.olvidadas, collapsed: !unfolded, text: text, toggle: {},
                                            fila: { row($0, atenuada: true) })
                }
            }
            .padding(.bottom, 4)
            .frame(maxHeight: .infinity, alignment: .top)
            .clipped()
            .notchBand(leading: {
                HStack(spacing: 6) {
                    NotchSessionGroupingSwitch(text: text)
                    NotchRecentToggle(text: text)
                }
            }, trailing: { NotchNewSessionButton(text: text) })
        }
    }
}
