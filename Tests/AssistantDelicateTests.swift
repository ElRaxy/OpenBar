// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// 12-12 (diagnóstico de la voz, propuesta 5): cerrar apps y ventanas, wifi, bluetooth, música, recordatorios, alarmas
/// y AirDrop. Nada se hace sin un Sí; los efectos son un doble que solo apunta, nada cierra ni toca el wifi de verdad.
enum AssistantDelicateTests {
    static func run(_ suite: TestSuite) {
        suite.run("assistant: delicadasPorFrase") { delicadasPorFrase(suite) }
        suite.run("assistant: delicadasSoloConUnSi") { delicadasSoloConUnSi(suite) }
        suite.run("assistant: delicadasPlazoEIslaCerrada") { delicadasPlazoEIslaCerrada(suite) }
        suite.run("assistant: delicadasSinNadaQuePreguntar") { delicadasSinNadaQuePreguntar(suite) }
        suite.run("assistant: delicadasPreguntasClaras") { delicadasPreguntasClaras(suite) }
        suite.run("assistant: cuandoSeResuelve") { cuandoSeResuelve(suite) }
        suite.run("assistant: aLasOchoSegunLaHora") { aLasOchoSegunLaHora(suite) }
        suite.run("assistant: delicadasCableado") { delicadasCableado(suite) }
    }

    private static func interpretar(_ frase: String) -> Interpretacion {
        Asistente.interpretar(frase, atajos: .init())
    }

    static func delicadasPorFrase(_ suite: TestSuite) {
        let casos: [(String, AccionDelicada)] = [
            ("Cierra Safari", .cerrarApp("Safari")),
            ("Cierra Spotify", .cerrarApp("Spotify")),
            ("cierra la app de Notas", .cerrarApp("Notas")),
            ("sal de WhatsApp", .cerrarApp("WhatsApp")),
            ("Cierra la ventana", .cerrarVentana(.delante)),
            ("cierra esta ventana", .cerrarVentana(.delante)),
            ("cierra la ventana de Safari", .cerrarVentana(.app("safari"))),
            ("Pon Bad Bunny en Spotify", .musica(consulta: "Bad Bunny", app: .spotify)),
            ("pon Rosalía en Apple Music", .musica(consulta: "Rosalía", app: .appleMusic)),
            ("Apaga el wifi", .wifi(false)),
            ("enciende el Wi-Fi", .wifi(true)),
            ("Activa el bluetooth", .bluetooth(true)),
            ("apaga el bluetooth", .bluetooth(false)),
            ("Recuérdame mañana llamar a mamá", .recordatorio(titulo: "llamar a mamá", cuando: CuandoHablado(dia: .manana))),
            ("recuérdame mañana a las 9 llamar a mamá",
             .recordatorio(titulo: "llamar a mamá", cuando: CuandoHablado(dia: .manana, hora: 9))),
            ("recuérdame comprar pan y leche", .recordatorio(titulo: "comprar pan y leche", cuando: CuandoHablado())),
            ("recuérdame en 10 minutos sacar la ropa", .recordatorio(titulo: "sacar la ropa", cuando: CuandoHablado(enMinutos: 10))),
            ("recuérdame el lunes a las 9 y media ir al médico",
             .recordatorio(titulo: "ir al médico", cuando: CuandoHablado(dia: .semana(2), hora: 9, minuto: 30))),
            ("recuérdame que mañana por la tarde tengo dentista",
             .recordatorio(titulo: "tengo dentista", cuando: CuandoHablado(dia: .manana, franja: .tarde))),
            ("Pon una alarma a las 8", .alarma(CuandoHablado(hora: 8))),
            ("ponme una alarma a las 7 y media", .alarma(CuandoHablado(hora: 7, minuto: 30))),
            ("despiértame a las 7 de la mañana", .alarma(CuandoHablado(hora: 7, franja: .manana))),
            ("pon una alarma mañana a las 6:45", .alarma(CuandoHablado(dia: .manana, hora: 6, minuto: 45))),
            ("pon una alarma en 20 minutos", .alarma(CuandoHablado(enMinutos: 20))),
            ("mándale esto por AirDrop", .airdrop),
            ("comparte el último fichero de Descargas por AirDrop", .airdrop),
        ]
        for (frase, esperado) in casos {
            let obtenido = interpretar(frase)
            suite.expect(obtenido == .acciones([.delicada(esperado)]), "«\(frase)» → \(esperado); obtuvo \(obtenido)")
        }
        for frase in ["cierra sesión", "pon una alarma", "recuérdame", "cierra el Mac", "apaga el Mac"] {
            suite.expect(RutaAsistente.elegir(frase, atajos: .init(), appExiste: { _ in true }) == .claude,
                         "«\(frase)» no es una orden delicada")
        }
        let atajo = Asistente.interpretar("cuando diga a dormir, apaga el wifi", atajos: .init())
        suite.expect(atajo == .ensenar(frase: "a dormir", [.delicada(.wifi(false))]),
                     "se puede enseñar como atajo, y al usarlo vuelve a preguntar (el servicio no distingue el origen)")
    }

