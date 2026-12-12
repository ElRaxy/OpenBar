// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

enum MapaTests {
    static func run(_ suite: TestSuite) {
        suite.run("mapa: decodificar") {
            let fixtures: [(nombre: String, cantidad: Int, ids: [String])] = [
                ("estado-f2.json", 14, [
                    "fx-central-aina", "fx-area-webs", "fx-area-clientes", "fx-hija-abril",
                    "fx-codex-biel", "fx-hija-cora", "fx-hija-ines", "fx-sub-ines-1",
                    "fx-hija-leo", "fx-hija-noa", "fx-hija-dana", "fx-suelta-fina",
                    "fx-suelta-gus", "fx-suelta-hana"
                ]),
                ("estado-orquestador-6codex.json", 14, [
                    "fx-orq-vela", "fx-codex-1", "fx-codex-2", "fx-codex-3", "fx-codex-4",
                    "fx-codex-5", "fx-codex-6", "fx-sub-vela-1", "fx-sub-vela-2",
                    "fx-suelta-rio", "fx-suelta-sol", "fx-suelta-mar", "fx-suelta-lua", "fx-sub-lua-1"
                ]),
                ("estado-oks-bypass.json", 13, [
                    "fx-orq-viejo", "fx-orq-codex", "fx-orq-cruz", "fx-codex-pau", "fx-hija-ona",
                    "fx-codex-max", "fx-codex-lia", "fx-sub-ona-1", "fx-suelta-teo",
                    "ok-20261211100500-c3d4", "okp-20261211101000-e5f6",
                    "ok-20261211090000-0000", "fx-rara"
                ])
            ]
            for fixture in fixtures {
                guard let datos = cargar(fixture.nombre), let estado = MapaEstado.decodificar(datos) else {
                    suite.expect(false, "no se pudo cargar y decodificar \(fixture.nombre)")
                    return
                }
                suite.expect(estado.nodos.count == fixture.cantidad,
                             "\(fixture.nombre) debe tener \(fixture.cantidad) nodos; obtuvo \(estado.nodos.count)")
                suite.expect(estado.nodos.map(\.id) == fixture.ids,
                             "\(fixture.nombre) no conserva los ids en su orden: \(estado.nodos.map(\.id))")
                if fixture.nombre == "estado-oks-bypass.json" {
                    guard let rara = estado.nodos.first(where: { $0.id == "fx-rara" }),
                          let teo = estado.nodos.first(where: { $0.id == "fx-suelta-teo" }),
                          let permiso = estado.nodos.first(where: { $0.id == "okp-20261211101000-e5f6" }) else {
                        suite.expect(false, "faltan fx-rara, fx-suelta-teo o el OK de permiso en el fixture")
                        return
                    }
                    suite.expect(rara.tipo == nil, "fx-rara debe descartar el tipo numérico")
                    suite.expect(rara.nombre == nil, "fx-rara debe descartar el nombre de tipo lista")
                    suite.expect(rara.padre == nil, "fx-rara debe descartar el padre numérico")
                    suite.expect(!rara.hibernada, "fx-rara no debe hibernar con un texto en lugar de true")
                    suite.expect(rara.estado == "trabajando", "fx-rara debe conservar el estado trabajando")
                    suite.expect(rara.etiqueta == "Sesión sin nombre",
                                 "fx-rara debe usar Sesión sin nombre; obtuvo \(rara.etiqueta)")
                    suite.expect(teo.okCommit, "fx-suelta-teo debe reconocer pide.ok_commit")
                    suite.expect(teo.enBypass, "fx-suelta-teo debe reconocer bypassPermissions")
                    suite.expect(permiso.okPermiso, "okp-20261211101000-e5f6 debe reconocer el OK de permiso")
                }
            }
            for texto in ["no es json", #"{"nodos": 3}"#, #"{"otra": []}"#, "[]"] {
                suite.expect(MapaEstado.decodificar(Data(texto.utf8)) == nil,
                             "debe rechazar JSON roto, sin lista de nodos o sin objeto raíz")
            }
            suite.expect(MapaEstado.decodificar(Data(#"{"nodos": []}"#.utf8))?.nodos.count == 0,
                         "una lista de nodos vacía debe decodificar sin nodos")
            let etiquetas: [(nodo: MapaNodo, esperada: String)] = [
                (MapaNodo(id: "x", nombre: "cc-abc", titulo: "  "), "Sesión sin nombre"),
                (MapaNodo(id: "x", nombre: "a1b2c3d4-0000"), "Sesión sin nombre"),
                (MapaNodo(id: "x", nombre: " Ona "), "Ona"),
                (MapaNodo(id: "x", nombre: "Ona", titulo: "Plan"), "Plan")
            ]
            for caso in etiquetas {
                suite.expect(caso.nodo.etiqueta == caso.esperada,
                             "la etiqueta debe ser \(caso.esperada); obtuvo \(caso.nodo.etiqueta)")
            }
        }

        suite.run("mapa: orquestador") {
            let casos: [(fichero: String, id: String?)] = [
                ("estado-f2.json", "fx-central-aina"),
                ("estado-orquestador-6codex.json", nil),
                ("estado-oks-bypass.json", "fx-orq-cruz")
            ]
            for caso in casos {
                guard let datos = cargar(caso.fichero), let estado = MapaEstado.decodificar(datos) else {
                    suite.expect(false, "no se pudo cargar y decodificar \(caso.fichero)")
                    return
                }
                let id = MapaTarjeta.orquestador(estado)?.id
                suite.expect(id == caso.id,
                             "\(caso.fichero) eligió un orquestador incorrecto: \(String(describing: id))")
            }
            let areas = [MapaNodo(id: "a", tipo: "codex", nivel: "area"),
                         MapaNodo(id: "b", tipo: "claude", nivel: "area")]
            suite.expect(MapaTarjeta.orquestador(MapaEstado(nodos: areas))?.id == "b",
                         "sin central, Claude debe ganar a Codex entre las áreas")
            let central = MapaNodo(id: "c", tipo: "codex", nivel: "central")
            suite.expect(MapaTarjeta.orquestador(MapaEstado(nodos: [central] + areas))?.id == "c",
                         "el central Codex debe ganar a las dos áreas")
        }

        suite.run("mapa: delegadas") {
            // Hasta 2 en el raíl del orquestador; el resto, en «N más».
            let casos: [(fichero: String, enMarcha: Int, mas: String?)] = [
                ("estado-f2.json", 3, "1 más"),
                ("estado-orquestador-6codex.json", 6, "4 más"),
                ("estado-oks-bypass.json", 3, "1 más")
            ]
            for caso in casos {
                guard let datos = cargar(caso.fichero), let estado = MapaEstado.decodificar(datos),
                      let tarjeta = MapaTarjeta.componer(estado) else {
                    suite.expect(false, "no se pudo componer la tarjeta de \(caso.fichero)")
                    return
                }
                suite.expect(tarjeta.delegadas.count == MapaTarjeta.maxDelegadas,
                             "\(caso.fichero) debe enseñar 2 delegadas: \(tarjeta.delegadas.map(\.id))")
                suite.expect(tarjeta.delegadasEnMarcha == caso.enMarcha,
                             "\(caso.fichero) cuenta mal las delegadas en marcha: \(tarjeta.delegadasEnMarcha)")
                suite.expect(tarjeta.lineaMas == caso.mas,
                             "\(caso.fichero) tiene un «más» incorrecto: \(String(describing: tarjeta.lineaMas))")
                if caso.fichero == "estado-f2.json" {
                    guard let orquestador = tarjeta.orquestador else {
                        suite.expect(false, "f2 debe tener orquestador en la tarjeta")
                        return
                    }
                    suite.expect(orquestador.nombre == "Reparte el trabajo ficticio de la semana",
                                 "f2 no conserva el nombre del orquestador: \(orquestador.nombre)")
                    suite.expect(orquestador.estadoMapa == "trabajando", "el orquestador de f2 debe estar trabajando")
                    suite.expect(!orquestador.enBypass, "el orquestador de f2 no debe estar en bypass")
                    suite.expect(MapaTarjeta.fase(orquestador.estadoMapa) == .generating,
                                 "el orquestador de f2 debe salir trabajando en su fila")
                } else if caso.fichero == "estado-orquestador-6codex.json" {
                    suite.expect(tarjeta.orquestador == nil, "6codex debe componer una tarjeta sin orquestador")
                }
            }
            // Las que caben se enseñan todas, con OK pendientes o sin ellos.
            let orq = MapaNodo(id: "o", titulo: "Orquestar", estado: "trabajando", nivel: "central")
            let hijas = [MapaNodo(id: "h1", tipo: "codex", titulo: "Uno", estado: "trabajando", padre: "o"),
                         MapaNodo(id: "h2", titulo: "Dos", estado: "sin_avance", padre: "otra")]
            let conOk = MapaTarjeta.componer(MapaEstado(nodos: [orq] + hijas + [MapaNodo(id: "k", tipo: "ok_commit")]))
            suite.expect(conOk?.delegadas.map(\.id) == ["h1", "h2"] && conOk?.lineaMas == nil,
                         "dos delegadas caben aunque haya OK: \(String(describing: conOk?.delegadas))")
            suite.expect(conOk?.delegadas.map(\.agente) == ["Codex", "Claude"]
                            && conOk?.delegadas.map(\.sinAvance) == [false, true],
                         "las delegadas deben decir su agente y si van sin avance")
        }

        suite.run("mapa: sin repetir") {
            func sesion(_ id: String, _ fase: ClaudeSessionPhase) -> ClaudeSession {
                ClaudeSession(id: id, pid: 1, cwd: "/p", project: "p", name: id, host: .unknown, phase: fase,
                              phaseSince: Date(), timeline: [], subagents: [], tokens: AgentTokens(), cost: 0, hooked: false)
            }
            let lista = [sesion("a", .generating), sesion("o", .generating), sesion("b", .idle)]
            suite.expect(MapaTarjeta.sesionesDebajo(lista, orquestador: "o").map(\.id) == ["a", "b"],
                         "el orquestador de la tarjeta no debe repetirse en la lista")
            suite.expect(MapaTarjeta.sesionesDebajo(lista, orquestador: nil).map(\.id) == ["a", "o", "b"],
                         "sin orquestador en la tarjeta la lista sigue entera")
            let espera = [sesion("o", .waitingPermission), sesion("a", .idle)]
            suite.expect(MapaTarjeta.sesionesDebajo(espera, orquestador: "o").map(\.id) == ["o", "a"],
                         "si el orquestador te espera, su fila se queda para contestarle")
        }

        suite.run("mapa: oks") {
            guard let datos = cargar("estado-oks-bypass.json"), let estado = MapaEstado.decodificar(datos),
                  let tarjeta = MapaTarjeta.componer(estado) else {
                suite.expect(false, "no se pudo componer el fixture de OK y bypass")
                return
            }
            suite.expect(tarjeta.oksCommit == 2, "debe haber 2 OK de commit; obtuvo \(tarjeta.oksCommit)")
            suite.expect(tarjeta.oksPermiso == 1, "debe haber 1 OK de permiso; obtuvo \(tarjeta.oksPermiso)")
            suite.expect(tarjeta.lineaOks == "3 OK te esperan: 2 de commit, 1 de permiso",
                         "la línea conjunta de OK es incorrecta: \(String(describing: tarjeta.lineaOks))")
            let casos: [(nodos: [MapaNodo], commit: Int, permiso: Int, linea: String)] = [
                ([MapaNodo(id: "k", tipo: "ok_permiso", estado: "te_necesita")],
                 0, 1, "1 OK de permiso te espera"),
                ([MapaNodo(id: "k1", tipo: "ok_commit"), MapaNodo(id: "k2", tipo: "ok_commit")],
                 2, 0, "2 OK de commit te esperan"),
                ([MapaNodo(id: "k", tipo: "ok_commit")], 1, 0, "1 OK de commit te espera")
            ]
            for caso in casos {
                guard let soloOks = MapaTarjeta.componer(MapaEstado(nodos: caso.nodos)) else {
                    suite.expect(false, "un estado con solo OK pendientes debe producir tarjeta")
                    return
                }
                suite.expect(soloOks.orquestador == nil, "una tarjeta de solo OK no debe tener orquestador")
                suite.expect(soloOks.delegadas.isEmpty, "una tarjeta de solo OK no debe tener delegadas")
                suite.expect(soloOks.oksCommit == caso.commit && soloOks.oksPermiso == caso.permiso,
                             "los recuentos de la tarjeta de solo OK son incorrectos")
                suite.expect(soloOks.lineaOks == caso.linea,
                             "la línea debe ser \(caso.linea); obtuvo \(String(describing: soloOks.lineaOks))")
            }
        }

        suite.run("mapa: bypass") {
            guard let datos = cargar("estado-oks-bypass.json"), let estado = MapaEstado.decodificar(datos),
                  let orquestador = MapaTarjeta.componer(estado)?.orquestador else {
                suite.expect(false, "no se pudo componer el orquestador del fixture de bypass")
                return
            }
            suite.expect(orquestador.nombre == "Coordinar la semana ficticia",
                         "el orquestador en bypass tiene un nombre incorrecto: \(orquestador.nombre)")
            suite.expect(orquestador.estadoMapa == "trabajando", "el orquestador en bypass debe estar trabajando")
            suite.expect(orquestador.enBypass, "el orquestador del fixture debe señalar que está en bypass")
            suite.expect(MapaNodo(id: "x", modoPermisos: "bypassPermissions").enBypass,
                         "bypassPermissions debe activar enBypass")
            suite.expect(!MapaNodo(id: "x", modoPermisos: "default").enBypass,
                         "el modo default no debe activar enBypass")
            suite.expect(!MapaNodo(id: "x").enBypass, "sin modo de permisos no debe activarse enBypass")
            suite.expect(MapaTarjeta.avisoBypass == "En bypass: no le llegan tus mensajes",
                         "el aviso de bypass no conserva su texto exacto")
        }

        suite.run("mapa: vacia") {
            suite.expect(MapaTarjeta.componer(nil) == nil, "sin estado no debe haber tarjeta")
            suite.expect(MapaTarjeta.componer(MapaEstado(nodos: [])) == nil,
                         "sin nodos no debe haber tarjeta")
            let sueltas = MapaEstado(nodos: [
                MapaNodo(id: "s1", tipo: "claude", estado: "lista", nivel: "suelta"),
                MapaNodo(id: "s2", tipo: "codex", estado: "lista", nivel: "suelta"),
                MapaNodo(id: "sub", tipo: "agent", estado: "trabajando", padre: "s1", nivel: "hija")
            ])
            suite.expect(MapaTarjeta.componer(sueltas) == nil,
                         "sesiones sueltas listas y un subagente trabajando no deben producir tarjeta")
        }

        suite.run("mapa: conexion") {
            let a = MapaEstado(nodos: [MapaNodo(id: "A")])
            let b = MapaEstado(nodos: [MapaNodo(id: "B")])
            var conexion = MapaConexion()
            suite.expect(MapaConexion.fallosParaOcultar == 3, "la conexión debe ocultarse tras tres fallos")
            suite.expect(conexion.registrar(.estado(a)) == a, "recibir A debe devolver A")
            suite.expect(conexion.fallos == 0 && conexion.ultimo == a, "recibir A debe guardarlo sin fallos")
            suite.expect(conexion.registrar(.sinRespuesta) == a, "el primer fallo debe conservar A")
            suite.expect(conexion.fallos == 1 && conexion.ultimo == a, "el primer fallo debe contarse y guardar A")
            suite.expect(conexion.registrar(.sinRespuesta) == a, "el segundo fallo debe conservar A")
            suite.expect(conexion.fallos == 2 && conexion.ultimo == a, "el segundo fallo debe contarse y guardar A")
            suite.expect(conexion.registrar(.sinRespuesta) == nil, "el tercer fallo debe ocultar A")
            suite.expect(conexion.fallos == 3 && conexion.ultimo == nil, "el tercer fallo debe borrar el último estado")
            suite.expect(conexion.registrar(.estado(b)) == b, "recibir B tras tres fallos debe devolver B")
            suite.expect(conexion.fallos == 0 && conexion.ultimo == b, "recibir B debe reiniciar los fallos")
            suite.expect(conexion.registrar(.sinToken) == nil, "sin token debe ocultar B al momento")
            suite.expect(conexion.fallos == 0 && conexion.ultimo == nil, "sin token debe borrar B y los fallos")
            suite.expect(conexion.registrar(.estado(b)) == b, "recibir B tras faltar token debe devolver B")
            suite.expect(conexion.registrar(.noAutorizado) == nil, "sin autorización debe ocultar B al momento")
            suite.expect(conexion.fallos == 0 && conexion.ultimo == nil, "sin autorización debe borrar B y los fallos")
            suite.expect(conexion.registrar(.estado(b)) == b, "recibir B tras un rechazo debe devolver B")
            suite.expect(conexion.registrar(.sinRespuesta) == b, "un fallo tras recuperarse debe conservar B")
            suite.expect(conexion.fallos == 1 && conexion.ultimo == b, "la recuperación debe empezar una cuenta nueva")
        }

        suite.run("mapa: lectura") {
            guard let datos = cargar("estado-f2.json"), let estado = MapaEstado.decodificar(datos) else {
                suite.expect(false, "no se pudo cargar y decodificar f2 para las lecturas")
                return
            }
            suite.expect(MapaLectura.de(hayToken: false, codigo: 200, cuerpo: datos) == .sinToken,
                         "sin token debe prevalecer sinToken aunque el cuerpo sea válido")
            for codigo in [401, 403] {
                suite.expect(MapaLectura.de(hayToken: true, codigo: codigo, cuerpo: datos) == .noAutorizado,
                             "HTTP \(codigo) debe indicar noAutorizado")
            }
            let lectura = MapaLectura.de(hayToken: true, codigo: 200, cuerpo: datos)
            suite.expect(lectura == .estado(estado), "HTTP 200 válido debe devolver el estado completo de f2")
            if case let .estado(leido) = lectura {
                suite.expect(leido.nodos.count == 14, "HTTP 200 con f2 debe devolver 14 nodos; obtuvo \(leido.nodos.count)")
            } else {
                suite.expect(false, "HTTP 200 con f2 no produjo una lectura de estado")
            }
            suite.expect(MapaLectura.de(hayToken: true, codigo: 200, cuerpo: Data("no es json".utf8)) == .sinRespuesta,
                         "HTTP 200 con cuerpo roto debe indicar sinRespuesta")
            suite.expect(MapaLectura.de(hayToken: true, codigo: 200, cuerpo: nil) == .sinRespuesta,
                         "HTTP 200 sin cuerpo debe indicar sinRespuesta")
            suite.expect(MapaLectura.de(hayToken: true, codigo: 503, cuerpo: datos) == .sinRespuesta,
                         "HTTP 503 debe indicar sinRespuesta aunque el cuerpo sea válido")
            suite.expect(MapaLectura.de(hayToken: true, codigo: nil, cuerpo: datos) == .sinRespuesta,
                         "sin código HTTP debe indicar sinRespuesta")
        }

        suite.run("mapa: peticion") {
            let estado = MapaPeticion.estado(token: "tok-123")
            suite.expect(estado.httpMethod == "GET", "la petición de estado debe usar GET")
            suite.expect(estado.url?.absoluteString == "http://127.0.0.1:8765/api/estado",
                         "la URL de estado es incorrecta")
            suite.expect(estado.value(forHTTPHeaderField: "X-Mapa-Token") == "tok-123",
                         "la petición de estado no conserva la cabecera de autenticación")
            suite.expect(estado.value(forHTTPHeaderField: "X-Mapa-Cliente") == "openbar",
                         "la petición de estado debe identificar al cliente openbar")
            suite.expect(estado.value(forHTTPHeaderField: "Origin") == nil,
                         "la petición GET de estado no debe llevar Origin")
            suite.expect(estado.httpBody == nil, "la petición GET de estado no debe llevar cuerpo")
            suite.expect(estado.timeoutInterval == 1.5, "el timeout de estado debe ser 1.5 segundos")
            for vista in ["arbol", "bandeja"] {
                guard let abrir = MapaPeticion.abrir(vista: vista, token: "tok-123") else {
                    suite.expect(false, "la vista \(vista) debe producir una petición para abrir el Mapa")
                    return
                }
                suite.expect(abrir.httpMethod == "POST", "abrir \(vista) debe usar POST")
                suite.expect(abrir.url?.absoluteString == "http://127.0.0.1:8765/api/abrir-mapa",
                             "la URL para abrir \(vista) es incorrecta")
                suite.expect(abrir.value(forHTTPHeaderField: "Origin") == "http://127.0.0.1:8765",
                             "abrir \(vista) debe llevar el Origin del Mapa")
                suite.expect(abrir.value(forHTTPHeaderField: "Content-Type") == "application/json",
                             "abrir \(vista) debe declarar contenido JSON")
                suite.expect(abrir.value(forHTTPHeaderField: "X-Mapa-Token") == "tok-123",
                             "abrir \(vista) no conserva la cabecera de autenticación")
                suite.expect(abrir.value(forHTTPHeaderField: "X-Mapa-Cliente") == "openbar",
                             "abrir \(vista) debe identificar al cliente openbar")
                suite.expect(abrir.timeoutInterval == 6, "el timeout para abrir \(vista) debe ser 6 segundos")
                guard let cuerpo = abrir.httpBody,
                      let objeto = try? JSONSerialization.jsonObject(with: cuerpo) else {
                    suite.expect(false, "abrir \(vista) debe tener un cuerpo JSON válido")
                    return
                }
                suite.expect((objeto as? [String: String]) == ["v": vista],
                             "abrir \(vista) debe enviar exactamente la clave v con la vista solicitada")
            }
            suite.expect(MapaPeticion.abrir(vista: "mapa", token: "tok-123") == nil,
                         "la vista desconocida mapa debe rechazarse")
            suite.expect(MapaPeticion.abrir(vista: "", token: "tok-123") == nil,
                         "la vista vacía debe rechazarse")
        }

        suite.run("mapa: token") {
            let casos: [(nombre: String, contenido: String, esperado: String?)] = [
                ("recortado", "  abc-DEF_123  \n", "abc-DEF_123"),
                ("vacío", "", nil), ("solo espacios", "   \n", nil),
                ("espacio interior", "con espacio", nil), ("no ASCII", "tokén", nil)
            ]
            for caso in casos {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: url) }
                do {
                    try Data(caso.contenido.utf8).write(to: url)
                } catch {
                    suite.expect(false, "no se pudo crear el fichero temporal del caso \(caso.nombre)")
                    return
                }
                suite.expect(MapaPeticion.leerToken(url.path) == caso.esperado,
                             "la lectura del token falla en el caso \(caso.nombre)")
            }
            let inexistente = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: inexistente) }
            suite.expect(MapaPeticion.leerToken(inexistente.path) == nil,
                         "una ruta de token inexistente debe devolver nil")
            suite.expect(MapaPeticion.rutaToken.hasSuffix("/.config/vanguardia-mapa/token"),
                         "la ruta predeterminada del token debe terminar en /.config/vanguardia-mapa/token")
        }

        suite.run("mapa: destino") {
            func sesion(_ id: String) -> ClaudeSession {
                ClaudeSession(id: id, pid: 1, cwd: "/p", project: "p", name: id, host: .unknown, phase: .idle,
                              phaseSince: Date(), timeline: [], subagents: [], tokens: AgentTokens(), cost: 0, hooked: false)
            }
            let tarjeta = MapaTarjeta.componer(MapaEstado(nodos: [MapaNodo(id: "s1", estado: "lista", nivel: "central")]))
            suite.expect(tarjeta?.sesionDelOrquestador([sesion("s2"), sesion("s1")])?.id == "s1",
                         "el orquestador listado debe cruzarse por id con su sesión s1")
            suite.expect(tarjeta?.sesionDelOrquestador([sesion("s2")]) == nil,
                         "un orquestador que Openbar no lista no tiene sesión: va la fila de respaldo")
            let soloOk = MapaTarjeta.componer(MapaEstado(nodos: [MapaNodo(id: "k", tipo: "ok_commit")]))
            suite.expect(soloOk?.sesionDelOrquestador([sesion("k")]) == nil, "sin orquestador no hay sesión que cruzar")
        }

        suite.run("mapa: preferencia") {
            suite.expect(Defaults.registeredDefaults[DefaultsKey.notchMapaAgentes] as? Bool == false,
                         "el Mapa de agentes debe estar apagado por defecto")
            suite.expect(SettingsBackupSupport.exportKeys().contains(DefaultsKey.notchMapaAgentes),
                         "la preferencia del Mapa de agentes debe viajar en la copia de ajustes")
        }

        suite.run("mapa: cableado") {
            guard let fuente = try? String(contentsOfFile: "Sources/Openbar/UI/Notch/NotchClaudeSessionsView.swift",
                                           encoding: .utf8) else {
                suite.expect(false, "no se pudo leer el fuente de NotchClaudeSessionsView")
                return
            }
            suite.expect(fuente.contains("NotchMapaGroupView(") && !fuente.contains("NotchMapaCardView"),
                         "la lista de sesiones debe pintar el Mapa como grupo, sin la tarjeta aparte")
            suite.expect(fuente.contains("MapaPliegue.claveAbierto") && fuente.contains("NotchSessionGroups.toggled(")
                         && fuente.contains("mapa.pliegue.plegado(abiertoFuera:") && fuente.contains("mapa.pliegue.espera("),
                         "el grupo del Mapa debe plegarse con MapaPliegue y recordar lo que Alex abre fuera de las esperas")
            suite.expect(fuente.contains("tarjeta.sesionDelOrquestador(service.listedSessions)"),
                         "la fila del orquestador debe cruzarse por id con las sesiones listadas")
            suite.expect(fuente.contains("await MapaService.shared.vigilar()"),
                         "la lista de sesiones debe esperar a MapaService.shared.vigilar()")
            suite.expect(fuente.contains("MapaTarjeta.sesionesDebajo(") && fuente.contains("SesionesOlvidadas.separar(filas"),
                         "la lista de sesiones no debe repetir al orquestador de la tarjeta")
            suite.expect(fuente.contains("DefaultsKey.notchMapaAgentes"),
                         "la lista de sesiones debe consultar la preferencia notchMapaAgentes")
        }

        suite.run("mapa: un solo bucle para varias vistas") { unSoloBucle(suite) }
    }

    /// B4: la isla y el panel vigilan con un solo bucle, y cerrar una no borra la tarjeta de la otra.
    private static func unSoloBucle(_ suite: TestSuite) {
        var vistas = VistasDelMapa()
        let primera = vistas.entrar()
        suite.expect(primera != nil && vistas.entrar() == nil, "la segunda vista se suma al bucle de la primera")
        suite.expect(!vistas.salir() && vistas.bucle == primera, "si se va una de dos vistas, el bucle sigue")
        suite.expect(vistas.salir() && vistas.bucle == nil, "la última vista que se va para el bucle")
        suite.expect(!vistas.salir() && vistas.vistas == 0, "una salida de más no deja la cuenta en negativo")
        let segunda = vistas.entrar()
        suite.expect(segunda != nil && segunda != primera, "una vista que vuelve arranca un bucle con marca nueva")
        suite.expect(!vistas.acabo(primera ?? 0) && vistas.bucle == segunda,
                     "un bucle viejo que acaba tarde no pisa al nuevo")
        suite.expect(vistas.acabo(segunda ?? 0) && vistas.bucle == nil, "el bucle vigente que acaba solo se limpia")
        let servicio = (try? String(contentsOfFile: "Sources/Openbar/Services/Mapa/MapaService.swift", encoding: .utf8)) ?? ""
        suite.expect(servicio.contains("BucleCompartido(espera: Self.intervalo") && servicio.contains("await vigilancia.vigilar()"),
                     "MapaService debe vigilar con un BucleCompartido, no con un bucle por vista")

        MainActor.assumeIsolated {
            let vueltas = Contador()
            let paradas = Contador()
            let bucle = BucleCompartido(espera: .milliseconds(20), cuerpo: {
                vueltas.valor += 1
                while !Task.isCancelled { try? await Task.sleep(for: .seconds(5)) }
            }, alParar: { paradas.valor += 1 })
            let isla = Task { await bucle.vigilar() }
            let panel = Task { await bucle.vigilar() }
            girar(hasta: { vueltas.valor > 0 })
            suite.expect(bucle.enMarcha, "con dos vistas el bucle está en marcha")
            isla.cancel()
            girar(hasta: { false }, maximo: 0.3)
            suite.expect(paradas.valor == 0 && bucle.enMarcha,
                         "cerrar una de dos vistas no para el bucle ni borra la tarjeta de la otra")
            suite.expect(vueltas.valor == 1, "dos vistas comparten un solo bucle; arrancó \(vueltas.valor) veces")
            panel.cancel()
            girar(hasta: { paradas.valor > 0 })
            suite.expect(paradas.valor == 1 && !bucle.enMarcha, "la última vista que se va para el bucle una vez")

            let soloParadas = Contador()
            let volvio = Contador()
            let solo = BucleCompartido(espera: .milliseconds(20), cuerpo: {}, alParar: { soloParadas.valor += 1 })
            let vista = Task {
                await solo.vigilar()
                volvio.valor += 1
            }
            girar(hasta: { volvio.valor > 0 })
            suite.expect(soloParadas.valor == 1 && volvio.valor == 1,
                         "si el bucle acaba solo (preferencia apagada) se limpia una vez y la vista vuelve")
            vista.cancel()
        }
    }

    @MainActor private final class Contador { var valor = 0 }

    /// Hace girar el bucle principal (ahí corren las tareas del actor) hasta que `listo` o el plazo.
    @MainActor private static func girar(hasta listo: () -> Bool, maximo: TimeInterval = 2) {
        let limite = Date(timeIntervalSinceNow: maximo)
        while !listo() && Date() < limite {
            _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
        }
    }

    private static func cargar(_ fichero: String) -> Data? {
        try? Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/mapa/\(fichero)"))
    }
}
