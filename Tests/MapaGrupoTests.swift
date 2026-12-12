// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

enum MapaGrupoTests {
    static func run(_ suite: TestSuite) {
        let ahora = Date(timeIntervalSince1970: 1_797_000_000)

        suite.run("mapa: grupo delegadas") {
            let casos: [(fichero: String, enMarcha: Int, mas: Int, cuenta: Int)] = [
                ("estado-f2.json", 3, 1, 4),
                ("estado-orquestador-6codex.json", 6, 4, 6),
                ("estado-oks-bypass.json", 3, 1, 4)
            ]
            for caso in casos {
                guard let estado = cargar(caso.fichero),
                      let tarjeta = MapaTarjeta.componer(estado, ahora: ahora) else {
                    suite.expect(false, "\(caso.fichero): estado o tarjeta nil")
                    return
                }
                suite.expect(tarjeta.delegadas.count == 2,
                             "\(caso.fichero): esperaba 2 delegadas visibles, hay \(tarjeta.delegadas.count)")
                suite.expect(tarjeta.delegadasEnMarcha == caso.enMarcha,
                             "\(caso.fichero): esperaba \(caso.enMarcha) en marcha, hay \(tarjeta.delegadasEnMarcha)")
                suite.expect(tarjeta.delegadasMas == caso.mas,
                             "\(caso.fichero): esperaba \(caso.mas) ocultas, hay \(tarjeta.delegadasMas)")
                suite.expect(tarjeta.lineaMas == "\(caso.mas) más",
                             "\(caso.fichero): esperaba «\(caso.mas) más», hay \(String(describing: tarjeta.lineaMas))")
                suite.expect(tarjeta.cuenta == caso.cuenta,
                             "\(caso.fichero): esperaba cuenta \(caso.cuenta), hay \(tarjeta.cuenta)")

                if caso.fichero == "estado-f2.json" {
                    guard let biel = tarjeta.delegadas.first(where: { $0.id == "fx-codex-biel" }) else {
                        suite.expect(false, "f2: falta fx-codex-biel entre \(tarjeta.delegadas.map(\.id))")
                        return
                    }
                    suite.expect(biel.alias == "Biel",
                                 "alias de fx-codex-biel: esperaba Biel, hay \(String(describing: biel.alias))")
                    suite.expect(biel.nombre == "Rutas del catálogo ficticio",
                                 "título de fx-codex-biel: esperaba Rutas del catálogo ficticio, hay \(biel.nombre)")
                    guard let lider = estado.nodos.first(where: { $0.id == "fx-central-aina" }),
                          let webs = estado.nodos.first(where: { $0.id == "fx-area-webs" }),
                          let nodoBiel = estado.nodos.first(where: { $0.id == biel.id }) else {
                        suite.expect(false, "f2: faltan nodos para dos delegadas entre \(estado.nodos.map(\.id))")
                        return
                    }
                    let dos = [lider, webs, nodoBiel]
                    for conOK in [false, true] {
                        let nodos = dos + (conOK ? [MapaNodo(id: "ok-grupo", tipo: "ok_commit")] : [])
                        guard let exactas = MapaTarjeta.componer(MapaEstado(nodos: nodos), ahora: ahora) else {
                            suite.expect(false, "dos delegadas con OK=\(conOK): tarjeta nil")
                            return
                        }
                        suite.expect(exactas.delegadas.map(\.id) == ["fx-area-webs", "fx-codex-biel"],
                                     "dos delegadas con OK=\(conOK): ids visibles incorrectos, hay \(exactas.delegadas.map(\.id))")
                        suite.expect(exactas.delegadasEnMarcha == 2 && exactas.delegadasMas == 0,
                                     "dos delegadas con OK=\(conOK): esperaba 2 en marcha y 0 ocultas, hay \(exactas.delegadasEnMarcha) y \(exactas.delegadasMas)")
                        suite.expect(exactas.lineaMas == nil,
                                     "dos delegadas con OK=\(conOK): esperaba línea más nil, hay \(String(describing: exactas.lineaMas))")
                        suite.expect(exactas.oks == (conOK ? 1 : 0),
                                     "dos delegadas con OK=\(conOK): recuento de OK incorrecto, hay \(exactas.oks)")
                    }
                } else if caso.fichero == "estado-orquestador-6codex.json" {
                    suite.expect(tarjeta.orquestador == nil,
                                 "6codex: esperaba orquestador nil, hay \(String(describing: tarjeta.orquestador))")
                } else {
                    guard let cruz = estado.nodos.first(where: { $0.id == "fx-orq-cruz" }) else {
                        suite.expect(false, "bypass: falta fx-orq-cruz entre \(estado.nodos.map(\.id))")
                        return
                    }
                    suite.expect(cruz.alias == nil,
                                 "nombre \(String(describing: cruz.nombre)): esperaba alias nil por parecer id, hay \(String(describing: cruz.alias))")
                }
            }
        }

        suite.run("mapa: grupo companeras") {
            let codex = MapaNodo(id: "delegada-codex", tipo: "codex", nombre: "Biel", titulo: "Revisar rutas",
                                 estado: "trabajando", padre: "lider")
            var claude = MapaNodo(id: "delegada-claude", nombre: "cc-prueba", titulo: "Revisar textos",
                                  estado: "sin_avance", padre: "lider")
            guard let tarjeta = MapaTarjeta.componer(MapaEstado(nodos: [codex, claude]), ahora: ahora) else {
                suite.expect(false, "compañeras: tarjeta de Codex y Claude nil")
                return
            }
            suite.expect(tarjeta.delegadas.map(\.alias) == ["Biel", nil],
                         "alias de delegadas: esperaba Biel y nil, hay \(tarjeta.delegadas.map(\.alias))")
            suite.expect(tarjeta.delegadas.map(\.sinAvance) == [false, true],
                         "delegadas sin avance: esperaba solo la de Claude, hay \(tarjeta.delegadas.map(\.sinAvance))")
            let companeras = tarjeta.companeras
            suite.expect(companeras.map(\.name) == ["Biel", "Revisar textos"],
                         "nombres de compañeras: esperaba alias y título, hay \(companeras.map(\.name))")
            suite.expect(companeras.map(\.agentType) == ["codex", "claude"],
                         "agentes de compañeras: esperaba codex y claude, hay \(companeras.map(\.agentType))")
            suite.expect(companeras.map(\.color) == ["blue", "orange"],
                         "colores de compañeras: esperaba blue y orange, hay \(companeras.map(\.color))")
            suite.expect(companeras.map(\.state) == [.working, .idle],
                         "estados de compañeras: esperaba trabajando y en reposo, hay \(companeras.map(\.state))")
            suite.expect(companeras.map(\.task) == ["Revisar rutas", nil],
                         "tareas de compañeras: esperaba título solo con alias, hay \(companeras.map(\.task))")
            suite.expect(companeras.map(\.since) == [MapaTarjeta.desde, MapaTarjeta.desde],
                         "fechas de compañeras: esperaba \(MapaTarjeta.desde) en ambas, hay \(companeras.map(\.since))")

            claude.nombre = "Biel"
            guard let repetidas = MapaTarjeta.componer(MapaEstado(nodos: [codex, claude]), ahora: ahora) else {
                suite.expect(false, "alias repetidos: tarjeta nil")
                return
            }
            let nombres = repetidas.companeras.map(\.name)
            suite.expect(repetidas.delegadas.map(\.alias) == ["Biel", "Biel"],
                         "alias repetidos: esperaba dos Biel, hay \(repetidas.delegadas.map(\.alias))")
            suite.expect(nombres.count == 2 && Set(nombres).count == 2,
                         "alias repetidos: esperaba 2 nombres distintos, hay \(nombres)")
        }

        suite.run("mapa: grupo orquestador") {
            guard let estado = cargar("estado-f2.json"),
                  let tarjeta = MapaTarjeta.componer(estado, ahora: ahora) else {
                suite.expect(false, "equipo del orquestador: estado f2 o tarjeta nil")
                return
            }
            let original = sesion(ahora: ahora)
            let sinEquipo = MapaTarjeta.conDelegadas(original, tarjeta)
            guard let equipoNuevo = sinEquipo.team else {
                suite.expect(false, "sesión sin equipo: conDelegadas devolvió equipo nil")
                return
            }
            suite.expect(equipoNuevo.members.count == tarjeta.delegadas.count,
                         "equipo nuevo: esperaba \(tarjeta.delegadas.count) miembros, hay \(equipoNuevo.members.count)")
            suite.expect(equipoNuevo.members == tarjeta.companeras,
                         "equipo nuevo: compañeras incorrectas, hay \(equipoNuevo.members)")
            suite.expect(equipoNuevo.name == MapaTarjeta.claveGrupo,
                         "equipo nuevo: esperaba \(MapaTarjeta.claveGrupo), hay \(equipoNuevo.name)")
            suite.expect(original.team == nil,
                         "sesión original: esperaba equipo nil tras copiar, hay \(String(describing: original.team))")

            let propia = ClaudeTeammate(name: "Cora", agentType: "claude", color: "orange", pane: nil,
                                       state: .working, since: ahora, task: "Revisar el equipo", asks: nil,
                                       activity: nil, requestID: nil)
            var conEquipo = original
            conEquipo.team = ClaudeTeam(name: "Equipo propio", members: [propia])
            guard let equipoMixto = MapaTarjeta.conDelegadas(conEquipo, tarjeta).team else {
                suite.expect(false, "sesión con equipo propio: conDelegadas devolvió equipo nil")
                return
            }
            suite.expect(equipoMixto.name == "Equipo propio",
                         "equipo mixto: esperaba Equipo propio, hay \(equipoMixto.name)")
            suite.expect(equipoMixto.members == [propia] + tarjeta.companeras,
                         "equipo mixto: esperaba miembro propio primero y después delegadas, hay \(equipoMixto.members)")

            var nodo = MapaNodo(id: "lider-codex", tipo: "codex", titulo: "Coordinar rutas", estado: "trabajando",
                                nivel: "central", modoPermisos: "bypassPermissions", desdeS: 120)
            guard let lider = MapaTarjeta.componer(MapaEstado(nodos: [nodo]), ahora: ahora)?.orquestador,
                  let desde = lider.desde else {
                suite.expect(false, "orquestador con desdeS=120: orquestador o desde nil")
                return
            }
            let esperada = ahora.addingTimeInterval(-120)
            suite.expect(abs(desde.timeIntervalSince(esperada)) <= 0.5,
                         "desde del orquestador: esperaba \(esperada) con tolerancia 0,5 s, hay \(desde)")
            let fila = MapaTarjeta.filaRespaldo(lider, ahora: ahora)
            suite.expect(fila.id == lider.id && fila.name == lider.nombre,
                         "fila de respaldo: esperaba \(lider.id) y \(lider.nombre), hay \(fila.id) y \(fila.name)")
            suite.expect(fila.provider == .codex,
                         "fila de respaldo Codex: esperaba codex, hay \(fila.provider)")
            suite.expect(fila.autoMode == lider.enBypass && fila.autoMode,
                         "fila de respaldo en bypass: esperaba autoMode true, hay \(fila.autoMode), bypass=\(lider.enBypass)")
            suite.expect(fila.phase == .generating,
                         "fila de respaldo trabajando: esperaba generating, hay \(fila.phase)")
            suite.expect(abs(fila.phaseSince.timeIntervalSince(desde)) <= 0.5,
                         "fase de respaldo: esperaba desde \(desde) con tolerancia 0,5 s, hay \(fila.phaseSince)")

            nodo.desdeS = 123
            guard let siguiente = MapaTarjeta.componer(MapaEstado(nodos: [nodo]),
                                                       ahora: ahora.addingTimeInterval(3))?.orquestador?.desde else {
                suite.expect(false, "segunda lectura con desdeS=123: desde nil")
                return
            }
            suite.expect(abs(siguiente.timeIntervalSince(desde)) <= 0.5,
                         "dos lecturas a 3 s: esperaba desde estable \(desde), hay \(siguiente)")
            var sinFecha = lider
            sinFecha.codex = false
            sinFecha.enBypass = false
            sinFecha.desde = nil
            let respaldoClaude = MapaTarjeta.filaRespaldo(sinFecha, ahora: ahora)
            suite.expect(respaldoClaude.provider == .claude && !respaldoClaude.autoMode,
                         "respaldo Claude sin bypass: proveedor=\(respaldoClaude.provider), autoMode=\(respaldoClaude.autoMode)")
            suite.expect(abs(respaldoClaude.phaseSince.timeIntervalSince(ahora)) <= 0.5,
                         "respaldo sin desde: esperaba ahora \(ahora), hay \(respaldoClaude.phaseSince)")

            let fases: [(estado: String?, esperada: ClaudeSessionPhase)] = [
                ("trabajando", .generating), ("sin_avance", .generating), ("te_necesita", .waitingInput),
                ("lista", .finished), ("fallida", .finished), ("parada", .idle), ("desconectada", .idle), (nil, .idle)
            ]
            for caso in fases {
                let fase = MapaTarjeta.fase(caso.estado)
                suite.expect(fase == caso.esperada,
                             "fase de \(String(describing: caso.estado)): esperaba \(caso.esperada), hay \(fase)")
            }
            let datos = Data(#"{"id":"lider-json","desde_s":90}"#.utf8)
            guard let decodificado = try? JSONDecoder().decode(MapaNodo.self, from: datos) else {
                suite.expect(false, "JSON con desde_s=90: nodo decodificado nil")
                return
            }
            suite.expect(decodificado.desdeS == 90,
                         "desde_s del JSON: esperaba 90, hay \(String(describing: decodificado.desdeS))")
        }

        suite.run("mapa: grupo cabecera") {
            suite.expect(MapaTarjeta.claveGrupo == "mapa:agentes",
                         "clave de plegado: esperaba mapa:agentes, hay \(MapaTarjeta.claveGrupo)")
            suite.expect(MapaTarjeta.avisoBypassCorto == "orquestador en bypass",
                         "aviso corto: esperaba orquestador en bypass, hay \(MapaTarjeta.avisoBypassCorto)")
            guard let estado = cargar("estado-oks-bypass.json"),
                  let lider = estado.nodos.first(where: { $0.id == "fx-orq-cruz" }),
                  let delegada = estado.nodos.first(where: { $0.id == "fx-codex-pau" }),
                  let commit = estado.nodos.first(where: { $0.id == "ok-20261211100500-c3d4" }),
                  let permiso = estado.nodos.first(where: { $0.id == "okp-20261211101000-e5f6" }),
                  let tarjeta = MapaTarjeta.componer(MapaEstado(nodos: [lider, delegada, commit, permiso]), ahora: ahora) else {
                suite.expect(false, "cabecera: fixture, nodos seleccionados o tarjeta nil")
                return
            }
            suite.expect(tarjeta.oksCommit == 1 && tarjeta.oksPermiso == 1 && tarjeta.oks == 2,
                         "OK de cabecera: esperaba 1 commit, 1 permiso y 2 totales, hay \(tarjeta.oksCommit), \(tarjeta.oksPermiso) y \(tarjeta.oks)")
            suite.expect(tarjeta.cuenta == 2,
                         "cuenta de cabecera con orquestador, delegada y OK: esperaba 2, hay \(tarjeta.cuenta)")
            let plegados = NotchSessionGroups.toggled([], key: MapaTarjeta.claveGrupo)
            suite.expect(plegados == [MapaTarjeta.claveGrupo],
                         "plegar Mapa: esperaba solo \(MapaTarjeta.claveGrupo), hay \(plegados)")
            let desplegados = NotchSessionGroups.toggled(plegados, key: MapaTarjeta.claveGrupo)
            suite.expect(desplegados.isEmpty,
                         "desplegar Mapa: esperaba lista vacía, hay \(desplegados)")
        }
        suite.run("mapa: pliegue") { pliegue(suite, ahora: ahora) }
        suite.run("mapa: caras y bypass") { carasYBypass(suite, ahora: ahora) }
        suite.run("mapa: grupo te espera") {
            // La cabecera del Mapa lleva la mano (y plegada, el ámbar) si el orquestador te espera, como los demás grupos.
            guard let estado = cargar("estado-oks-bypass.json"),
                  let tarjeta = MapaTarjeta.componer(estado, ahora: ahora) else {
                suite.expect(false, "te espera: fixture o tarjeta nil")
                return
            }
            var lider = sesion(ahora: ahora)
            for (fase, esperado) in [(ClaudeSessionPhase.waitingPermission, 1), (.waitingInput, 1), (.generating, 0),
                                     (.finished, 0), (.idle, 0)] {
                lider.phase = fase
                let grupo = tarjeta.grupo(lider)
                suite.expect(grupo.waiting == esperado,
                             "\(fase): esperaba \(esperado) esperando en la cabecera, hay \(grupo.waiting)")
                suite.expect(grupo.key == MapaTarjeta.claveGrupo && grupo.title == MapaTarjeta.titulo
                             && grupo.sessions.first?.id == lider.id,
                             "\(fase): el grupo del Mapa conserva clave, título y, primero, la fila del orquestador")
            }
            // Texto: la vista no entra en el binario de tests.
            let vista = (try? String(contentsOfFile: "Sources/Openbar/UI/Notch/NotchMapaGroupView.swift",
                                     encoding: .utf8)) ?? ""
            suite.expect(vista.contains("let grupo = tarjeta.grupo(lider)") && !vista.contains("waiting: 0"),
                         "la cabecera del Mapa debe salir de MapaTarjeta.grupo, no de un grupo sin esperas")
        }
    }

    /// Plegado, la cabecera enseña al orquestador y a sus delegadas (máx. 2 del raíl + «+N»); el bypass sale una vez.
    static func carasYBypass(_ suite: TestSuite, ahora: Date) {
        guard let estado = cargar("estado-orquestador-6codex.json"),
              let tarjeta = MapaTarjeta.componer(estado, ahora: ahora) else {
            return suite.expect(false, "caras: fixture o tarjeta nil")
        }
        let lider = sesion(ahora: ahora)
        let grupo = tarjeta.grupo(lider)
        suite.expect(grupo.sessions.count == 1 + tarjeta.delegadas.count,
                     "caras: el orquestador y sus \(tarjeta.delegadas.count) delegadas del raíl, hay \(grupo.sessions.count)")
        suite.expect(grupo.sessions.dropFirst().map(\.provider) == tarjeta.delegadas.map { $0.agente == "Codex" ? .codex : .claude },
                     "caras: cada delegada con la marca de su agente")
        suite.expect(grupo.sessions.count + tarjeta.delegadasMas == 1 + tarjeta.delegadasEnMarcha,
                     "caras: las que no caben suman a «+N» (\(tarjeta.delegadasMas))")
        suite.expect(grupo.waiting == 0, "caras: una delegada no pone la mano")
        let parada = MapaTarjeta.cara(MapaTarjeta.Delegada(id: "x", nombre: "X", agente: "Claude", sinAvance: true))
        suite.expect(parada.phase == .idle && !parada.phase.isWaiting, "caras: una delegada sin avance va en gris")
        let vista = (try? String(contentsOfFile: "Sources/Openbar/UI/Notch/NotchMapaGroupView.swift", encoding: .utf8)) ?? ""
        suite.expect(vista.contains("extraFaces: tarjeta.delegadasMas"), "caras: la cabecera suma las que no caben")

        guard let conOrquestador = cargar("estado-oks-bypass.json").flatMap({ MapaTarjeta.componer($0, ahora: ahora) }),
              conOrquestador.orquestador != nil else {
            return suite.expect(false, "bypass: fixture sin orquestador")
        }
        var conAuto = lider
        conAuto.autoMode = true
        var enBypass = conOrquestador
        enBypass.orquestador?.enBypass = true
        suite.expect(!enBypass.filaDelOrquestador(conAuto).autoMode, "bypass: con el aviso en la cabecera, la fila no dice «auto»")
        var sinBypass = conOrquestador
        sinBypass.orquestador?.enBypass = false
        suite.expect(sinBypass.filaDelOrquestador(conAuto).autoMode, "bypass: sin aviso, la fila conserva su «auto»")
        suite.expect(vista.contains("session: tarjeta.filaDelOrquestador(lider)"), "bypass: la fila sale de filaDelOrquestador")
    }

    /// Plegado por defecto, abierto solo mientras el orquestador te espera; lo elegido a mano dura hasta el flanco.
    static func pliegue(_ suite: TestSuite, ahora: Date) {
        var p = MapaPliegue()
        suite.expect(p.plegado(abiertoFuera: false), "por defecto, plegado")
        p.espera(true)
        suite.expect(!p.plegado(abiertoFuera: false), "el orquestador empieza a esperar: se abre")
        p.espera(true)
        suite.expect(!p.plegado(abiertoFuera: false), "sigue esperando: sigue abierto")
        p.espera(false)
        suite.expect(p.plegado(abiertoFuera: false), "deja de esperar: vuelve a plegarse")

        // A mano fuera de una espera: se recuerda (lo guarda la lista) y la espera no lo pisa al terminar.
        var abierto = p.pulsar(abiertoFuera: false)
        suite.expect(abierto && !p.plegado(abiertoFuera: abierto), "Alex lo abre sin espera: queda abierto")
        p.espera(false)
        suite.expect(!p.plegado(abiertoFuera: abierto), "una lectura sin flanco no lo cierra")
        p.espera(true)
        p.espera(false)
        suite.expect(!p.plegado(abiertoFuera: abierto), "tras una espera vuelve a lo que Alex tenía: abierto")
        abierto = p.pulsar(abiertoFuera: abierto)
        suite.expect(!abierto && p.plegado(abiertoFuera: abierto), "Alex lo pliega: plegado")

        // A mano durante una espera: se respeta hasta que termina, y la siguiente lo vuelve a abrir.
        p.espera(true)
        let fuera = p.pulsar(abiertoFuera: abierto)
        suite.expect(fuera == abierto && p.plegado(abiertoFuera: fuera),
                     "Alex lo pliega mientras espera: plegado, sin tocar lo de fuera")
        p.espera(true)
        suite.expect(p.plegado(abiertoFuera: fuera), "lecturas de la misma espera respetan su elección")
        p.espera(false)
        suite.expect(p.plegado(abiertoFuera: fuera), "termina la espera: lo que tenía fuera (plegado)")
        p.espera(true)
        suite.expect(!p.plegado(abiertoFuera: fuera), "la siguiente espera lo abre otra vez")
        _ = p.pulsar(abiertoFuera: fuera)
        _ = p.pulsar(abiertoFuera: fuera)
        suite.expect(!p.plegado(abiertoFuera: fuera), "plegar y abrir en la espera: abierto")
        p.espera(false)
        suite.expect(p.plegado(abiertoFuera: fuera), "y al terminar, plegado")
        suite.expect(MapaPliegue.claveAbierto != MapaTarjeta.claveGrupo,
                     "clave nueva: un «plegado» guardado antes no lo deja abierto")

        // La condición de espera es la de la mano de la cabecera.
        guard let estado = cargar("estado-oks-bypass.json"), let tarjeta = MapaTarjeta.componer(estado, ahora: ahora),
              let id = tarjeta.orquestador?.id else {
            suite.expect(false, "pliegue: fixture, tarjeta u orquestador nil")
            return
        }
        var lider = ClaudeSession(id: id, pid: 1, cwd: "/p", project: "p", name: "Coordinar", host: .unknown,
                              phase: .generating, phaseSince: ahora, timeline: [], subagents: [], tokens: AgentTokens(),
                              cost: 0, hooked: false)
        for (fase, espera) in [(ClaudeSessionPhase.waitingPermission, true), (.waitingInput, true), (.generating, false),
                               (.finished, false), (.idle, false)] {
            lider.phase = fase
            suite.expect(tarjeta.orquestadorEspera([lider], ahora: ahora) == espera
                         && espera == (tarjeta.grupo(lider).waiting > 0),
                         "\(fase): la espera del pliegue es la de la cabecera")
        }
        let respaldo = MapaTarjeta.filaRespaldo(tarjeta.orquestador!, ahora: ahora)
        suite.expect(tarjeta.orquestadorEspera([], ahora: ahora) == respaldo.phase.isWaiting,
                     "sin sesión listada, la fila de respaldo del Mapa decide")
        suite.expect(MapaTarjeta.componer(MapaEstado(nodos: [MapaNodo(id: "k", tipo: "ok_commit")]), ahora: ahora)?
                        .orquestadorEspera([], ahora: ahora) == false, "sin orquestador no hay espera")
    }

    // MapaTests.cargar es privado; mantenemos su ruta relativa al binario de tests.
    private static func cargar(_ fichero: String) -> MapaEstado? {
        guard let datos = try? Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/mapa/\(fichero)")) else { return nil }
        return MapaEstado.decodificar(datos)
    }

    private static func sesion(ahora: Date) -> ClaudeSession {
        ClaudeSession(id: "lider", pid: 1, cwd: "/p", project: "p", name: "Coordinar", host: .unknown,
                      phase: .generating, phaseSince: ahora, timeline: [], subagents: [], tokens: AgentTokens(),
                      cost: 0, hooked: false)
    }
}

enum NotchSessionGroupQuotaTests {
    static func run(_ suite: TestSuite) {
        suite.run("session limits group header wiring") {
            // Texto, como el «cableado» del Mapa: la lista de Sesiones no entra en el binario de tests.
            guard let fuente = try? String(contentsOfFile: "Sources/Openbar/UI/Notch/NotchClaudeSessionsView.swift",
                                           encoding: .utf8) else {
                suite.expect(false, "no se pudo leer el fuente de NotchClaudeSessionsView")
                return
            }
            suite.expect(fuente.contains("NotchSessionGroupQuotas(quota:"),
                         "las cabeceras de grupo deben pintar las cuotas")
            suite.expect(fuente.contains("NotchSessionLimitsSupport.groupQuota("),
                         "las cuotas de la cabecera deben salir de groupQuota")
            suite.expect(fuente.contains("usage.pageDidAppear()") && fuente.contains("usage.pageDidDisappear()"),
                         "con Sesiones a la vista las cuotas deben leerse como con la página de IA")
        }
        suite.run("session limits group header") {
            let now = Date(timeIntervalSince1970: 1_797_000_000)
            let sessionReset = Date(timeIntervalSince1970: 1_797_003_600)
            let weeklyReset = Date(timeIntervalSince1970: 1_797_172_800)
            let claudeSession = AgentLimitWindow(id: "claude.session", kind: .session, minutes: 300, scope: nil,
                                                 usedPercent: 38, resetsAt: sessionReset)
            let claudeWeekly = AgentLimitWindow(id: "claude.weekly", kind: .weekly, minutes: 10_080, scope: nil,
                                                usedPercent: 71, resetsAt: weeklyReset)
            let codexSession = AgentLimitWindow(id: "codex.session", kind: .session, minutes: 300, scope: nil,
                                                usedPercent: 12, resetsAt: sessionReset)
            let codexWeekly = AgentLimitWindow(id: "codex.weekly", kind: .weekly, minutes: 10_080, scope: nil,
                                               usedPercent: 34, resetsAt: weeklyReset)
            var snapshot = AgentUsageSnapshot()
            snapshot.limits[.claude] = AgentLimits(provider: .claude, windows: [claudeSession, claudeWeekly],
                                                   observedAt: now, source: .account)
            snapshot.limits[.codex] = AgentLimits(provider: .codex, windows: [codexSession, codexWeekly],
                                                  observedAt: now, source: .sessionLog)
            guard let claude = NotchSessionLimitsSupport.groupQuota(.claude, grouping: .agent, agentsOn: true,
                                                                    snapshot: snapshot, codexResets: 2, now: now),
                  let codex = NotchSessionLimitsSupport.groupQuota(.codex, grouping: .agent, agentsOn: true,
                                                                   snapshot: snapshot, codexResets: 2, now: now) else {
                suite.expect(false, "cuotas por agente con límites leídos: cuota de Claude o Codex nil")
                return
            }
            suite.expect(claude.provider == .claude && claude.session == claudeSession && claude.weekly == claudeWeekly,
                         "cuota Claude: esperaba ventanas 38 % y 71 % con sus reinicios, hay \(claude)")
            suite.expect(claude.resets == nil,
                         "reinicios de Claude con 2 de Codex: esperaba nil, hay \(String(describing: claude.resets))")
            suite.expect(codex.provider == .codex && codex.session == codexSession && codex.weekly == codexWeekly,
                         "cuota Codex: esperaba ventanas 12 % y 34 % con sus reinicios, hay \(codex)")
            suite.expect(codex.resets == 2,
                         "reinicios de Codex: esperaba 2, hay \(String(describing: codex.resets))")
            let casosReinicios: [Int?] = [0, -1, nil]
            for reinicios in casosReinicios {
                guard let cuota = NotchSessionLimitsSupport.groupQuota(.codex, grouping: .agent, agentsOn: true,
                                                                       snapshot: snapshot, codexResets: reinicios, now: now) else {
                    suite.expect(false, "Codex con reinicios \(String(describing: reinicios)): cuota nil pese a tener ventanas")
                    return
                }
                suite.expect(cuota.resets == nil,
                             "Codex con reinicios \(String(describing: reinicios)): esperaba reinicios nil, hay \(String(describing: cuota.resets))")
            }

            var sinVentanas = AgentUsageSnapshot()
            sinVentanas.limits[.claude] = AgentLimits(provider: .claude, windows: [], observedAt: now, source: .account)
            var otroProveedor = snapshot
            otroProveedor.limits[.opencode] = AgentLimits(provider: .opencode, windows: [codexSession],
                                                         observedAt: now, source: .sessionLog)
            let casosNil: [(nombre: String, proveedor: ClaudeSessionProvider?, agrupacion: NotchSessionGrouping,
                            ia: Bool, lectura: AgentUsageSnapshot)] = [
                ("agrupación por proyecto", .claude, .project, true, snapshot),
                ("sin agrupación", .claude, .none, true, snapshot),
                ("IA apagada", .claude, .agent, false, snapshot),
                ("sin límites leídos", .claude, .agent, true, AgentUsageSnapshot()),
                ("sin ventanas", .claude, .agent, true, sinVentanas),
                ("sin proveedor", nil, .agent, true, snapshot),
                ("Gemini sin agente de cuotas", .gemini, .agent, true, snapshot),
                ("OpenCode con límites leídos", .opencode, .agent, true, otroProveedor)
            ]
            for caso in casosNil {
                let cuota = NotchSessionLimitsSupport.groupQuota(caso.proveedor, grouping: caso.agrupacion,
                                                                 agentsOn: caso.ia, snapshot: caso.lectura,
                                                                 codexResets: 2, now: now)
                suite.expect(cuota == nil,
                             "\(caso.nombre): esperaba cuota nil, hay \(String(describing: cuota))")
            }

            let vencida = AgentLimitWindow(id: "claude.vencida", kind: .session, minutes: 300, scope: nil,
                                           usedPercent: 98, resetsAt: Date(timeIntervalSince1970: 1_796_999_999))
            var renovado = snapshot
            renovado.limits[.claude] = AgentLimits(provider: .claude, windows: [vencida], observedAt: now, source: .account)
            guard let cuotaRenovada = NotchSessionLimitsSupport.groupQuota(.claude, grouping: .agent, agentsOn: true,
                                                                           snapshot: renovado, codexResets: 2, now: now),
                  let ventanaRenovada = cuotaRenovada.session else {
                suite.expect(false, "ventana vencida: cuota o ventana de sesión nil")
                return
            }
            suite.expect(ventanaRenovada.usedPercent == 0,
                         "ventana renovada: esperaba uso 0 %, hay \(ventanaRenovada.usedPercent) %")

            let opus = AgentLimitWindow(id: "claude.opus", kind: .session, minutes: 300, scope: "opus",
                                        usedPercent: 99, resetsAt: sessionReset)
            var conScope = snapshot
            conScope.limits[.claude] = AgentLimits(provider: .claude, windows: [opus, claudeSession, claudeWeekly],
                                                   observedAt: now, source: .account)
            guard let preferida = NotchSessionLimitsSupport.groupQuota(.claude, grouping: .agent, agentsOn: true,
                                                                       snapshot: conScope, codexResets: 2, now: now),
                  let ventana = preferida.session else {
                suite.expect(false, "scope opus antes del general: cuota o ventana de sesión nil")
                return
            }
            suite.expect(ventana == claudeSession && ventana.scope == nil,
                         "preferencia sin scope: esperaba \(claudeSession.id) al 38 %, hay \(ventana)")
        }
    }
}