    static let todas: [AccionDelicada] = [
        .cerrarApp("Safari"), .cerrarVentana(.delante), .musica(consulta: "Bad Bunny", app: .spotify), .wifi(false),
        .bluetooth(true), .recordatorio(titulo: "llamar a mamá", cuando: CuandoHablado(dia: .manana, hora: 9)),
        .alarma(CuandoHablado(hora: 8)), .airdrop,
    ]

    private static func modelo(_ efectos: EfectosDelicadosFingidos, ahora: @escaping () -> Date = { reloj })
        -> DelicadasConConfirmacion<EfectosDelicadosFingidos> {
        DelicadasConConfirmacion(efectos: efectos, reloj: ahora, calendario: madrid)
    }

    private static func ejecutar(_ m: DelicadasConConfirmacion<EfectosDelicadosFingidos>,
                                 _ r: ResueltaDelicada) -> (texto: String, hecho: Bool) {
        let hecho = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var resultado = (texto: "", hecho: false)
        nonisolated(unsafe) let modelo = m
        Task.detached {
            resultado = await modelo.ejecutar(r)
            hecho.signal()
        }
        _ = hecho.wait(timeout: .now() + 5)
        return resultado
    }

    /// AC3: cada orden delicada pregunta antes; un No no hace nada; un Sí hace una sola cosa, una sola vez.
    static func delicadasSoloConUnSi(_ suite: TestSuite) {
        for accion in todas {
            let efectos = EfectosDelicadosFingidos()
            let m = modelo(efectos)
            guard case let .preguntar(id, pregunta, _) = m.preparar(accion) else {
                suite.expect(false, "\(accion) pregunta antes de hacer nada")
                continue
            }
            suite.expect(efectos.hechos.isEmpty && !pregunta.isEmpty, "\(accion): preguntar no toca nada")
            suite.expect(m.responder(id, si: false) == .decir(MensajeManos.no) && efectos.hechos.isEmpty,
                         "\(accion): con un No no se hace nada")
            suite.expect(m.responder(id, si: true) == .ignorar, "\(accion): un Sí después del No no vale")
            guard case let .preguntar(otro, _, _) = m.preparar(accion), case let .actuar(resuelta) = m.responder(otro, si: true) else {
                suite.expect(false, "\(accion): con un Sí a tiempo se hace")
                continue
            }
            suite.expect(efectos.hechos.isEmpty, "\(accion): responder no ejecuta por su cuenta")
            let resultado = ejecutar(m, resuelta)
            suite.expect(efectos.hechos.count == 1 && resultado.hecho, "\(accion): el Sí hace una cosa; hizo \(efectos.hechos)")
            suite.expect(m.responder(otro, si: true) == .ignorar, "\(accion): el mismo Sí no vale dos veces")
            suite.expect(otro >= 1_000_000, "los ids no se cruzan con los de las manos")
        }
    }

