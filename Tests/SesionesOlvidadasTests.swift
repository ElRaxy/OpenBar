// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// «Olvidadas» (VanguardIA fork): las que llevan dos horas o más esperando tu respuesta, apartadas al final.
enum SesionesOlvidadasTests {
    static let ahora = Date(timeIntervalSince1970: 1_797_000_000)
    static let hora: TimeInterval = 3600

    static func run(_ suite: TestSuite) {
        suite.run("olvidadas: umbral") { umbral(suite) }
        suite.run("olvidadas: permisos") { permisos(suite) }
        suite.run("olvidadas: salen solas") { salen(suite) }
        suite.run("olvidadas: orden y agrupaciones") { agrupaciones(suite) }
        suite.run("olvidadas: plegado") { plegado(suite) }
        suite.run("olvidadas: idiomas") { idiomas(suite) }
        suite.run("olvidadas: no cuentan cerrada") { cuentas(suite) }
    }

    /// La isla cerrada y la barra de menús no cuentan las olvidadas como pendientes; un permiso, siempre (12-12).
    static func cuentas(_ suite: TestSuite) {
        var vieja = sesion("q", .waitingInput, hace: 3 * hora)
        vieja.permission = pregunta(hace: 3 * hora)
        var reciente = sesion("r", .waitingInput, hace: 10 * 60)
        reciente.permission = pregunta(hace: 10 * 60)
        var permisoLargo = sesion("p", .waitingPermission, hace: 10 * hora)
        permisoLargo.permission = permiso(hace: 10 * hora)
        let todas = [vieja, reciente, permisoLargo]
        suite.expect(ClaudeSessionCounts(todas).waiting == 3, "sin filtrar contaba las tres")
        let contables = SesionesOlvidadas.contables(todas, ahora: ahora)
        suite.expect(contables.map(\.id) == ["r", "p"], "fuera solo la pregunta de 3 h: \(contables.map(\.id))")
        suite.expect(ClaudeSessionCounts(contables).waiting == 2, "la cerrada cuenta la reciente y el permiso de 10 h")
        let fuente = (try? String(contentsOfFile: "Sources/Openbar/Services/ClaudeSessions/ClaudeSessionService.swift",
                                  encoding: .utf8)) ?? ""
        suite.expect(fuente.components(separatedBy: "ClaudeSessionCounts(SesionesOlvidadas.contables(").count == 3,
                     "las dos cuentas del servicio salen de contables")
    }

    static func sesion(_ id: String, _ fase: ClaudeSessionPhase, hace: TimeInterval, proyecto: String = "web",
                       agente: ClaudeSessionProvider = .claude) -> ClaudeSession {
        var sesion = ClaudeSession(id: id, pid: 7, cwd: "/x/\(proyecto)", project: proyecto, name: id,
                                   host: .terminal(tty: "/dev/ttys001"), phase: fase,
                                   phaseSince: ahora.addingTimeInterval(-hace), turnStarted: nil,
                                   timeline: [], subagents: [], tokens: AgentTokens(), cost: 0, hooked: false)
        sesion.provider = agente
        return sesion
    }

    /// Un turno terminado hace `hace`, esperando que escribas.
    static func terminada(_ id: String, hace: TimeInterval, fase: ClaudeSessionPhase = .idle,
                          proyecto: String = "web", agente: ClaudeSessionProvider = .claude) -> ClaudeSession {
        var sesion = sesion(id, fase, hace: hace, proyecto: proyecto, agente: agente)
        sesion.turnStarted = ahora.addingTimeInterval(-hace - 60)
        sesion.turnEndedAt = ahora.addingTimeInterval(-hace)
        sesion.turnCompleted = true
        return sesion
    }

    static func permiso(hace: TimeInterval) -> ClaudePermission {
        ClaudePermission(requestID: "r", tool: "Bash", summary: "rm -rf build", offersAlways: false,
                         since: ahora.addingTimeInterval(-hace))
    }

    static func pregunta(hace: TimeInterval) -> ClaudePermission {
        ClaudePermission(requestID: "q", tool: ClaudeQuestion.tool, summary: "¿Azul o verde?", offersAlways: false,
                         since: ahora.addingTimeInterval(-hace),
                         questions: [ClaudeQuestion(question: "¿Azul o verde?", options: [.init(label: "Azul")])])
    }

