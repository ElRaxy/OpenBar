// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// 12-12 (diagnóstico de la voz, propuesta 4): las órdenes seguras que caían en claude, frase a frase.
enum AssistantMoreRoutesTests {
    static func run(_ suite: TestSuite) {
        suite.run("assistant: rutasSegurasPorFrase") { rutasSegurasPorFrase(suite) }
        suite.run("assistant: preguntasQueSiguenEnClaude") { preguntasQueSiguenEnClaude(suite) }
        suite.run("assistant: horaLocalYPorCiudad") { horaLocalYPorCiudad(suite) }
        suite.run("assistant: numerosCompuestos") { numerosCompuestos(suite) }
        suite.run("assistant: lasDeAntesSiguenIgual") { lasDeAntesSiguenIgual(suite) }
        suite.run("assistant: papeleraSoloExplica") { papeleraSoloExplica(suite) }
        suite.run("assistant: temporizadorConTiemposHablados") { temporizadorConTiemposHablados(suite) }
    }

    private static func interpretar(_ frase: String) -> Interpretacion {
        Asistente.interpretar(frase, atajos: .init())
    }

    private static let youtube = "https://www.youtube.com"

    // 13-12: «una hora y media» se partía por « y » y acababa en claude.
    static func temporizadorConTiemposHablados(_ suite: TestSuite) {
        let casos: [(String, Int)] = [
            ("pon un temporizador de una hora y media", 90),
            ("temporizador de hora y cuarto", 75),
            ("pon un temporizador de media hora", 30),
            ("pon un temporizador de tres cuartos de hora", 45),
            ("pon un temporizador de 90 minutos", 90),
            ("Pon un temporizador de dos horas y media", 150),
            ("temporizador de un cuarto de hora", 15),
        ]
        for (frase, minutos) in casos {
            let obtenido = interpretar(frase)
            suite.expect(obtenido == .acciones([.temporizador(minutos: minutos)]),
                         "«\(frase)» → temporizador de \(minutos) min; obtuvo \(obtenido)")
        }
        suite.expect(NumeroHablado.compactar("a las 9 y media") == "a las 9:30", "la hora del reloj sigue siendo hora")
        suite.expect(NumeroHablado.compactar("una hora y media") == "90 minutos", "una hora y media son 90 minutos")
    }