    static func delicadasPlazoEIslaCerrada(_ suite: TestSuite) {
        var ahora = reloj
        let efectos = EfectosDelicadosFingidos()
        let m = modelo(efectos, ahora: { ahora })
        guard case let .preguntar(id, _, _) = m.preparar(.wifi(false)) else { return suite.expect(false, "pregunta") }
        ahora = reloj.addingTimeInterval(14.9)
        suite.expect(m.vencer() == nil, "a los 14,9 s la pregunta sigue")
        ahora = reloj.addingTimeInterval(15)
        suite.expect(m.vencer() == MensajeManos.sinRespuesta && m.responder(id, si: true) == .ignorar && efectos.hechos.isEmpty,
                     "a los 15 s vence y un Sí tardío no hace nada")
        ahora = reloj
        guard case let .preguntar(otro, _, _) = m.preparar(.wifi(false)) else { return suite.expect(false, "pregunta") }
        ahora = reloj.addingTimeInterval(15)
        suite.expect(m.responder(otro, si: true) == .decir(MensajeManos.sinRespuesta) && efectos.hechos.isEmpty,
                     "un Sí justo a los 15 s no actúa")
        ahora = reloj
        guard case let .preguntar(tercero, _, _) = m.preparar(.cerrarApp("Safari")) else { return suite.expect(false, "pregunta") }
        suite.expect(m.cerrar(tercero) == MensajeManos.cerrada && m.responder(tercero, si: true) == .ignorar && efectos.hechos.isEmpty,
                     "si la isla quita la pregunta, no se hace nada")
        suite.expect(m.cerrar(tercero) == nil && m.cerrar(42) == nil, "cerrar otra o la misma dos veces no dice nada")
    }

    static func delicadasSinNadaQuePreguntar(_ suite: TestSuite) {
        let efectos = EfectosDelicadosFingidos()
        let m = modelo(efectos)
        efectos.wifi = false
        suite.expect(m.preparar(.wifi(false)) == .decir("El wifi ya está apagado"), "no pregunta lo que ya está hecho")
        efectos.wifi = nil
        suite.expect(m.preparar(.wifi(true)) == .decir(MensajeDelicada.sinWifi), "sin tarjeta wifi, lo dice")
        efectos.blueutil = false
        suite.expect(m.preparar(.bluetooth(false)) == .decir(MensajeDelicada.sinBluetooth), "sin blueutil, lo dice sin preguntar")
        efectos.permiso = .denegado
        suite.expect(m.preparar(.alarma(CuandoHablado(hora: 8))) == .decir(MensajeDelicada.sinRecordatorios),
                     "sin permiso de Recordatorios, lo dice")
        suite.expect(m.preparar(.cerrarApp("Pages")) == .decir(MensajeVentana.noEncuentro("Pages")), "una app que no está abierta")
        efectos.abiertas.append(AppAbierta(pid: 9, nombre: "Safari Technology Preview"))
        if case .decir(let texto) = m.preparar(.cerrarApp("safar")) {
            suite.expect(texto.contains("no cierro nada"), "si el nombre es ambiguo no cierra nada: \(texto)")
        } else { suite.expect(false, "ambigua no pregunta") }
        efectos.instaladas = []
        suite.expect(m.preparar(.musica(consulta: "x", app: .spotify)) == .decir("No tengo Spotify instalada"), "sin Spotify")
        efectos.descarga = nil
        suite.expect(m.preparar(.airdrop) == .decir(MensajeDelicada.descargasVacia), "sin nada en Descargas")
        efectos.ventanaDelante = .fallo(MensajeVentana.sinDelante)
        suite.expect(m.preparar(.cerrarVentana(.delante)) == .decir(MensajeVentana.sinDelante), "sin ventana delante")
        suite.expect(efectos.hechos.isEmpty && m.pendiente == nil, "nada de esto deja una pregunta ni toca nada")
    }

