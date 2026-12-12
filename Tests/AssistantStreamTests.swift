// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// 12-12 (diagnóstico de la voz, propuesta 6): la respuesta de `claude -p` se pinta según llega. La salida grabada
/// (`Tests/Fixtures/claude-stream-pregunta.jsonl`) es una llamada real con los flags del asistente, sin la línea
/// `init` y con los ids cambiados por «x».
enum AssistantStreamTests {
    static func run(_ suite: TestSuite) {
        suite.run("assistant: flujoGrabado") { flujoGrabado(suite) }
        suite.run("assistant: flujoATrozos") { flujoATrozos(suite) }
        suite.run("assistant: flujoSinParcialesErroresYCola") { flujoSinParcialesErroresYCola(suite) }
        suite.run("assistant: parcialFiltraLlamadas") { parcialFiltraLlamadas(suite) }
        suite.run("assistant: flujoCableado") { flujoCableado(suite) }
    }

    private static var grabada: Data {
        (try? Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/claude-stream-pregunta.jsonl"))) ?? Data()
    }

    private static let esperados: [FlujoClaude.Evento] = [
        .parcial("15 por 7 es "), .parcial("15 por 7 es 105."), .fin(texto: "15 por 7 es 105.", error: false),
    ]

    static func flujoGrabado(_ suite: TestSuite) {
        suite.expect(!grabada.isEmpty, "la salida grabada existe")
        var flujo = FlujoClaude()
        let eventos = flujo.leer(grabada) + flujo.cerrar()
        suite.expect(eventos == esperados, "dos trozos de texto y el result, sin el ruido; obtuvo \(eventos)")
        suite.expect(flujo.terminado && flujo.texto == "15 por 7 es 105.", "acaba con el result")
        suite.expect(PreguntaRapida.respuesta(salida: "15 por 7 es 105.", codigo: 0) == "15 por 7 es 105.", "la caja enseña el result")
    }

    /// La tubería entrega trozos de cualquier tamaño, también a mitad de una línea o de un carácter.
    static func flujoATrozos(_ suite: TestSuite) {
        for tamano in [1, 7, 64, 333] {
            var flujo = FlujoClaude()
            var eventos: [FlujoClaude.Evento] = []
            var inicio = grabada.startIndex
            while inicio < grabada.endIndex {
                let fin = grabada.index(inicio, offsetBy: tamano, limitedBy: grabada.endIndex) ?? grabada.endIndex
                eventos += flujo.leer(grabada[inicio..<fin])
                inicio = fin
            }
            eventos += flujo.cerrar()
            suite.expect(eventos == esperados, "a trozos de \(tamano) bytes, lo mismo; obtuvo \(eventos)")
        }
    }

    static func flujoSinParcialesErroresYCola(_ suite: TestSuite) {
        let asistente = #"{"type":"assistant","message":{"content":[{"type":"text","text":"Good "},{"type":"text","text":"morning."}]}}"#
        let resultado = #"{"type":"result","subtype":"success","is_error":false,"result":"Good morning."}"#
        var flujo = FlujoClaude()
        suite.expect(flujo.leer(Data((asistente + "\n").utf8)) == [.parcial("Good morning.")],
                     "sin mensajes parciales, el mensaje entero")
        // La última línea sin salto llega al cerrar la salida.
        suite.expect(flujo.leer(Data(resultado.utf8)).isEmpty && flujo.cerrar() == [.fin(texto: "Good morning.", error: false)],
                     "una línea sin salto final se lee al cerrar")
        suite.expect(flujo.leer(Data((#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"más"}}}"# + "\n").utf8)).isEmpty,
                     "después del result no se pinta nada más")

        var conError = FlujoClaude()
        let error = #"{"type":"result","subtype":"error_during_execution","is_error":true,"result":""}"# + "\n"
        suite.expect(conError.leer(Data(error.utf8)) == [.fin(texto: "", error: true)], "un result con error")
        suite.expect(PreguntaRapida.respuesta(salida: "", codigo: 1) == nil, "y la caja dice que no hubo respuesta")
        var sinTipo = FlujoClaude()
        suite.expect(sinTipo.leer(Data((#"{"subtype":"success","result":"x"}"# + "\nno es json\n\n").utf8)).isEmpty,
                     "lo que no es del protocolo se ignora")
    }

    static func parcialFiltraLlamadas(_ suite: TestSuite) {
        suite.expect(PreguntaRapida.parcial("Voy a mirarlo <invoke name=\"Bash\">") == "Voy a mirarlo",
                     "a medias no se enseña una llamada a herramienta escrita como texto")
        suite.expect(PreguntaRapida.parcial("<function_calls>") == nil && PreguntaRapida.parcial("  ") == nil, "ni nada vacío")
        suite.expect(PreguntaRapida.parcial("**Hola**, Alex") == "Hola, Alex", "sin markdown")
        let largo = String(repeating: "a", count: 250)
        suite.expect(PreguntaRapida.parcial(largo)?.count == 200, "con el tope de la respuesta")
        suite.expect(PreguntaRapida.respuesta(salida: "Voy <invoke name=\"Bash\">", codigo: 0) == "No puedo hacerlo desde aquí: pídeselo al orquestador",
                     "y la respuesta final mantiene el filtro de <invoke")
    }

    static func flujoCableado(_ suite: TestSuite) {
        let servicio = (try? String(contentsOfFile: "Sources/Openbar/Services/Assistant/AssistantVoiceService.swift", encoding: .utf8)) ?? ""
        suite.expect(PreguntaRapida.argumentos("x").contains("--include-partial-messages")
                     && MiraEsto.argumentos("x", imagen: "/tmp/a.jpg").contains("stream-json"), "las dos llamadas piden stream-json")
        suite.expect(servicio.contains("readabilityHandler") && !servicio.contains("String(contentsOf: salida"),
                     "lee la tubería según llega; ya no espera a un fichero al salir")
        suite.expect(servicio.contains("case let .fin(texto, error):\n                responderClaude(llamada, salida: texto, codigo: error ? 1 : 0)"),
                     "la línea result pinta la respuesta sin esperar a que salga el proceso")
        suite.expect(servicio.contains("guard !llamada.conImagen, let visible = PreguntaRapida.parcial(texto) else { continue }"),
                     "«mira esto» no se pinta a trozos (su última línea es la zona)")
    }
}