    static func rutasSegurasPorFrase(_ suite: TestSuite) {
        let casos: [(String, [AccionAsistente])] = [
            ("Pon YouTube", [.abrirWeb(youtube)]),
            ("Ve a YouTube", [.abrirWeb(youtube)]),
            ("vete a Gmail", [.abrirWeb("https://mail.google.com")]),
            ("llévame a marca.es", [.abrirWeb("https://marca.es")]),
            ("Abre la calculadora", [.abrirApp("calculadora")]),
            ("Abre los ajustes", [.abrirApp("Ajustes del Sistema")]),
            ("Abre la configuración del sistema", [.abrirApp("Ajustes del Sistema")]),
            ("abre las preferencias del sistema", [.abrirApp("Ajustes del Sistema")]),
            ("abre la app de Notas", [.abrirApp("Notas")]),
            ("Pon el volumen a la mitad", [.ajuste(.volumen(.fijar(50)))]),
            ("volumen al medio", [.ajuste(.volumen(.fijar(50)))]),
            ("Sube el volumen al treinta y cinco", [.ajuste(.volumen(.fijar(35)))]),
            ("baja el brillo al cuarenta y cinco", [.ajuste(.brillo(.fijar(45)))]),
            ("Minimiza la ventana", [.minimizar(.delante)]),
            ("minimiza esto", [.minimizar(.delante)]),
            ("minimiza Safari", [.minimizar(.app("safari"))]),
            ("¿Qué hora es?", [.hora(ciudad: nil)]),
            ("¿Qué hora es en Tokio?", [.hora(ciudad: "tokio")]),
            ("Qué horas en Tokio", [.hora(ciudad: "tokio")]),
            ("dime la hora en Nueva York", [.hora(ciudad: "nueva york")]),
            ("¿Qué hora es en El Cairo?", [.hora(ciudad: "el cairo")]),
            ("¿Qué día es hoy?", [.fecha]),
            ("a qué día estamos", [.fecha]),
            ("Busca en YouTube música lofi", [.abrirWeb(youtube + "/results?search_query=m%C3%BAsica%20lofi")]),
            ("busca lofi en YouTube", [.abrirWeb(youtube + "/results?search_query=lofi")]),
            ("Abre YouTube y busca lofi", [.abrirWeb(youtube + "/results?search_query=lofi")]),
            ("Pon un temporizador de 5 minutos", [.temporizador(minutos: 5)]),
            ("pon un temporizador de cinco minutos", [.temporizador(minutos: 5)]),
            ("temporizador de media hora", [.temporizador(minutos: 30)]),
            ("pon un temporizador de una hora", [.temporizador(minutos: 60)]),
            ("pon un temporizador de treinta y cinco minutos", [.temporizador(minutos: 35)]),
            ("pon una cuenta atrás de 2 horas", [.temporizador(minutos: 120)]),
            ("Haz una captura de pantalla", [.captura]),
            ("hazme un pantallazo", [.captura]),
            ("captura la pantalla", [.captura]),
            ("Vacía la papelera", [.ajuste(.vaciarPapelera)]),
            ("qué hora es y qué día es", [.hora(ciudad: nil), .fecha]),
        ]
        for (frase, esperado) in casos {
            let obtenido = interpretar(frase)
            suite.expect(obtenido == .acciones(esperado), "«\(frase)» → \(esperado); obtuvo \(obtenido)")
            if case .local = RutaAsistente.elegir(frase, atajos: .init(), appExiste: { _ in true }) {} else {
                suite.expect(false, "«\(frase)» va por la ruta local")
            }
        }
    }

    static func preguntasQueSiguenEnClaude(_ suite: TestSuite) {
        for frase in ["¿Qué hora es en Villarriba?", "¿Qué tiempo hace mañana en Madrid?", "¿Cuánto es 15 por 7?",
                      "Traduce buenos días al inglés", "¿qué hora es mejor para correr?", "pon un temporizador",
                      "temporizador de cero minutos", "cuánto falta para las ocho"] {
            suite.expect(RutaAsistente.elegir(frase, atajos: .init(), appExiste: { _ in false }) == .claude,
                         "«\(frase)» sigue yendo a claude")
        }
    }

    static func horaLocalYPorCiudad(_ suite: TestSuite) {
        let madrid = TimeZone(identifier: "Europe/Madrid")!
        // 12-12-2026 13:05 UTC = 14:05 en Madrid, 22:05 en Tokio.
        let mediodia = Date(timeIntervalSince1970: 1_797_080_700)
        suite.expect(HoraPorVoz.responder(.hora(ciudad: nil), ahora: mediodia, zonaLocal: madrid) == "Son las 14:05",
                     "la hora de aquí; obtuvo \(HoraPorVoz.responder(.hora(ciudad: nil), ahora: mediodia, zonaLocal: madrid) ?? "nil")")
        suite.expect(HoraPorVoz.responder(.hora(ciudad: "tokio"), ahora: mediodia, zonaLocal: madrid) == "En Tokio son las 22:05",
                     "la de Tokio, mismo día")
        suite.expect(HoraPorVoz.responder(.fecha, ahora: mediodia, zonaLocal: madrid) == "Hoy es sábado, 12 de diciembre de 2026",
                     "la fecha de hoy; obtuvo \(HoraPorVoz.responder(.fecha, ahora: mediodia, zonaLocal: madrid) ?? "nil")")
        let noche = mediodia.addingTimeInterval(7 * 3600)
        suite.expect(HoraPorVoz.responder(.hora(ciudad: "tokio"), ahora: noche, zonaLocal: madrid) == "En Tokio son las 05:05 del domingo",
                     "si allí ya es otro día, lo dice")
        let madrugada = mediodia.addingTimeInterval(-10 * 3600)
        suite.expect(HoraPorVoz.responder(.hora(ciudad: "nueva york"), ahora: madrugada, zonaLocal: madrid)
                     == "En Nueva York son las 22:05 del viernes", "y hacia atrás")
        suite.expect(HoraPorVoz.responder(.hora(ciudad: "villarriba"), ahora: mediodia, zonaLocal: madrid) == nil,
                     "una ciudad fuera de la tabla no se inventa")
        suite.expect(HoraPorVoz.ciudades.values.allSatisfy { TimeZone(identifier: $0.zona) != nil },
                     "todas las zonas de la tabla existen")
    }