    static func delicadasPreguntasClaras(_ suite: TestSuite) {
        let efectos = EfectosDelicadosFingidos()
        let m = modelo(efectos)
        func pregunta(_ a: AccionDelicada) -> (String, Bool) {
            if case let .preguntar(_, p, grave) = m.preparar(a) { return (p, grave) }
            return ("", false)
        }
        let wifi = pregunta(.wifi(false))
        suite.expect(wifi.0 == "¿Apago el wifi? Se cortarán Remote Control y el Telegram del Orquestador" && wifi.1,
                     "apagar el wifi dice qué se corta y avisa")
        efectos.wifi = false
        suite.expect(pregunta(.wifi(true)) == ("¿Enciendo el wifi?", false), "encenderlo no es grave")
        suite.expect(pregunta(.cerrarApp("safari")) == ("¿Cierro Safari? Si tiene algo sin guardar, te lo preguntará", true),
                     "cerrar dice la app por su nombre")
        suite.expect(pregunta(.cerrarVentana(.delante)).0 == "¿Cierro la ventana de Notas? Si tiene algo sin guardar, te lo preguntará",
                     "la ventana, con su app")
        suite.expect(pregunta(.bluetooth(false)).0.contains("teclado") && pregunta(.bluetooth(false)).1, "el bluetooth avisa del teclado")
        suite.expect(pregunta(.musica(consulta: "Bad Bunny", app: .spotify)).0 == "¿Busco «Bad Bunny» en Spotify? Se abrirá Spotify con los resultados",
                     "la música dice qué y dónde")
        suite.expect(pregunta(.recordatorio(titulo: "llamar a mamá", cuando: CuandoHablado(dia: .manana, hora: 9))).0
                     == "¿Creo el recordatorio «llamar a mamá» para mañana a las 9:00?", "el recordatorio dice qué y cuándo")
        suite.expect(pregunta(.recordatorio(titulo: "comprar pan", cuando: CuandoHablado())).0
                     == "¿Creo el recordatorio «comprar pan» en Recordatorios, sin hora?", "sin hora, lo dice")
        suite.expect(pregunta(.alarma(CuandoHablado(hora: 8))).0
                     == "¿Pongo una alarma hoy a las 20:00? Será un recordatorio con aviso en Recordatorios", "la alarma, cuándo y cómo")
        suite.expect(pregunta(.airdrop).0 == "¿Abro AirDrop para mandar «factura.pdf»? Es lo último de Descargas", "AirDrop dice qué fichero")
        guard case let .preguntar(id, _, _) = m.preparar(.musica(consulta: "Bad Bunny & Co", app: .spotify)),
              case let .actuar(r) = m.responder(id, si: true) else { return suite.expect(false, "música") }
        _ = ejecutar(m, r)
        suite.expect(efectos.hechos == ["abrir spotify:search:Bad%20Bunny%20%26%20Co"], "abre la búsqueda en Spotify; hizo \(efectos.hechos)")
        suite.expect(AppMusica.appleMusic.busqueda("Rosalía") == "music://music.apple.com/search?term=Rosal%C3%ADa",
                     "y en Música, su búsqueda")
    }

    static func cuandoSeResuelve(_ suite: TestSuite) {
        func fecha(_ c: CuandoHablado) -> String {
            guard let f = c.fecha(ahora: reloj, calendario: madrid) else { return "nil" }
            return CuandoHablado.describir(f, ahora: reloj, calendario: madrid)
        }
        // Sábado 12-12-2026, 14:05 en Madrid.
        suite.expect(fecha(CuandoHablado(hora: 8)) == "hoy a las 20:00", "«a las 8» dicho por la tarde: las 20:00")
        suite.expect(fecha(CuandoHablado(hora: 21)) == "hoy a las 21:00", "«a las 21» aún hoy")
        suite.expect(fecha(CuandoHablado(hora: 5, franja: .tarde)) == "hoy a las 17:00", "«a las 5 de la tarde»")
        suite.expect(fecha(CuandoHablado(dia: .manana)) == "mañana a las 9:00", "mañana sin hora, a las 9")
        suite.expect(fecha(CuandoHablado(dia: .manana, franja: .noche)) == "mañana a las 21:00", "mañana por la noche")
        suite.expect(fecha(CuandoHablado(dia: .semana(2), hora: 10)) == "el lunes 14 a las 10:00", "el lunes")
        suite.expect(fecha(CuandoHablado(dia: .semana(7))) == "el sábado 19 a las 9:00", "el sábado, siendo sábado: el siguiente")
        suite.expect(fecha(CuandoHablado(dia: .hoy, hora: 9)) == "hoy a las 9:00", "con «hoy» explícito no salta a mañana")
        suite.expect(CuandoHablado(enMinutos: 20).fecha(ahora: reloj, calendario: madrid) == reloj.addingTimeInterval(1200), "en 20 minutos")
        suite.expect(CuandoHablado().fecha(ahora: reloj, calendario: madrid) == nil, "sin día ni hora no hay fecha")
    }