    static func umbral(_ suite: TestSuite) {
        let dosHoras = SesionesOlvidadas.umbral
        suite.expect(dosHoras == 2 * hora, "el umbral es de 2 h")
        suite.expect(SesionesOlvidadas.olvidada(sesion("a", .waitingInput, hace: dosHoras), ahora: ahora),
                     "esperando respuesta justo 2 h: se aparta")
        suite.expect(!SesionesOlvidadas.olvidada(sesion("a", .waitingInput, hace: dosHoras - 1), ahora: ahora),
                     "2 h menos 1 s: todavía no")
        suite.expect(SesionesOlvidadas.olvidada(terminada("t", hace: dosHoras), ahora: ahora)
                     && SesionesOlvidadas.olvidada(terminada("f", hace: 3 * hora, fase: .finished), ahora: ahora),
                     "un turno terminado hace 2 h o más, esperando que escribas, se aparta")
        suite.expect(!SesionesOlvidadas.olvidada(terminada("t", hace: dosHoras - 1), ahora: ahora),
                     "un turno terminado hace 2 h menos 1 s, no")
        // Sin fecha de inicio de la espera no hay espera que contar.
        let nueva = sesion("n", .idle, hace: 30 * hora)
        suite.expect(SesionesOlvidadas.esperaDesde(nueva) == nil && !SesionesOlvidadas.olvidada(nueva, ahora: ahora),
                     "sin inicio de espera (nunca tuvo un turno) no se aparta, lleve lo que lleve abierta")
        var empezada = terminada("e", hace: 5 * hora)
        empezada.turnStarted = ahora.addingTimeInterval(-60)
        suite.expect(!SesionesOlvidadas.olvidada(empezada, ahora: ahora), "un turno empezado después del último fin, no")
        for fase in [ClaudeSessionPhase.generating, .runningTool, .background, .limited] {
            suite.expect(!SesionesOlvidadas.olvidada(sesion("w", fase, hace: 10 * hora), ahora: ahora),
                         "\(fase) de 10 h no espera tu respuesta: no se aparta")
        }
        var conPregunta = sesion("q", .waitingInput, hace: 0)
        conPregunta.permission = pregunta(hace: 3 * hora)
        suite.expect(SesionesOlvidadas.esperaDesde(conPregunta) == ahora.addingTimeInterval(-3 * hora)
                     && SesionesOlvidadas.olvidada(conPregunta, ahora: ahora),
                     "una pregunta cuenta desde que se hizo, como la fila")
    }

    static func permisos(_ suite: TestSuite) {
        suite.expect(!SesionesOlvidadas.olvidada(sesion("p", .waitingPermission, hace: 10 * hora), ahora: ahora),
                     "un permiso de 10 h no se aparta")
        var conPermiso = sesion("p", .waitingPermission, hace: 10 * hora)
        conPermiso.permission = permiso(hace: 10 * hora)
        suite.expect(!SesionesOlvidadas.olvidada(conPermiso, ahora: ahora), "ni con su petición de hace 10 h")
        // Una pregunta delante y un permiso detrás (subagentes, #269): sigue pidiendo permiso.
        var detras = sesion("d", .waitingInput, hace: 10 * hora)
        detras.permission = pregunta(hace: 10 * hora)
        detras.laterAsks = [permiso(hace: 9 * hora)]
        suite.expect(!SesionesOlvidadas.olvidada(detras, ahora: ahora), "un permiso detrás de una pregunta no se aparta")
        let (resto, olvidadas) = SesionesOlvidadas.separar([conPermiso, detras], ahora: ahora)
        suite.expect(olvidadas.isEmpty && resto.map(\.id) == ["p", "d"], "los permisos siguen en la lista, arriba")
    }

    static func salen(_ suite: TestSuite) {
        var vieja = sesion("v", .waitingInput, hace: 5 * hora)
        suite.expect(SesionesOlvidadas.separar([vieja], ahora: ahora).olvidadas.map(\.id) == ["v"], "entra al grupo")
        vieja.phase = .generating
        vieja.phaseSince = ahora
        suite.expect(SesionesOlvidadas.separar([vieja], ahora: ahora).olvidadas.isEmpty, "vuelve a moverse: sale sola")
        vieja.phase = .waitingPermission
        suite.expect(SesionesOlvidadas.separar([vieja], ahora: ahora).olvidadas.isEmpty, "pasa a pedir permiso: sale sola")
        var acabada = terminada("t", hace: 4 * hora)
        acabada.turnStarted = ahora
        acabada.phase = .generating
        suite.expect(!SesionesOlvidadas.olvidada(acabada, ahora: ahora), "le escribes y trabaja: sale sola")
    }

    /// El escenario de los renders: Claude con un permiso de 3 h, una en marcha y dos esperando respuesta (3 h y
    /// 26 h); Codex con una de 5 h.
    static func escenario() -> [ClaudeSession] {
        var permiso3h = sesion("permiso-3h", .waitingPermission, hace: 3 * hora, proyecto: "api")
        permiso3h.permission = permiso(hace: 3 * hora)
        return NotchClaudeSessionsSupport.sorted([
            permiso3h,
            sesion("marcha", .generating, hace: 120, proyecto: "web"),
            sesion("respuesta-3h", .waitingInput, hace: 3 * hora, proyecto: "web"),
            terminada("respuesta-26h", hace: 26 * hora, proyecto: "api"),
            terminada("codex-5h", hace: 5 * hora, proyecto: "web", agente: .codex),
        ])
    }

