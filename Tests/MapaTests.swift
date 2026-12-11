// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation
import SwiftUI
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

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
            // Más delegadas de las que caben: una sola línea de resumen, sin listarlas.
            let casos: [(fichero: String, enMarcha: Int, linea: String)] = [
                ("estado-f2.json", 3, "3 delegadas trabajando"),
                ("estado-orquestador-6codex.json", 6, "6 delegadas trabajando"),
                ("estado-oks-bypass.json", 3, "3 delegadas, 1 sin avance")
            ]
            for caso in casos {
                guard let datos = cargar(caso.fichero), let estado = MapaEstado.decodificar(datos),
                      let tarjeta = MapaTarjeta.componer(estado) else {
                    suite.expect(false, "no se pudo componer la tarjeta de \(caso.fichero)")
                    return
                }
                suite.expect(tarjeta.delegadas.isEmpty,
                             "\(caso.fichero) no debe listar delegadas: \(tarjeta.delegadas.map(\.id))")
                suite.expect(tarjeta.delegadasEnMarcha == caso.enMarcha,
                             "\(caso.fichero) cuenta mal las delegadas en marcha: \(tarjeta.delegadasEnMarcha)")
                suite.expect(tarjeta.lineaDelegadas == caso.linea,
                             "\(caso.fichero) tiene un resumen incorrecto: \(String(describing: tarjeta.lineaDelegadas))")
                suite.expect(tarjeta.lineas <= MapaTarjeta.maxLineas,
                             "\(caso.fichero) ocupa \(tarjeta.lineas) líneas")
                if caso.fichero == "estado-f2.json" {
                    guard let orquestador = tarjeta.orquestador else {
                        suite.expect(false, "f2 debe tener orquestador en la tarjeta")
                        return
                    }
                    suite.expect(orquestador.nombre == "Reparte el trabajo ficticio de la semana",
                                 "f2 no conserva el nombre del orquestador: \(orquestador.nombre)")
                    suite.expect(orquestador.estado == "trabajando", "el orquestador de f2 debe estar trabajando")
                    suite.expect(!orquestador.enBypass, "el orquestador de f2 no debe estar en bypass")
                    suite.expect(orquestador.trabaja, "el orquestador de f2 debe indicar que trabaja")
                    suite.expect(!orquestador.espera, "el orquestador de f2 no debe indicar que espera")
                } else if caso.fichero == "estado-orquestador-6codex.json" {
                    suite.expect(tarjeta.orquestador == nil, "6codex debe componer una tarjeta sin orquestador")
                }
            }
            // Hasta 2 que caben: una línea cada una, sin «de» aunque las lance otra sesión.
            let orq = MapaNodo(id: "o", titulo: "Orquestar", estado: "trabajando", nivel: "central")
            let hijas = [MapaNodo(id: "h1", tipo: "codex", titulo: "Uno", estado: "trabajando", padre: "o"),
                         MapaNodo(id: "h2", titulo: "Dos", estado: "sin_avance", padre: "otra")]
            let dos = MapaTarjeta.componer(MapaEstado(nodos: [orq] + hijas))
            suite.expect(dos?.delegadas == [.init(id: "h1", nombre: "Uno", agente: "Codex"),
                                            .init(id: "h2", nombre: "Dos", agente: "Claude")],
                         "dos delegadas que caben deben listarse: \(String(describing: dos?.delegadas))")
            suite.expect(dos?.lineaDelegadas == nil && dos?.lineas == 4, "orquestador y dos delegadas son 4 líneas")
            // Con la línea de OK solo queda una: las dos pasan a resumen.
            let conOk = MapaTarjeta.componer(MapaEstado(nodos: [orq] + hijas + [MapaNodo(id: "k", tipo: "ok_commit")]))
            suite.expect(conOk?.delegadas.isEmpty == true && conOk?.lineaDelegadas == "2 delegadas, 1 sin avance",
                         "con OK pendientes dos delegadas no caben: \(String(describing: conOk?.lineaDelegadas))")
            let tres = MapaTarjeta.componer(MapaEstado(nodos: hijas + [MapaNodo(id: "h3", estado: "trabajando", padre: "o")]))
            suite.expect(tres?.delegadas.isEmpty == true && tres?.lineaDelegadas == "3 delegadas, 1 sin avance",
                         "tres delegadas van en resumen aunque haya sitio: \(String(describing: tres?.delegadas))")
            suite.expect(conOk?.lineas == 4, "la tarjeta con OK debe ocupar 4 líneas; obtuvo \(String(describing: conOk?.lineas))")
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
            suite.expect(orquestador.estado == "trabajando", "el orquestador en bypass debe estar trabajando")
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
            let estados: [(entrada: String?, texto: String)] = [
                ("trabajando", "trabajando"), ("sin_avance", "sin avance"), ("te_necesita", "te espera"),
                ("lista", "lista"), ("parada", "parada"), ("fallida", "ha fallado"),
                ("desconectada", "desconectada"), ("rarisimo", "no consta"), (nil, "no consta")
            ]
            for caso in estados {
                let texto = MapaTarjeta.textoEstado(caso.entrada)
                suite.expect(texto == caso.texto,
                             "el estado \(String(describing: caso.entrada)) debe decir \(caso.texto); obtuvo \(texto)")
            }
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
            suite.expect(MapaDestino.orquestador("s1", sesiones: ["s1", "s2"]) == .sesion("s1"),
                         "el orquestador conocido debe abrir su sesión s1")
            suite.expect(MapaDestino.orquestador("s1", sesiones: ["s2"]) == .mapa(vista: "arbol"),
                         "el orquestador desconocido debe abrir el Árbol del Mapa")
            suite.expect(MapaDestino.orquestador("s1", sesiones: []) == .mapa(vista: "arbol"),
                         "sin sesiones debe abrir el Árbol del Mapa")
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
            suite.expect(fuente.contains("NotchMapaCardView("),
                         "la lista de sesiones debe incluir NotchMapaCardView")
            suite.expect(fuente.contains("await MapaService.shared.vigilar()"),
                         "la lista de sesiones debe esperar a MapaService.shared.vigilar()")
            suite.expect(fuente.contains("MapaTarjeta.sesionesDebajo(") && fuente.contains("ForEach(filas)"),
                         "la lista de sesiones no debe repetir al orquestador de la tarjeta")
            suite.expect(fuente.contains("DefaultsKey.notchMapaAgentes"),
                         "la lista de sesiones debe consultar la preferencia notchMapaAgentes")
        }

        suite.run("mapa: render") {
            MainActor.assumeIsolated {
                guard let datosOks = cargar("estado-oks-bypass.json"),
                      let oks = MapaEstado.decodificar(datosOks),
                      let datosF2 = cargar("estado-f2.json"), let f2 = MapaEstado.decodificar(datosF2),
                      let datosCodex = cargar("estado-orquestador-6codex.json"),
                      let codex = MapaEstado.decodificar(datosCodex) else {
                    suite.expect(false, "no se pudieron cargar y decodificar los tres fixtures para renderizar")
                    return
                }
                let tituloLargo = String(repeating: "L", count: 120)
                let nombresLargos = MapaEstado(nodos: [
                    MapaNodo(id: "orq-largo", tipo: "claude", titulo: tituloLargo, estado: "trabajando",
                             nivel: "central", resumen: String(repeating: "R", count: 200),
                             modoPermisos: "bypassPermissions"),
                    MapaNodo(id: "padre-largo", tipo: "claude", titulo: tituloLargo, estado: "lista", nivel: "suelta"),
                    MapaNodo(id: "codex-largo-1", tipo: "codex", titulo: tituloLargo, estado: "trabajando",
                             padre: "orq-largo", nivel: "hija"),
                    MapaNodo(id: "codex-largo-2", tipo: "codex", titulo: tituloLargo, estado: "trabajando",
                             padre: "padre-largo", nivel: "hija")
                ])
                let casos: [(nombre: String, estado: MapaEstado)] = [
                    ("mapa-1-completo", oks), ("mapa-2-orquestador", f2),
                    ("mapa-3-sin-orquestador", codex),
                    ("mapa-4-solo-oks", MapaEstado(nodos: [MapaNodo(id: "k", tipo: "ok_commit")])),
                    ("mapa-5-nombres-largos", nombresLargos),
                    ("mapa-6-dos-delegadas", MapaEstado(nodos: [
                        MapaNodo(id: "o", titulo: "Coordinar la semana ficticia", estado: "te_necesita",
                                 nivel: "central", modoPermisos: "bypassPermissions"),
                        MapaNodo(id: "h1", tipo: "codex", titulo: "Vista del informe ficticio", estado: "trabajando",
                                 padre: "o"),
                        MapaNodo(id: "h2", titulo: "Revisar textos ficticios", estado: "trabajando", padre: "otra")
                    ]))
                ]
                let directorio = ProcessInfo.processInfo.environment["OPENBAR_MAPA_RENDER_DIR"].map {
                    URL(fileURLWithPath: $0, isDirectory: true)
                }
                if let directorio {
                    do {
                        try FileManager.default.createDirectory(at: directorio, withIntermediateDirectories: true)
                    } catch {
                        suite.expect(false, "no se pudo crear la carpeta de imágenes del Mapa: \(error)")
                        return
                    }
                }
                for caso in casos {
                    guard let tarjeta = MapaTarjeta.componer(caso.estado) else {
                        suite.expect(false, "\(caso.nombre) debe producir una tarjeta para renderizar")
                        return
                    }
                    for gris in [false, true] {
                        let nombre = caso.nombre + (gris ? "-gris" : "")
                        guard let imagen = renderizar(tarjeta, fondo: gris ? Color(white: 0.5) : Color.black) else {
                            suite.expect(false, "\(nombre) no produjo una imagen al doble de escala")
                            return
                        }
                        suite.expect(imagen.width == (344 + 56) * 2,
                                     "\(nombre) debe medir 800 píxeles de ancho; obtuvo \(imagen.width)")
                        // 4 líneas de tarjeta con sus márgenes miden 248 px; la de 8 líneas medía 406.
                        suite.expect(imagen.height <= 260,
                                     "\(nombre) pasa de 4 líneas: mide \(imagen.height) píxeles de alto")
                        guard let pixeles = leerPixeles(imagen) else {
                            suite.expect(false, "\(nombre) no permitió leer los píxeles RGBA8 sRGB")
                            return
                        }
                        if gris {
                            suite.expect(pixeles.oscuros == 0,
                                         "\(nombre) contiene \(pixeles.oscuros) píxeles con alfa > 0.5 y luma < 0.25")
                        } else {
                            suite.expect(pixeles.claros > 0, "\(nombre) no contiene ningún píxel con luma > 0.8")
                        }
                        if let directorio {
                            guardarPNG(imagen, en: directorio.appendingPathComponent(nombre + ".png"), suite: suite)
                        }
                    }
                }
            }
        }
    }

    private static func cargar(_ fichero: String) -> Data? {
        try? Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/mapa/\(fichero)"))
    }

    @MainActor
    private static func renderizar(_ tarjeta: MapaTarjeta, fondo: Color) -> CGImage? {
        let vista = NotchMapaCardView(tarjeta: tarjeta, abrirOrquestador: { _ in }, abrirMapa: { _ in })
            .frame(width: 344).padding(.horizontal, 28).padding(.vertical, 16)
            .background(fondo).environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: vista)
        renderer.scale = 2
        return renderer.cgImage
    }

    private static func leerPixeles(_ imagen: CGImage) -> (claros: Int, oscuros: Int)? {
        guard let espacio = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixeles = [UInt8](repeating: 0, count: imagen.width * imagen.height * 4)
        return pixeles.withUnsafeMutableBytes { bytes -> (claros: Int, oscuros: Int)? in
            guard let contexto = CGContext(data: bytes.baseAddress, width: imagen.width, height: imagen.height,
                                          bitsPerComponent: 8, bytesPerRow: imagen.width * 4, space: espacio,
                                          bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                                              | CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            contexto.draw(imagen, in: CGRect(x: 0, y: 0, width: imagen.width, height: imagen.height))
            var claros = 0
            var oscuros = 0
            for indice in stride(from: 0, to: bytes.count, by: 4) {
                let luma = (0.299 * Double(bytes[indice]) + 0.587 * Double(bytes[indice + 1])
                            + 0.114 * Double(bytes[indice + 2])) / 255
                let alfa = Double(bytes[indice + 3]) / 255
                if luma > 0.8 { claros += 1 }
                if alfa > 0.5 && luma < 0.25 { oscuros += 1 }
            }
            return (claros, oscuros)
        }
    }

    private static func guardarPNG(_ imagen: CGImage, en url: URL, suite: TestSuite) {
        guard let destino = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            suite.expect(false, "no se pudo crear el destino PNG de \(url.lastPathComponent)")
            return
        }
        CGImageDestinationAddImage(destino, imagen, nil)
        suite.expect(CGImageDestinationFinalize(destino), "no se pudo guardar \(url.lastPathComponent) como PNG")
    }
}