    /// 13-12: «a las 8» sin franja: entre las 8:00 y las 20:00, las 20:00 de hoy; si no, las próximas 8:00.
    static func aLasOchoSegunLaHora(_ suite: TestSuite) {
        // reloj = sábado 12-12-2026, 14:05 en Madrid.
        let horas: [(nombre: String, ahora: Date, aSecas: String, manana: String, tarde: String)] = [
            ("06:30", reloj.addingTimeInterval(-27_300), "hoy a las 8:00", "hoy a las 8:00", "hoy a las 20:00"),
            ("14:05", reloj, "hoy a las 20:00", "mañana a las 8:00", "hoy a las 20:00"),
            ("21:30", reloj.addingTimeInterval(26_700), "mañana a las 8:00", "mañana a las 8:00", "mañana a las 20:00"),
        ]
        for caso in horas {
            let m = modelo(EfectosDelicadosFingidos(), ahora: { caso.ahora })
            func pregunta(_ frase: String) -> String {
                guard case let .acciones(acciones) = interpretar(frase), acciones.count == 1,
                      case let .delicada(accion) = acciones[0],
                      case let .preguntar(_, texto, _) = m.preparar(accion) else { return "sin pregunta" }
                return texto
            }
            let alarma = { (cuando: String) in "¿Pongo una alarma \(cuando)? Será un recordatorio con aviso en Recordatorios" }
            suite.expect(pregunta("pon una alarma a las 8") == alarma(caso.aSecas),
                         "a las \(caso.nombre), «a las 8» → \(caso.aSecas); obtuvo \(pregunta("pon una alarma a las 8"))")
            suite.expect(pregunta("recuérdame a las 8 llamar a mamá") == "¿Creo el recordatorio «llamar a mamá» para \(caso.aSecas)?",
                         "a las \(caso.nombre), el recordatorio «a las 8» → \(caso.aSecas)")
            suite.expect(pregunta("pon una alarma a las 8 de la mañana") == alarma(caso.manana),
                         "a las \(caso.nombre), «de la mañana» → \(caso.manana)")
            suite.expect(pregunta("pon una alarma a las 8 de la tarde") == alarma(caso.tarde),
                         "a las \(caso.nombre), «de la tarde» → \(caso.tarde)")
            suite.expect(pregunta("pon una alarma a las 8 de la noche") == alarma(caso.tarde),
                         "a las \(caso.nombre), «de la noche» → \(caso.tarde)")
        }
        // Con día dicho, «a las 8» sigue siendo las 8:00; la hora de 24 h no se toca.
        let m = modelo(EfectosDelicadosFingidos())
        if case let .preguntar(_, texto, _) = m.preparar(.alarma(CuandoHablado(dia: .manana, hora: 8))) {
            suite.expect(texto.contains("mañana a las 8:00"), "con «mañana», las 8:00: \(texto)")
        } else { suite.expect(false, "mañana a las 8 pregunta") }
        if case let .preguntar(_, texto, _) = m.preparar(.alarma(CuandoHablado(hora: 15))) {
            suite.expect(texto.contains("hoy a las 15:00"), "«a las 15» no cambia: \(texto)")
        } else { suite.expect(false, "a las 15 pregunta") }
    }