    static func agrupaciones(_ suite: TestSuite) {
        let lista = escenario()
        let (resto, olvidadas) = SesionesOlvidadas.separar(lista, ahora: ahora)
        suite.expect(olvidadas.map(\.id) == ["respuesta-3h", "codex-5h", "respuesta-26h"],
                     "de la más reciente a la más antigua: \(olvidadas.map(\.id))")
        suite.expect(resto.map(\.id) == lista.map(\.id).filter { !olvidadas.map(\.id).contains($0) },
                     "el resto conserva el orden de la lista")
        suite.expect(resto.map(\.id) == ["permiso-3h", "marcha"], "sin agrupar: arriba el permiso y la que trabaja")

        let porAgente = NotchSessionGroups.groups(resto, by: .agent)
        suite.expect(porAgente.map(\.title) == ["Claude Code"],
                     "por agente: Codex, con solo una olvidada, no deja grupo vacío: \(porAgente.map(\.title))")
        suite.expect(porAgente.first?.sessions.map(\.id) == ["permiso-3h", "marcha"], "por agente: Claude sin sus olvidadas")
        // Antes de apartarlas, la cabecera de Claude contaba la pregunta olvidada como espera urgente.
        suite.expect(NotchSessionGroups.groups(lista, by: .agent).first?.waiting == 2,
                     "sin apartar, Claude contaría 2 esperas")
        suite.expect(porAgente.first?.waiting == 1, "por agente: la mano de Claude cuenta solo el permiso")

        let porProyecto = NotchSessionGroups.groups(resto, by: .project)
        suite.expect(porProyecto.map(\.title) == ["api", "web"]
                     && porProyecto.flatMap { $0.sessions.map(\.id) } == ["permiso-3h", "marcha"],
                     "por proyecto: los grupos sin sus olvidadas: \(porProyecto.map(\.title))")
        suite.expect(porProyecto.map(\.waiting) == [1, 0], "por proyecto: solo el permiso cuenta como espera")

        let grupo = SesionesOlvidadas.grupo(olvidadas, titulo: "Olvidadas")
        suite.expect(grupo.waiting == 0 && grupo.sessions.count == 3 && grupo.key == SesionesOlvidadas.claveGrupo,
                     "el grupo lleva sus 3 filas y ninguna espera urgente (ni mano ni ámbar)")
        suite.expect(!porAgente.map(\.key).contains(grupo.key) && !porProyecto.map(\.key).contains(grupo.key),
                     "su clave no choca con la de ningún agente ni proyecto")
    }

    static func plegado(_ suite: TestSuite) {
        suite.expect(SesionesOlvidadas.plegado([]), "plegado por defecto")
        suite.expect(SesionesOlvidadas.plegado(["agent:claude", "mapa:agentes", SesionesOlvidadas.claveGrupo]),
                     "las demás claves de plegado no lo abren")
        let abierta = NotchSessionGroups.toggled([], key: SesionesOlvidadas.claveAbierta)
        suite.expect(!SesionesOlvidadas.plegado(abierta), "se despliega al pulsar")
        suite.expect(SesionesOlvidadas.plegado(NotchSessionGroups.toggled(abierta, key: SesionesOlvidadas.claveAbierta)),
                     "y se vuelve a plegar")
        // Texto: la vista no entra en el binario de tests.
        let vista = (try? String(contentsOfFile: "Sources/Openbar/UI/Notch/NotchClaudeSessionsView.swift",
                                 encoding: .utf8)) ?? ""
        suite.expect(vista.contains("SesionesOlvidadas.separar(filas") && vista.contains("SesionesOlvidadas.claveAbierta")
                     && vista.contains("atenuada: true"),
                     "la lista aparta las olvidadas, recuerda el pliegue y las pinta atenuadas")
    }

    static func idiomas(_ suite: TestSuite) {
        let ingles = FeatureStrings.notchClaudeSessions(.enUS)
        suite.expect(ingles.forgottenGroup == "Forgotten", "inglés: Forgotten")
        suite.expect(FeatureStrings.notchClaudeSessions(.es).forgottenGroup == "Olvidadas", "castellano: Olvidadas")
        for idioma in AppLanguage.allCases where idioma != .enUS {
            let texto = FeatureStrings.notchClaudeSessions(idioma)
            suite.expect(!texto.forgottenGroup.isEmpty && texto.forgottenGroup != ingles.forgottenGroup
                         && texto.forgottenDetail != ingles.forgottenDetail,
                         "\(idioma.rawValue): «Olvidadas» traducido")
        }
    }
}