    static func numerosCompuestos(_ suite: TestSuite) {
        let casos = [
            ("Sube el volumen al treinta y cinco", "Sube el volumen al 35"),
            ("volumen al Noventa Y Nueve", "volumen al 99"),
            ("a las 9 y media", "a las 9:30"),
            ("a la una y cuarto", "a la 1:15"),
            ("abre Notas y escribe pan y leche", "abre Notas y escribe pan y leche"),
            ("pon música y sube el volumen", "pon música y sube el volumen"),
            ("veinte y cinco", "veinte y cinco"),
        ]
        for (frase, esperado) in casos {
            suite.expect(NumeroHablado.compactar(frase) == esperado, "«\(frase)» → «\(esperado)»; obtuvo «\(NumeroHablado.compactar(frase))»")
        }
        suite.expect(NumeroHablado.valor("cuarenta y dos") == 42 && NumeroHablado.valor("cinco") == 5
                     && NumeroHablado.valor("35") == 35 && NumeroHablado.valor("y") == nil
                     && NumeroHablado.valor("treinta y diez") == nil, "valor de 0 a 100 con palabras o cifras")
    }

    static func lasDeAntesSiguenIgual(_ suite: TestSuite) {
        let casos: [(String, Interpretacion)] = [
            ("Abre Safari", .acciones([.abrirApp("Safari")])),
            ("¡Abre Nótas!", .acciones([.abrirApp("Nótas")])),
            ("Pon la ventana a la izquierda", .acciones([.colocar(.delante, .izquierda)])),
            ("Pon música", .acciones([.musica(.reanudar)])),
            ("pon el volumen al 30", .acciones([.ajuste(.volumen(.fijar(30)))])),
            ("busca recetas de lentejas", .acciones([.abrirWeb("https://www.google.com/search?q=recetas%20de%20lentejas")])),
            ("abre Google y busca lofi", .acciones([.abrirWeb("https://www.google.com/search?q=lofi")])),
            ("Abre Notas y escribe pan y leche", interpretar("Abre Notas y escribe pan y leche")),
            ("Recuerda que mañana tengo dentista", .recordar("mañana tengo dentista")),
            ("volumen al máximo", .acciones([.ajuste(.volumen(.fijar(100)))])),
        ]
        for (frase, esperado) in casos {
            suite.expect(interpretar(frase) == esperado, "«\(frase)» sigue igual; obtuvo \(interpretar(frase))")
        }
        if case let .acciones(a) = interpretar("Abre Notas y escribe pan y leche"), case .manos = a.last {} else {
            suite.expect(false, "«abre Notas y escribe pan y leche» sigue siendo de manos")
        }
    }

    static func papeleraSoloExplica(_ suite: TestSuite) {
        let efectos = EfectosFingidos()
        let texto = AjustesPorVoz.aplicar(.vaciarPapelera, con: efectos)
        suite.expect(texto.contains("no lo hago") && efectos.llamadas.isEmpty, "vaciar la papelera no toca nada y lo dice")
    }
}