    static func delicadasCableado(_ suite: TestSuite) {
        let leer = { (ruta: String) in (try? String(contentsOfFile: ruta, encoding: .utf8)) ?? "" }
        let servicio = leer("Sources/Openbar/Services/Assistant/AssistantVoiceService.swift")
        let efectos = leer("Sources/Openbar/Services/Assistant/AssistantDelicateEffects.swift")
        suite.expect(servicio.contains("case let .delicada(delicada):\n                // Igual que las manos: nunca sin el Sí de Alex en la isla, tampoco desde un atajo.\n                resumen.append(await confirmarDelicada(delicada))"),
                     "toda orden delicada, también la de un atajo, pasa por la pregunta")
        let ejecuciones = servicio.components(separatedBy: "delicadas.ejecutar(").count - 1
        suite.expect(ejecuciones == 1 && servicio.contains("case let .actuar(resuelta):\n            mostrar((caja ?? .escuchando).pensar())\n            let resultado = await delicadas.ejecutar(resuelta)"),
                     "el servicio solo ejecuta tras .actuar, que solo sale de un Sí")
        suite.expect(servicio.contains("if let id = esperaDelicada?.id { preguntaFuera(id) }"), "un turno nuevo o la ✕ dejan la pregunta sin respuesta")
        suite.expect(servicio.contains("if esperaDelicada?.id == id {\n            let respuesta = delicadas.responder(id, si: si)"),
                     "los botones Sí / No de la caja llegan a la pregunta delicada")
        for prohibido in ["forceTerminate", "emptyTrash", "activate(", "AXRaise", "kAXRaiseAction", "CGEvent"] {
            suite.expect(!efectos.contains(prohibido), "los efectos delicados no usan \(prohibido)")
        }
        suite.expect(efectos.contains(".terminate()") && efectos.contains("kAXCloseButtonAttribute")
                     && efectos.contains("configuracion.activates = false"), "cerrar con terminate(), la ventana por AX, abrir sin activar")
    }

    private static let reloj = Date(timeIntervalSince1970: 1_797_080_700)
    private static let madrid: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return c
    }()
}

/// El doble de los efectos delicados: lee lo que se le dice y apunta cada cosa que haría, sin hacerla.
final class EfectosDelicadosFingidos: EfectosDelicados {
    var hechos: [String] = []
    var abiertas = [AppAbierta(pid: 7, nombre: "Safari"), AppAbierta(pid: 8, nombre: "Notas")]
    var ventanaDelante = VentanaDelicada.ventana(nombre: "Notas", id: 31, pid: 8)
    var instaladas: Set<AppMusica> = [.spotify, .appleMusic]
    var wifi: Bool? = true
    var blueutil = true
    var permiso = PermisoRecordatorios.concedido
    var descarga: String? = "/Users/x/Downloads/factura.pdf"

    func appsAbiertas() -> [AppAbierta] { abiertas }
    func cerrarApp(pids: [Int32]) -> Bool { hechos.append("cerrar \(pids)"); return true }
    func ventana(_ pedida: VentanaPedida) -> VentanaDelicada { ventanaDelante }
    func cerrarVentana(id: UInt32, pid: Int32) -> Bool { hechos.append("cerrar ventana \(id)"); return true }
    func appInstalada(_ app: AppMusica) -> Bool { instaladas.contains(app) }
    func abrir(url: String) -> Bool { hechos.append("abrir \(url)"); return true }
    func wifiEncendido() -> Bool? { wifi }
    func fijarWifi(_ encendido: Bool) -> Bool { hechos.append("wifi \(encendido)"); return true }
    func bluetoothDisponible() -> Bool { blueutil }
    func fijarBluetooth(_ encendido: Bool) -> Bool { hechos.append("bluetooth \(encendido)"); return true }
    func permisoRecordatorios() -> PermisoRecordatorios { permiso }
    func crearRecordatorio(titulo: String, fecha: Date?) async -> String? { hechos.append("recordatorio \(titulo)"); return nil }
    func ultimaDescarga() -> String? { descarga }
    func airdrop(_ ruta: String) -> Bool { hechos.append("airdrop \(ruta)"); return true }
}
