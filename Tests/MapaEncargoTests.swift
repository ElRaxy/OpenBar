// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

enum MapaEncargoTests {
    static func run(_ suite: TestSuite) {
        suite.run("mapa: encargo frase → petición") {
            let frases = [
                ("dile al orquestador que revise los Codex abiertos", "revise los Codex abiertos"),
                ("encarga al orquestador subir el vídeo de LHFM", "subir el vídeo de LHFM")
            ]
            for (frase, texto) in frases {
                let t = Transporte([.http(200, estado()), .http(200, respuesta("escrito", estado: "entregado"))])
                let cliente = EncargoAlOrquestador(transporte: { t.pedir($0) })
                suite.expect(PorVoz.destino(frase) == .orquestador(texto),
                             "la frase debe dirigirse al orquestador conservando el encargo sin muletilla")
                guard case let .orquestador(encargo) = PorVoz.destino(frase) else {
                    comprobarPeticiones(t, total: 0, post: 0, suite: suite)
                    suite.expect(false, "la frase debe producir un encargo para poder enviarlo")
                    continue
                }
                let resultado = esperar { await cliente.enviar(encargo, token: "tok-123") }
                comprobarPeticiones(t, total: 2, post: 1, suite: suite)
                suite.expect(resultado == .enviado(id: "E-1a2b3c4d"), "el encargo escrito debe quedar enviado")
                suite.expect(resultado?.texto == "Encargo enviado al orquestador · E-1a2b3c4d",
                             "el envío debe conservar el texto literal con su identificador")
                suite.expect(resultado?.nivel == .hecho, "el envío debe tener nivel hecho")
                suite.expect(resultado?.seguir == "E-1a2b3c4d", "el envío debe seguir su identificador")
                let peticiones = t.peticiones
                guard peticiones.count == 2 else { continue }
                let lectura = peticiones[0]
                suite.expect(lectura.httpMethod == "GET", "la primera petición debe consultar el estado por GET")
                suite.expect(lectura.url?.absoluteString == "http://127.0.0.1:8765/api/estado",
                             "el GET debe consultar la URL local del estado")
                suite.expect(lectura.value(forHTTPHeaderField: "X-Mapa-Token") == "tok-123",
                             "el GET debe conservar el token de prueba")
                suite.expect(lectura.value(forHTTPHeaderField: "X-Mapa-Cliente") == "openbar",
                             "el GET debe identificar al cliente openbar")
                suite.expect(lectura.timeoutInterval == 1.5, "el GET debe esperar como máximo 1.5 segundos")
                suite.expect(lectura.httpBody == nil, "el GET de estado debe carecer de cuerpo")
                let envio = peticiones[1]
                suite.expect(envio.httpMethod == "POST", "la segunda petición debe enviar el encargo por POST")
                suite.expect(envio.url?.absoluteString == "http://127.0.0.1:8765/api/encargo",
                             "el POST debe usar la URL local de encargos")
                suite.expect(envio.value(forHTTPHeaderField: "X-Mapa-Token") == "tok-123",
                             "el POST debe conservar el token de prueba")
                suite.expect(envio.value(forHTTPHeaderField: "X-Mapa-Cliente") == "openbar",
                             "el POST debe identificar al cliente openbar")
                suite.expect(envio.value(forHTTPHeaderField: "Origin") == "http://127.0.0.1:8765",
                             "el POST debe llevar el origen exacto del Mapa")
                suite.expect(envio.value(forHTTPHeaderField: "Content-Type") == "application/json",
                             "el POST debe declarar un cuerpo JSON")
                suite.expect(MapaPeticion.esperaEncargo == 8 && envio.timeoutInterval == 8,
                             "el POST debe usar los ocho segundos de espera del contrato")
                guard let objeto = cuerpo(envio) else {
                    suite.expect(false, "el POST debe contener un objeto JSON válido")
                    continue
                }
                suite.expect(Set(objeto.keys) == Set(["id", "texto", "instantanea"]),
                             "el cuerpo debe contener exactamente id, texto e instantanea")
                suite.expect(objeto["id"] as? String == "orq-1", "el destino debe ser el nodo central orq-1")
                suite.expect(objeto["texto"] as? String == texto, "el cuerpo debe conservar el encargo de la frase")
                guard let huella = instantanea(objeto) else {
                    suite.expect(false, "la instantánea debe ser una cadena que contenga un array JSON")
                    continue
                }
                suite.expect(huella.isEqual(to: [4242, "Aina"]),
                             "la instantánea decodificada debe ser exactamente el pid 4242 y el nombre Aina")
            }
        }

        suite.run("mapa: encargo sin token") {
            let t = Transporte([])
            let cliente = EncargoAlOrquestador(transporte: { t.pedir($0) })
            let resultado = esperar { await cliente.enviar("x", token: nil) }
            comprobarPeticiones(t, total: 0, post: 0, suite: suite)
            suite.expect(resultado == .noEnviado(.sinToken), "sin token el encargo debe quedar sin enviar")
            suite.expect(resultado?.texto == "No tengo el token del Mapa: no lo he enviado",
                         "sin token debe devolverse el texto literal del contrato")
            suite.expect(resultado?.nivel == .error, "sin token debe indicarse un error")
            suite.expect(resultado?.seguir == nil, "sin token no debe iniciarse seguimiento")
        }

        suite.run("mapa: encargo 401") {
            for codigo in [401, 403] {
                for enPost in [false, true] {
                    let rechazo = RespuestaMapa.http(codigo, Data(#"{"error":"no_autorizado"}"#.utf8))
                    let t = Transporte(enPost ? [.http(200, estado()), rechazo] : [rechazo])
                    let cliente = EncargoAlOrquestador(transporte: { t.pedir($0) })
                    let resultado = esperar { await cliente.enviar("x", token: "tok-123") }
                    comprobarPeticiones(t, total: enPost ? 2 : 1, post: enPost ? 1 : 0, suite: suite)
                    suite.expect(resultado == .noEnviado(.noAutorizado),
                                 "HTTP \(codigo) en \(enPost ? "POST" : "GET") debe indicar token no autorizado")
                    suite.expect(resultado?.texto == "El Mapa no acepta el token: no lo he enviado",
                                 "el rechazo del token debe conservar su texto literal")
                    suite.expect(resultado?.nivel == .error, "el token rechazado debe tener nivel error")
                    suite.expect(resultado?.seguir == nil, "el token rechazado no debe iniciar seguimiento")
                }
            }
        }

        suite.run("mapa: encargo Mapa caído") {
            let casos: [(respuestas: [RespuestaMapa], total: Int, post: Int)] = [
                ([.noConecta], 1, 0),
                ([.sinRespuesta], 1, 0),
                ([.http(200, Data("x".utf8))], 1, 0),
                ([.http(200, estado()), .noConecta], 2, 1)
            ]
            for caso in casos {
                let t = Transporte(caso.respuestas)
                let cliente = EncargoAlOrquestador(transporte: { t.pedir($0) })
                let resultado = esperar { await cliente.enviar("x", token: "tok-123") }
                comprobarPeticiones(t, total: caso.total, post: caso.post, suite: suite)
                suite.expect(resultado == .noEnviado(.mapaCaido),
                             "la lectura fallida o el POST sin conexión deben indicar Mapa caído")
                suite.expect(resultado?.texto == "No conecto con el Mapa: no lo he enviado",
                             "el Mapa caído debe conservar su texto literal")
                suite.expect(resultado?.nivel == .error, "el Mapa caído debe tener nivel error")
                suite.expect(resultado?.seguir == nil, "el Mapa caído no debe iniciar seguimiento")
            }
        }

        suite.run("mapa: encargo timeout tras mandar") {
            let casos: [(respuesta: RespuestaMapa, id: String?, texto: String)] = [
                (.sinRespuesta, nil, "No sé si llegó: míralo en el Mapa"),
                // 12-12: el Mapa distingue el 503 de después de escribir y manda el id.
                (.http(503, Data(#"{"error":"entrega_no_guardada","id":"E-1a2b3c4d"}"#.utf8)), "E-1a2b3c4d",
                 "No sé si llegó: míralo en el Mapa · E-1a2b3c4d"),
                (.http(200, respuesta("no_consta", estado: "no_consta")), "E-1a2b3c4d",
                 "No sé si llegó: míralo en el Mapa · E-1a2b3c4d")
            ]
            for caso in casos {
                let t = Transporte([.http(200, estado()), caso.respuesta])
                let cliente = EncargoAlOrquestador(transporte: { t.pedir($0) })
                let resultado = esperar { await cliente.enviar("x", token: "tok-123") }
                comprobarPeticiones(t, total: 2, post: 1, suite: suite)
                suite.expect(resultado == .noConsta(id: caso.id),
                             "la entrega ambigua debe conservar el identificador solo si el Mapa lo devuelve")
                suite.expect(resultado?.texto == caso.texto, "la entrega ambigua debe conservar su texto literal")
                suite.expect(resultado?.nivel == .aviso, "la entrega ambigua debe tener nivel aviso")
                suite.expect(resultado?.seguir == caso.id, "la entrega ambigua solo debe seguir un id conocido")
            }
        }

        suite.run("mapa: encargo bypass") {
            let t = Transporte([.http(200, estado(permisos: "bypassPermissions")),
                                .http(409, respuesta("bloqueado:retendria", estado: "fallo"))])
            let cliente = EncargoAlOrquestador(transporte: { t.pedir($0) })
            let resultado = esperar { await cliente.enviar("x", token: "tok-123") }
            comprobarPeticiones(t, total: 2, post: 1, suite: suite)
            suite.expect(resultado == .sinEntregar(id: "E-1a2b3c4d", motivo: "bloqueado:retendria"),
                         "el bypass debe conservar el encargo guardado y su motivo sin reintentar")
            // 12-12: el Mapa lo reentrega solo cuando el orquestador sale de bypass; se sigue para avisar del resultado.
            suite.expect(resultado?.texto == "El orquestador está en bypass: lo guardo como E-1a2b3c4d y se lo entrego cuando salga",
                         "el bypass debe decir que se entregará al salir, con el identificador guardado")
            suite.expect(resultado?.nivel == .aviso, "el bypass debe tener nivel aviso")
            suite.expect(resultado?.seguir == "E-1a2b3c4d", "un encargo retenido por bypass se sigue hasta su resultado")
        }

        suite.run("mapa: encargo 503 antes de crear") {
            let r = EncargoAlOrquestador.interpretar(.http(503, Data(#"{"error":"encargos_no_disponibles"}"#.utf8)))
            suite.expect(r == .noEnviado(.encargosNoDisponibles), "el 503 de antes de crear el encargo es seguro: no salió")
            suite.expect(r.texto == "El Mapa no puede guardar encargos ahora: no lo he enviado", "lo dice sin ambigüedad")
            suite.expect(r.seguir == nil, "no hay nada que seguir")
        }

        suite.run("mapa: encargo sin orquestador / codex") {
            let casos: [(datos: Data, motivo: EncargoNoEnviado, texto: String)] = [
                (estado(sinOrquestador: true), .sinOrquestador,
                 "No hay orquestador en el Mapa: no lo he enviado"),
                (estado(tipo: "codex"), .orquestadorNoClaude,
                 "El orquestador no es una sesión de Claude: no lo he enviado"),
                (estado(desconectado: true), .orquestadorDesconectado,
                 "El orquestador no está abierto: no lo he enviado")
            ]
            for caso in casos {
                let t = Transporte([.http(200, caso.datos)])
                let cliente = EncargoAlOrquestador(transporte: { t.pedir($0) })
                let resultado = esperar { await cliente.enviar("x", token: "tok-123") }
                comprobarPeticiones(t, total: 1, post: 0, suite: suite)
                suite.expect(resultado == .noEnviado(caso.motivo),
                             "la ausencia de orquestador Claude debe impedir el POST con su motivo exacto")
                suite.expect(resultado?.texto == caso.texto, "el rechazo del destino debe conservar su texto literal")
                suite.expect(resultado?.nivel == .error, "el destino no válido debe tener nivel error")
                suite.expect(resultado?.seguir == nil, "el destino no válido no debe iniciar seguimiento")
            }
        }

        suite.run("mapa: encargo limpiar y tope") {
            suite.expect(EncargoAlOrquestador.limpiar("  Revisa Ávila\ny\tMálaga!\u{200B} ") == "Revisa Ávila y Málaga!",
                         "la limpieza debe colapsar espacios y quitar el formato invisible conservando tildes")
            suite.expect(MapaPeticion.maximoEncargo == 480, "el máximo debe ser de 480 escalares Unicode")
            let largo = String(repeating: "á", count: 481)
            let limite = String(repeating: "á", count: 480)
            let casos: [(texto: String, motivo: EncargoNoEnviado, mensaje: String)] = [
                (largo, .largo, "El encargo pasa de 480 caracteres: dilo más corto"),
                (" \n\t\u{200B} ", .vacio, "No he oído el encargo: no lo he enviado")
            ]
            for caso in casos {
                let t = Transporte([])
                let cliente = EncargoAlOrquestador(transporte: { t.pedir($0) })
                let resultado = esperar { await cliente.enviar(caso.texto, token: "tok-123") }
                comprobarPeticiones(t, total: 0, post: 0, suite: suite)
                suite.expect(resultado == .noEnviado(caso.motivo),
                             "el texto largo o vacío tras limpiar debe rechazarse antes de consultar el Mapa")
                suite.expect(resultado?.texto == caso.mensaje, "el texto rechazado debe conservar su explicación literal")
                suite.expect(resultado?.nivel == .aviso, "el texto largo o vacío debe tener nivel aviso")
            }
            let t = Transporte([.http(200, estado()), .http(200, respuesta("escrito", estado: "entregado"))])
            let cliente = EncargoAlOrquestador(transporte: { t.pedir($0) })
            let resultado = esperar { await cliente.enviar(limite, token: "tok-123") }
            comprobarPeticiones(t, total: 2, post: 1, suite: suite)
            suite.expect(resultado == .enviado(id: "E-1a2b3c4d"), "480 letras á deben poder enviarse")
            suite.expect(t.peticiones.last.flatMap { cuerpo($0)?["texto"] as? String } == limite,
                         "el POST debe conservar las 480 letras á sin cortarlas")
            suite.expect(MapaPeticion.encargo(id: "orq-1", texto: limite, pid: 4242, nombre: "Aina", token: "tok-123") != nil,
                         "el constructor debe admitir exactamente 480 escalares")
            suite.expect(MapaPeticion.encargo(id: "orq-1", texto: largo, pid: 4242, nombre: "Aina", token: "tok-123") == nil,
                         "el constructor debe rechazar 481 escalares")
            suite.expect(MapaPeticion.encargo(id: "", texto: "x", pid: 4242, nombre: "Aina", token: "tok-123") == nil,
                         "el constructor debe rechazar un identificador vacío")
            suite.expect(MapaPeticion.encargo(id: "orq-1", texto: "", pid: 4242, nombre: "Aina", token: "tok-123") == nil,
                         "el constructor debe rechazar un texto vacío")
            guard let peticion = MapaPeticion.encargo(id: "orq-1", texto: "x", pid: nil, nombre: nil, token: "tok-123"),
                  let objeto = cuerpo(peticion), let nulos = instantanea(objeto) else {
                suite.expect(false, "el constructor debe permitir una instantánea con pid y nombre ausentes")
                return
            }
            suite.expect(nulos.isEqual(to: [NSNull(), NSNull()]),
                         "la instantánea sin pid ni nombre debe contener exactamente dos null")
        }

        suite.run("mapa: encargo interpretar") {
            let casos: [(respuesta: RespuestaMapa, esperado: EncargoVoz, texto: String)] = [
                (.http(404, Data(#"{"ok":false,"motivo":"no_encontrado"}"#.utf8)), .noEnviado(.orquestadorFuera),
                 "El orquestador ya no está en el Mapa: no lo he enviado"),
                (.http(503, Data(#"{"error":"estado_no_disponible"}"#.utf8)), .noEnviado(.mapaSinEstado),
                 "El Mapa no tiene el estado ahora: no lo he enviado"),
                (.http(400, Data(#"{"error":"peticion_invalida"}"#.utf8)), .noEnviado(.rechazado),
                 "El Mapa ha rechazado el encargo: no lo he enviado"),
                (.http(415, Data(#"{"error":"tipo_no_admitido"}"#.utf8)), .noEnviado(.rechazado),
                 "El Mapa ha rechazado el encargo: no lo he enviado"),
                (.http(500, Data("x".utf8)), .noConsta(id: nil), "No sé si llegó: míralo en el Mapa"),
                (.http(200, Data("{}".utf8)), .noConsta(id: nil), "No sé si llegó: míralo en el Mapa"),
                (.http(409, respuesta("instantanea_cambiada", estado: "fallo")),
                 .sinEntregar(id: "E-1a2b3c4d", motivo: "instantanea_cambiada"),
                 "El orquestador cambió de sesión: vuelve a decirlo · Guardado en el Mapa como E-1a2b3c4d, sin entregar"),
                (.http(409, respuesta("bloqueado:sin_buzon", estado: "fallo")),
                 .sinEntregar(id: "E-1a2b3c4d", motivo: "bloqueado:sin_buzon"),
                 "El Mapa no puede escribir al orquestador · Guardado en el Mapa como E-1a2b3c4d, sin entregar"),
                (.http(200, Data(#"{"resultado":"escrito","encargo":{"id":"E-XYZ"}}"#.utf8)),
                 .noConsta(id: nil), "No sé si llegó: míralo en el Mapa"),
                (.http(200, Data(#"{"encargo":{"id":"E-1a2b3c4d"}}"#.utf8)),
                 .noConsta(id: "E-1a2b3c4d"), "No sé si llegó: míralo en el Mapa · E-1a2b3c4d")
            ]
            for caso in casos {
                let interpretado = EncargoAlOrquestador.interpretar(caso.respuesta)
                suite.expect(interpretado == caso.esperado, "el intérprete debe devolver el resultado exacto de la tabla")
                suite.expect(interpretado.texto == caso.texto, "el intérprete debe conservar la frase literal de la tabla")
                let t = Transporte([.http(200, estado()), caso.respuesta])
                let cliente = EncargoAlOrquestador(transporte: { t.pedir($0) })
                let enviado = esperar { await cliente.enviar("x", token: "tok-123") }
                comprobarPeticiones(t, total: 2, post: 1, suite: suite)
                suite.expect(enviado == caso.esperado,
                             "el envío debe respetar la interpretación sin reintentar, incluso si cambió la instantánea")
            }
        }

        suite.run("mapa: encargo RespuestaMapa.de") {
            let t = Transporte([])
            for codigo in [URLError.Code.timedOut, .networkConnectionLost, .cancelled] {
                suite.expect(RespuestaMapa.de(URLError(codigo)) == .sinRespuesta,
                             "el error \(codigo.rawValue) debe conservar la incertidumbre de entrega")
            }
            for codigo in [URLError.Code.cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
                           .notConnectedToInternet, .badURL, .unsupportedURL] {
                suite.expect(RespuestaMapa.de(URLError(codigo)) == .noConecta,
                             "el error \(codigo.rawValue) debe indicar que no se pudo conectar")
            }
            suite.expect(RespuestaMapa.de(NSError(domain: "MapaEncargoTests", code: 1)) == .sinRespuesta,
                         "un error ajeno a URLError debe conservar la incertidumbre de entrega")
            comprobarPeticiones(t, total: 0, post: 0, suite: suite)
        }

        suite.run("mapa: encargo decodificar encargos") {
            let t = Transporte([])
            let lista = #"[{"id":"E-1a2b3c4d","texto":"…","estado":"terminado","resultado":"revisa","destino":"orq-1","creado":"2026-12-11T10:00:00+00:00","terminado_en":null},{"texto":"…","estado":"entregado"},{"id":"E-2a2b3c4d","estado":"entregado","texto":3,"resultado":3}]"#
            let leido = MapaEstado.decodificar(estado(encargos: lista))
            suite.expect(leido?.nodos.count == 3, "los encargos defectuosos deben conservar los tres nodos")
            suite.expect(leido?.encargos == [
                MapaEncargo(id: "E-1a2b3c4d", texto: "…", estado: "terminado", resultado: "revisa"),
                MapaEncargo(id: "E-2a2b3c4d", estado: "entregado")
            ], "la decodificación debe descartar el encargo sin id y tolerar texto y resultado numéricos")
            suite.expect(leido?.encargos.first?.terminado == true, "el estado terminado debe reconocerse como terminado")
            suite.expect(leido?.encargos.last?.terminado == false, "el estado entregado aún no debe estar terminado")
            suite.expect(leido?.nodos.first?.pid == 4242 && leido?.nodos.first?.nombre == "Aina",
                         "el estado debe conservar el pid y nombre del orquestador para la instantánea")
            for datos in [estado(encargos: "7"), estado()] {
                let sinEncargos = MapaEstado.decodificar(datos)
                suite.expect(sinEncargos?.encargos == [], "la clave ausente o numérica debe producir encargos vacíos")
                suite.expect(sinEncargos?.nodos.count == 3, "la clave ausente o numérica debe conservar los nodos")
            }
            let tolerantes = #"[null,7,{"id":3,"estado":"terminado"},{"id":"x"},{"id":"x","estado":3},{"id":"E-1a2b3c4d","estado":"pendiente","resultado":null}]"#
            let decodificados = try? JSONDecoder().decode(MapaEncargos.self, from: Data(tolerantes.utf8))
            suite.expect(decodificados == MapaEncargos([MapaEncargo(id: "E-1a2b3c4d", estado: "pendiente")]),
                         "la lista tolerante debe descartar elementos sin id o estado de tipo cadena")
            for json in ["7", "{}", "null"] {
                suite.expect((try? JSONDecoder().decode(MapaEncargos.self, from: Data(json.utf8))) == MapaEncargos(),
                             "una raíz que no sea lista debe decodificar como lista vacía")
            }
            comprobarPeticiones(t, total: 0, post: 0, suite: suite)
        }

        suite.run("mapa: encargo aviso único") {
            let t = Transporte([])
            let ahora = Date(timeIntervalSince1970: 1_797_069_600)
            let despues = Date(timeIntervalSince1970: 1_797_069_601)
            let vencido = Date(timeIntervalSince1970: 1_797_091_201)
            let primero = MapaEncargo(id: "E-1a2b3c4d", estado: "terminado")
            let pendiente = MapaEncargo(id: "E-2a2b3c4d", estado: "pendiente")
            let segundo = MapaEncargo(id: pendiente.id, estado: "terminado")
            let tercero = MapaEncargo(id: "E-3a2b3c4d", estado: "terminado")
            var avisos = MapaAvisosEncargo()
            suite.expect(avisos.revisar([primero, pendiente], ahora: ahora) == nil,
                         "la primera lectura debe fijar la línea base sin avisar del terminado viejo")
            avisos.seguir(pendiente.id, ahora: ahora)
            suite.expect(avisos.seguidos == [pendiente.id: ahora], "seguir debe guardar el id y su fecha fija")
            suite.expect(avisos.revisar([primero, segundo], ahora: despues) == segundo,
                         "el encargo seguido que termina debe ser el siguiente aviso")
            suite.expect(avisos.revisar([primero, segundo], ahora: despues) == segundo,
                         "revisar sin confirmar el aviso debe volver a ofrecer el mismo encargo")
            avisos.avisado(segundo.id)
            suite.expect(avisos.revisar([primero, segundo], ahora: despues) == nil,
                         "un aviso confirmado no debe repetirse")
            suite.expect(avisos.seguidos.isEmpty, "confirmar el aviso debe quitar el encargo de seguidos")
            suite.expect(avisos.revisar([primero, segundo, tercero], ahora: despues) == tercero,
                         "un encargo que termina después de la línea base debe avisarse aunque no se siga")
            avisos.avisado(tercero.id)
            suite.expect(avisos.revisar([primero, segundo, tercero, tercero], ahora: despues) == nil,
                         "el tercer encargo avisado no debe repetirse aunque su id esté duplicado")
            var reinicio = MapaAvisosEncargo()
            suite.expect(reinicio.revisar([primero, segundo, tercero], ahora: despues) == nil,
                         "una instancia nueva debe tomar los terminados como línea base tras reiniciar")
            var yaTerminado = MapaAvisosEncargo()
            yaTerminado.seguir(segundo.id, ahora: ahora)
            suite.expect(yaTerminado.revisar([primero, segundo], ahora: despues) == segundo,
                         "un encargo seguido debe poder avisarse incluso en la primera lectura")
            var fallido = MapaAvisosEncargo()
            fallido.seguir(pendiente.id, ahora: ahora)
            suite.expect(fallido.revisar([MapaEncargo(id: pendiente.id, estado: "fallo")], ahora: despues) == nil,
                         "un encargo en fallo no debe generar aviso de terminado")
            suite.expect(!fallido.sigue(ahora: despues) && fallido.seguidos.isEmpty,
                         "un encargo en fallo debe dejar de seguirse")
            // 12-12: el retenido por bypass está en «fallo» hasta que el Mapa lo reentrega al salir de bypass.
            var retenido = MapaAvisosEncargo()
            retenido.seguir(pendiente.id, ahora: ahora)
            let enBypass = MapaEncargo(id: pendiente.id, estado: "fallo", motivo: "bloqueado:retendria")
            suite.expect(retenido.revisar([enBypass], ahora: despues) == nil && retenido.sigue(ahora: despues),
                         "un encargo retenido por bypass, sin reentregar, sigue esperando su resultado")
            let reentregado = MapaEncargo(id: pendiente.id, estado: "terminado", motivo: "bloqueado:retendria", reentregado: true)
            suite.expect(retenido.revisar([reentregado], ahora: despues) == reentregado,
                         "al terminar tras la reentrega, se avisa")
            var reentregaFallida = MapaAvisosEncargo()
            reentregaFallida.seguir(pendiente.id, ahora: ahora)
            suite.expect(reentregaFallida.revisar([MapaEncargo(id: pendiente.id, estado: "fallo", motivo: "bloqueado:retendria", reentregado: true)], ahora: despues) == nil
                         && !reentregaFallida.sigue(ahora: despues),
                         "si la reentrega también falla, deja de seguirse")
            var ausente = MapaAvisosEncargo()
            ausente.seguir(pendiente.id, ahora: ahora)
            suite.expect(ausente.revisar([], ahora: despues) == nil, "la lista vacía no debe producir avisos")
            suite.expect(ausente.sigue(ahora: despues) && ausente.seguidos[pendiente.id] == ahora,
                         "una lista vacía no debe quitar seguidos por ausencia")
            suite.expect(ausente.revisar([primero], ahora: despues) == primero,
                         "tras la línea base vacía debe ofrecerse el terminado nuevo")
            // 13-12: el ausente ya no se suelta por no salir en la lista: se pide por id (ConsultaEncargos).
            suite.expect(ausente.sigue(ahora: despues) && ausente.fuera(de: [primero]) == [pendiente.id],
                         "una lista no vacía sin el seguido lo deja para consultarlo por id")
            suite.expect(ausente.fuera(de: [primero, pendiente]).isEmpty, "un seguido presente no se consulta por id")
            ausente.olvidar(pendiente.id)
            suite.expect(!ausente.sigue(ahora: despues) && ausente.seguidos.isEmpty,
                         "olvidar quita el seguido")
            suite.expect(MapaAvisosEncargo.seguimientoMaximo == 6 * 3600,
                         "el seguimiento máximo debe ser de seis horas")
            var caducado = MapaAvisosEncargo()
            caducado.seguir(pendiente.id, ahora: ahora)
            suite.expect(!caducado.sigue(ahora: vencido) && caducado.seguidos.isEmpty,
                         "a las seis horas y un segundo debe terminar el seguimiento")
            var caducadoAlRevisar = MapaAvisosEncargo()
            caducadoAlRevisar.seguir(pendiente.id, ahora: ahora)
            suite.expect(caducadoAlRevisar.revisar([pendiente], ahora: vencido) == nil,
                         "revisar un pendiente caducado no debe ofrecer un aviso")
            suite.expect(caducadoAlRevisar.seguidos.isEmpty, "revisar también debe retirar seguidos caducados")
            var ordenados = MapaAvisosEncargo()
            suite.expect(ordenados.revisar([], ahora: ahora) == nil, "la línea base vacía debe quedar establecida")
            suite.expect(ordenados.revisar([tercero, segundo, tercero], ahora: despues) == tercero,
                         "el siguiente aviso debe respetar el orden de la lista")
            ordenados.avisado(tercero.id)
            suite.expect(ordenados.revisar([tercero, segundo, tercero], ahora: despues) == segundo,
                         "confirmar un id debe permitir el siguiente sin repetir el id duplicado")
            comprobarPeticiones(t, total: 0, post: 0, suite: suite)
        }

        suite.run("mapa: encargo fuera de los 20, por id") {
            let ahora = Date(timeIntervalSince1970: 1_797_069_600)
            let despues = ahora.addingTimeInterval(3)
            let id = "E-0a1b2c3d"
            // /api/estado da los 20 últimos; el seguido no está entre ellos.
            let ultimos = (0..<20).map { MapaEncargo(id: String(format: "E-%08x", 0x1000 + $0), estado: "terminado") }
            var avisos = MapaAvisosEncargo()
            _ = avisos.revisar(ultimos, ahora: ahora)
            avisos.seguir(id, ahora: ahora)
            suite.expect(avisos.fuera(de: ultimos) == [id], "el seguido que no está en los 20 se consulta por id")

            // Ciclo 1: el Mapa aún no lo tiene terminado → sigue, sin aviso.
            let pendiente = Data(#"{"encargo":{"id":"E-0a1b2c3d","texto":"…","estado":"entregado","resultado":null,"motivo":"escrito","reentrega":null}}"#.utf8)
            let t1 = Transporte([.http(200, pendiente)])
            let fuera1 = avisos.fuera(de: ultimos)
            let ciclo1 = esperarConsulta { await ConsultaEncargos(transporte: { t1.pedir($0) })
                .completar(ultimos, fuera: fuera1, token: "tok-123") }
            comprobarPeticiones(t1, total: 1, post: 0, suite: suite)
            let peticion = t1.peticiones.first
            suite.expect(peticion?.httpMethod == "GET"
                         && peticion?.url?.absoluteString == "http://127.0.0.1:8765/api/encargo?id=E-0a1b2c3d",
                         "la consulta es un GET a /api/encargo con el id")
            suite.expect(peticion?.value(forHTTPHeaderField: "X-Mapa-Token") == "tok-123"
                         && peticion?.value(forHTTPHeaderField: "X-Mapa-Cliente") == "openbar"
                         && peticion?.timeoutInterval == 1.5 && peticion?.httpBody == nil,
                         "la consulta lleva token, cliente, 1,5 s y ningún cuerpo")
            suite.expect(ciclo1?.encargos.count == 21 && ciclo1?.olvidar == [], "el encargo pendiente se añade a la lista")
            suite.expect(avisos.revisar(ciclo1?.encargos ?? [], ahora: despues) == nil && avisos.sigue(ahora: despues),
                         "pendiente: ni aviso ni se deja de seguir")

            // Ciclo 2: la respuesta grabada del Mapa, ya terminado → aviso.
            let t2 = Transporte([.http(200, fixture("encargo-por-id-200.json"))])
            let fuera2 = avisos.fuera(de: ultimos)
            let ciclo2 = esperarConsulta { await ConsultaEncargos(transporte: { t2.pedir($0) })
                .completar(ultimos, fuera: fuera2, token: "tok-123") }
            comprobarPeticiones(t2, total: 1, post: 0, suite: suite)
            let terminado = ciclo2?.encargos.last
            suite.expect(terminado?.id == id && terminado?.terminado == true
                         && terminado?.resultado == "Revisados: 3 abiertos, ninguno parado" && terminado?.reentregado == true,
                         "la respuesta grabada se decodifica entera")
            suite.expect(avisos.revisar(ciclo2?.encargos ?? [], ahora: despues)?.id == id,
                         "el encargo fuera de los 20 se avisa al terminar")
            avisos.avisado(id)
            suite.expect(avisos.fuera(de: ultimos).isEmpty, "avisado, ya no se consulta")

            // Una sola petición por id y llamada, aunque llegue repetido o ya esté en la lista.
            let t3 = Transporte([.http(200, pendiente)])
            _ = esperarConsulta { await ConsultaEncargos(transporte: { t3.pedir($0) })
                .completar(ultimos, fuera: [id, id, ultimos[0].id], token: "tok-123") }
            comprobarPeticiones(t3, total: 1, post: 0, suite: suite)

            // 404 y 400 grabados: se deja de seguir. Caído, 401 o 503: se sigue y se vuelve a preguntar el ciclo siguiente.
            for (respuesta, olvida, nombre) in [
                (RespuestaMapa.http(404, fixture("encargo-por-id-404.json")), true, "404"),
                (.http(400, fixture("encargo-por-id-400.json")), true, "400"),
                (.http(503, Data(#"{"error":"encargos_no_disponibles"}"#.utf8)), false, "503"),
                (.http(401, Data(#"{"error":"no_autorizado"}"#.utf8)), false, "401"),
                (.noConecta, false, "caído"),
                (.sinRespuesta, false, "sin respuesta"),
                (.http(200, Data("{}".utf8)), false, "200 sin encargo"),
            ] {
                var seguido = MapaAvisosEncargo()
                seguido.seguir(id, ahora: ahora)
                let t = Transporte([respuesta])
                let fuera = seguido.fuera(de: [])
                let r = esperarConsulta { await ConsultaEncargos(transporte: { t.pedir($0) })
                    .completar([], fuera: fuera, token: "tok-123") }
                comprobarPeticiones(t, total: 1, post: 0, suite: suite)
                r?.olvidar.forEach { seguido.olvidar($0) }
                suite.expect(r?.encargos == [] && seguido.sigue(ahora: despues) == !olvida,
                             "\(nombre): \(olvida ? "deja de seguirse" : "se sigue para el ciclo siguiente")")
            }
            suite.expect(MapaPeticion.encargoPorId("E-xyz", token: "tok-123") == nil,
                         "un id que no tiene la forma E-<8 hex> no se pide")
        }

        suite.run("mapa: encargo texto del aviso") {
            let t = Transporte([])
            let aviso = MapaAvisosEncargo.aviso(MapaEncargo(id: "E-1a2b3c4d", texto: "revisa", estado: "terminado",
                                                          resultado: "Subido a\nYouTube  ok"))
            suite.expect(aviso.titulo == "Encargo E-1a2b3c4d hecho", "el título del aviso debe conservar su literal e id")
            suite.expect(aviso.detalle == "Subido a YouTube ok", "el resultado debe prevalecer y colapsar saltos y espacios")
            let largo = MapaAvisosEncargo.aviso(MapaEncargo(id: "E-1a2b3c4d", estado: "terminado",
                                                          resultado: String(repeating: "x", count: 300)))
            suite.expect(MapaAvisosEncargo.largoResultado == 90, "el detalle debe limitarse a 90 caracteres")
            suite.expect(largo.detalle.count == 90 && largo.detalle.hasSuffix("…"),
                         "el detalle largo debe medir 90 caracteres y terminar en puntos suspensivos")
            suite.expect(largo.detalle == String(repeating: "x", count: 89) + "…",
                         "el recorte debe conservar 89 caracteres y añadir un único carácter de elipsis")
            let sinResultado = MapaAvisosEncargo.aviso(MapaEncargo(id: "E-1a2b3c4d", texto: "revisa", estado: "terminado"))
            suite.expect(sinResultado.detalle == "revisa", "sin resultado debe usarse el texto del encargo")
            let blancos = MapaAvisosEncargo.aviso(MapaEncargo(id: "E-1a2b3c4d", texto: "revisa", estado: "terminado",
                                                            resultado: " \n\t "))
            suite.expect(blancos.detalle == "revisa", "un resultado con solo espacios debe recurrir al texto")
            let vacio = MapaAvisosEncargo.aviso(MapaEncargo(id: "E-1a2b3c4d", estado: "terminado"))
            suite.expect(vacio.detalle == "Terminado", "sin resultado ni texto debe usarse el literal Terminado")
            comprobarPeticiones(t, total: 0, post: 0, suite: suite)
        }

        suite.run("mapa: encargo cableado") {
            let t = Transporte([])
            comprobarPeticiones(t, total: 0, post: 0, suite: suite)
            let raiz = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            let rutaVoz = raiz.appendingPathComponent("Sources/Openbar/Services/Assistant/AssistantVoiceService.swift").path
            let rutaMapa = raiz.appendingPathComponent("Sources/Openbar/Services/Mapa/MapaService.swift").path
            let rutaBuild = raiz.appendingPathComponent("build.sh").path
            guard let voz = try? String(contentsOfFile: rutaVoz, encoding: .utf8),
                  let mapa = try? String(contentsOfFile: rutaMapa, encoding: .utf8),
                  let construccion = try? String(contentsOfFile: rutaBuild, encoding: .utf8) else {
                suite.expect(false, "deben poder leerse los fuentes de voz, Mapa y build.sh desde la raíz del repo")
                return
            }
            suite.expect(voz.contains("await Task { await MapaService.shared.encargar(encargo) }.value"),
                         "la ruta de voz debe esperar a que MapaService tramite el encargo")
            suite.expect(!voz.contains("El orquestador por voz aún no está en Openbar"),
                         "la ruta de voz debe haber retirado el aviso provisional")
            suite.expect(mapa.contains("func encargar(_ dicho: String) async -> EncargoVoz"),
                         "MapaService debe exponer el envío asíncrono que devuelve EncargoVoz")
            suite.expect(mapa.contains("let fuera = avisos.fuera(de: encargos)")
                         && mapa.contains(".completar(encargos, fuera: fuera, token: token)")
                         && mapa.contains("guard !revisando else { return }"),
                         "MapaService pide por id los seguidos fuera de los 20, una revisión a la vez")
            suite.expect(mapa.contains("avisos.seguir(id, ahora: Date())"),
                         "MapaService debe registrar el id enviado para seguir su resultado")
            suite.expect(mapa.contains("NotchService.shared.show(NotchNotice(event: .sessions, title: aviso.titulo"),
                         "MapaService debe mostrar el título del aviso como evento de sesiones en el notch")
            suite.expect(mapa.components(separatedBy: "revisarEncargos(estado)").count - 1 >= 2,
                         "MapaService debe revisar encargos al menos desde dos rutas")
            // Solo el código: el comentario de `vigilar` ya nombra `Task.sleep(for: intervalo)`.
            let codigo = mapa.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            let esperas = codigo.components(separatedBy: "Task.sleep(for: Self.intervalo)").count - 1
            suite.expect(esperas >= 2, "MapaService debe usar su intervalo en al menos dos esperas")
            suite.expect(codigo.components(separatedBy: "Task.sleep(").count - 1 == esperas,
                         "todas las esperas de MapaService deben usar exactamente Self.intervalo")
            suite.expect(construccion.contains("Sources/Openbar/Services/Mapa/MapaEncargo.swift"),
                         "build.sh debe incluir el fuente MapaEncargo.swift")
        }
    }

    private final class Transporte: @unchecked Sendable {
        private let cierre = NSLock()
        private var cola: [RespuestaMapa]
        private var recibidas: [URLRequest] = []
        private var agotadas = 0

        init(_ respuestas: [RespuestaMapa]) {
            cola = respuestas
        }

        var peticiones: [URLRequest] {
            cierre.lock()
            defer { cierre.unlock() }
            return recibidas
        }

        var sinGuion: Int {
            cierre.lock()
            defer { cierre.unlock() }
            return agotadas
        }

        func pedir(_ p: URLRequest) -> RespuestaMapa {
            cierre.lock()
            defer { cierre.unlock() }
            recibidas.append(p)
            guard !cola.isEmpty else {
                agotadas += 1
                return .sinRespuesta
            }
            return cola.removeFirst()
        }
    }

    private final class Caja: @unchecked Sendable {
        private let cierre = NSLock()
        private var valor: EncargoVoz?

        func guardar(_ resultado: EncargoVoz) {
            cierre.lock()
            defer { cierre.unlock() }
            valor = resultado
        }

        func leer() -> EncargoVoz? {
            cierre.lock()
            defer { cierre.unlock() }
            return valor
        }
    }

    private static func esperar(_ trabajo: @escaping @Sendable () async -> EncargoVoz) -> EncargoVoz? {
        let caja = Caja()
        let semaforo = DispatchSemaphore(value: 0)
        let tarea = Task.detached {
            caja.guardar(await trabajo())
            semaforo.signal()
        }
        guard semaforo.wait(timeout: .now() + 5) == .success else {
            tarea.cancel()
            return nil
        }
        return caja.leer()
    }

    private final class CajaConsulta: @unchecked Sendable {
        var valor: (encargos: [MapaEncargo], olvidar: [String])?
    }

    private static func esperarConsulta(
        _ trabajo: @escaping @Sendable () async -> (encargos: [MapaEncargo], olvidar: [String])
    ) -> (encargos: [MapaEncargo], olvidar: [String])? {
        let caja = CajaConsulta()
        let semaforo = DispatchSemaphore(value: 0)
        let tarea = Task.detached {
            caja.valor = await trabajo()
            semaforo.signal()
        }
        guard semaforo.wait(timeout: .now() + 5) == .success else {
            tarea.cancel()
            return nil
        }
        return caja.valor
    }

    private static func fixture(_ fichero: String) -> Data {
        (try? Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/mapa/\(fichero)"))) ?? Data()
    }

    private static func comprobarPeticiones(_ t: Transporte, total: Int, post: Int, suite: TestSuite) {
        let peticiones = t.peticiones
        suite.expect(peticiones.count == total,
                     "debe haber exactamente \(total) peticiones; hubo \(peticiones.count)")
        suite.expect(peticiones.filter { $0.httpMethod == "POST" }.count == post,
                     "debe haber exactamente \(post) POST, sin reenvíos")
        suite.expect(t.sinGuion == 0, "ninguna petición debe agotar el guion de respuestas del transporte falso")
    }

    private static func cuerpo(_ peticion: URLRequest) -> [String: Any]? {
        guard let datos = peticion.httpBody else { return nil }
        return (try? JSONSerialization.jsonObject(with: datos)) as? [String: Any]
    }

    private static func instantanea(_ cuerpo: [String: Any]) -> NSArray? {
        guard let cadena = cuerpo["instantanea"] as? String else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(cadena.utf8))) as? NSArray
    }

    private static func estado(tipo: String = "claude", permisos: String = "default",
                               sinOrquestador: Bool = false, desconectado: Bool = false, encargos: String? = nil) -> Data {
        // 12-12: tras el apagón, el Mapa daba el orquestador muerto así: sin tipo y «desconectada».
        let superiores = desconectado ? """
        {"id":"orq-1","nombre":"Orquestador","nivel":"area","estado":"desconectada"},
        """ : sinOrquestador ? "" : """
        {"id":"orq-1","tipo":"\(tipo)","pid":4242,"nombre":"Aina","nivel":"central","modo_permisos":"\(permisos)"},
        {"id":"area-1","tipo":"codex","nivel":"area","modo_permisos":"default"},
        """
        let lista = encargos.map { ",\"encargos\":\($0)" } ?? ""
        return Data("""
        {"nodos":[\(superiores){"id":"delegada-1","tipo":"claude","nivel":"delegada","padre":"orq-1","modo_permisos":"default"}]\(lista)}
        """.utf8)
    }

    private static func respuesta(_ resultado: String, estado: String) -> Data {
        Data("""
        {"resultado":"\(resultado)","encargo":{"id":"E-1a2b3c4d","destino":"orq-1","texto":"…","creado":"2026-12-11T10:00:00+00:00","estado":"\(estado)","resultado":null,"terminado_en":null}}
        """.utf8)
    }
}
