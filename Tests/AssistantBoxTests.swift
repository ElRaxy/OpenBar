// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import AppKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers

enum AssistantBoxTests {
    static func run(_ suite: TestSuite) {
        suite.run("assistant: cajaFases") { cajaFases(suite) }
        suite.run("assistant: cajaBloques") { cajaBloques(suite) }
        suite.run("assistant: cajaAlto") { cajaAlto(suite) }
        suite.run("assistant: nivelVoz") { nivelVoz(suite) }
        suite.run("assistant: cajaRender") { cajaRender(suite) }
        suite.run("assistant: cajaCableado") { cajaCableado(suite) }
    }

    private static let dicho = "¿Qué hora es en Tokio?"
    private static let respuestaCorta = "En Tokio son las 03:12 del viernes."
    private static let textoError = "Sin respuesta a tiempo"
    private static var respuestaLarga: String {
        (1...40).map {
            "La frase \($0) explica que en Tokio ya es viernes y sus habitantes empiezan a preparar el nuevo día."
        }.joined(separator: " ")
    }

    private static func cajaFases(_ suite: TestSuite) {
        let inicial = CajaAsistente.escuchando
        suite.expect(inicial.fase == .escuchando, "la caja nueva empieza escuchando")
        suite.expect(inicial.dicho.isEmpty, "la caja nueva no contiene palabras oídas")
        suite.expect(inicial.texto == nil, "la caja nueva no contiene un resultado")

        let anterior = inicial.oido("Pregunta anterior").responder("Resultado anterior")
        let copiaAnterior = anterior
        let oida = anterior.oido(" \n\t\(dicho)\n ")
        suite.expect(oida.fase == anterior.fase, "oír conserva la fase anterior")
        suite.expect(oida.dicho == dicho, "oír recorta los espacios y saltos de línea exteriores")
        suite.expect(oida.texto == anterior.texto, "oír conserva el resultado anterior")
        suite.expect(anterior == copiaAnterior, "oír no modifica la caja original")
        suite.expect(anterior.oido(" \n\t ").dicho.isEmpty, "oír solo espacios deja el dicho vacío")

        let base = inicial.oido(dicho).responder("Resultado anterior")
        let transiciones: [(nombre: String, aplicar: (CajaAsistente) -> CajaAsistente,
                            fase: CajaAsistente.Fase, texto: String?)] = [
            ("transcribir", { $0.transcribir() }, .transcribiendo, nil),
            ("pensar", { $0.pensar() }, .pensando, nil),
            ("mirar", { $0.mirar() }, .mirando, nil),
            ("responder", { $0.responder(respuestaCorta) }, .respuesta, respuestaCorta),
            ("hecho", { $0.hecho("Orden completada") }, .hecho, "Orden completada"),
            ("avisar", { $0.avisar("Falta permiso de pantalla") }, .aviso, "Falta permiso de pantalla"),
            ("fallo", { $0.fallo(textoError) }, .error, textoError)
        ]
        for transicion in transiciones {
            let copia = base
            let nueva = transicion.aplicar(base)
            suite.expect(nueva.fase == transicion.fase, "\(transicion.nombre) establece su fase")
            suite.expect(nueva.dicho == dicho, "\(transicion.nombre) conserva lo dicho")
            suite.expect(nueva.texto == transicion.texto, "\(transicion.nombre) establece o borra el resultado")
            suite.expect(base == copia, "\(transicion.nombre) no modifica la caja original")
        }

        let fases: [(caja: CajaAsistente, trabajando: Bool, rotulo: String,
                     simbolo: String, anuncio: String, plazo: TimeInterval)] = [
            (inicial, true, "Te escucho", "waveform", "Te escucho", 600),
            (base.transcribir(), true, "Transcribiendo…", "waveform", "Transcribiendo…", 600),
            (base.pensar(), true, "Pensando…", "sparkles", "Pensando…", 600),
            (base.mirar(), true, "Mirando la pantalla…", "eye", "Mirando la pantalla…", 600),
            (base.responder(respuestaCorta), false, "Asistente", "sparkles", respuestaCorta, 15),
            (base.hecho("Orden completada"), false, "Hecho", "checkmark", "Orden completada", 8),
            (base.avisar("Falta permiso de pantalla"), false, "Asistente", "bell.fill", "Falta permiso de pantalla", 8),
            (base.fallo(textoError), false, "No ha salido", "exclamationmark.triangle.fill", textoError, 8)
        ]
        suite.expect(fases.map { $0.caja.fase } == CajaAsistente.Fase.allCases,
                     "se comprueban las ocho fases en el orden del modelo")
        for caso in fases {
            let nombre = caso.caja.fase.rawValue
            suite.expect(caso.caja.trabajando == caso.trabajando, "\(nombre) indica si sigue trabajando")
            suite.expect(caso.caja.rotulo == caso.rotulo, "\(nombre) muestra su rótulo exacto")
            suite.expect(caso.caja.simbolo == caso.simbolo, "\(nombre) usa su símbolo exacto")
            suite.expect(caso.caja.anuncio == caso.anuncio, "\(nombre) anuncia el rótulo o el resultado correspondiente")
            suite.expect(abs(caso.caja.plazo - caso.plazo) < 0.001, "\(nombre) conserva su plazo en segundos")
        }
        for caja in [base.responder(""), base.hecho(""), base.avisar(""), base.fallo("")] {
            suite.expect(caja.anuncio == caja.rotulo,
                         "\(caja.fase.rawValue) anuncia el rótulo cuando el resultado está vacío")
        }
    }

    private static func cajaBloques(_ suite: TestSuite) {
        let escuchando = CajaAsistenteLayout.bloques(.escuchando)
        suite.expect(escuchando.map(\.tipo) == [.pista], "escuchando sin dicho muestra solo la pista")
        suite.expect(CajaAsistenteLayout.pista == "Suelta ⌥ derecha y voy", "la pista conserva su texto exacto")
        suite.expect(escuchando.first?.texto == CajaAsistenteLayout.pista, "el bloque de pista contiene la pista compartida")
        suite.expect(escuchando.first?.fuente == CajaAsistenteLayout.fuentePista,
                     "la pista usa su propia fuente")
        // N6: «Te escucho» va por encima de la pista en tamaño y en peso.
        suite.expect(CajaAsistenteLayout.fuenteRotulo.pointSize == 13 && CajaAsistenteLayout.fuentePista.pointSize == 12,
                     "el rótulo mide 13 pt y la pista 12 pt")
        suite.expect(CajaAsistenteLayout.fuenteRotulo.pointSize > CajaAsistenteLayout.fuentePista.pointSize,
                     "el rótulo es más grande que la pista que va debajo")
        suite.expect(escuchando.first?.lineas == 1, "la pista ocupa como máximo una línea")
        suite.expect(CajaAsistenteLayout.bloques(CajaAsistente.escuchando.transcribir()).isEmpty,
                     "transcribir sin dicho no produce bloques")

        let pensando = CajaAsistente.escuchando.oido(dicho).pensar()
        let oido = CajaAsistenteLayout.bloques(pensando)
        suite.expect(oido.map(\.tipo) == [.dicho], "pensar después de oír muestra solo lo dicho")
        suite.expect(oido.first?.texto == dicho, "el bloque de dicho conserva la pregunta")
        suite.expect(oido.first?.fuente == NotchNotificationPreviewLayout.titleFont,
                     "lo dicho usa la fuente del título")
        suite.expect(oido.first?.lineas == CajaAsistenteLayout.lineasDicho,
                     "lo dicho usa el límite compartido de líneas")
        suite.expect(CajaAsistenteLayout.lineasDicho == 2, "lo dicho se limita a dos líneas")
        suite.expect(CajaAsistenteLayout.lineasTexto == 6, "la respuesta se limita a seis líneas")

        let respuesta = CajaAsistenteLayout.bloques(pensando.responder(respuestaCorta))
        suite.expect(respuesta.map(\.tipo) == [.dicho, .texto], "responder muestra lo dicho antes del resultado")
        suite.expect(respuesta.map(\.texto) == [dicho, respuestaCorta], "los bloques contienen la pregunta y su respuesta")
        suite.expect(respuesta.map(\.lineas) == [CajaAsistenteLayout.lineasDicho, CajaAsistenteLayout.lineasTexto],
                     "la pregunta y la respuesta usan sus límites compartidos de líneas")
        suite.expect(respuesta.map(\.fuente) == [NotchNotificationPreviewLayout.titleFont, NotchNotificationPreviewLayout.bodyFont],
                     "la pregunta y la respuesta usan las fuentes de título y cuerpo")
        suite.expect(respuesta.map(\.id) == respuesta.map(\.tipo), "cada bloque se identifica por su tipo")
        suite.expect(CajaAsistenteLayout.bloques(pensando.responder("")).map(\.tipo) == [.dicho],
                     "un resultado vacío no añade un bloque de texto")
        suite.expect(CajaAsistenteLayout.bloques(CajaAsistente.escuchando.oido(dicho)).map(\.tipo) == [.dicho],
                     "escuchando con dicho sustituye la pista por la pregunta")
        suite.expect(respuesta.map(\.opacidad) == [1, 0.85],
                     "sin pregunta Sí / No, lo dicho va entero y la respuesta un punto por debajo")
        suite.expect(escuchando.first?.opacidad == 0.55, "la pista va atenuada")

        // Con una pregunta Sí / No, lo que decide es la pregunta: título y entera; lo dicho pasa a contexto.
        let pregunta = CajaAsistenteLayout.bloques(pensando.preguntar("¿Pulso \"Enviar\" en WhatsApp?", id: 1, delicado: false))
        suite.expect(pregunta.map(\.tipo) == [.dicho, .texto], "preguntar muestra lo dicho antes de la pregunta")
        suite.expect(pregunta.map(\.fuente) == [NotchNotificationPreviewLayout.bodyFont, NotchNotificationPreviewLayout.titleFont],
                     "con pregunta, la pregunta usa la fuente del título y lo dicho la del cuerpo")
        suite.expect(pregunta.map(\.opacidad) == [0.55, 1], "con pregunta, lo dicho se atenúa y la pregunta va entera")
        suite.expect(pregunta.map(\.lineas) == [CajaAsistenteLayout.lineasDicho, CajaAsistenteLayout.lineasTexto],
                     "con pregunta, cada bloque conserva su límite de líneas")
    }

    private static func cajaAlto(_ suite: TestSuite) {
        let ancho: CGFloat = 344
        suite.expect(CajaAsistenteLayout.cabecera == NotchNotificationPreviewLayout.headerHeight,
                     "la cabecera comparte la altura de las previsualizaciones")
        suite.expect(CajaAsistenteLayout.espacio == NotchNotificationPreviewLayout.spacing,
                     "los bloques comparten el espaciado de las previsualizaciones")
        suite.expect(CajaAsistenteLayout.cerrar == 24, "el botón de cerrar mide veinticuatro puntos")
        let sinDicho = CajaAsistenteLayout.altoContenido(CajaAsistente.escuchando.transcribir(), ancho: ancho)
        suite.expect(abs(sinDicho - CajaAsistenteLayout.cabecera) < 0.001,
                     "transcribir sin dicho ocupa únicamente la cabecera")
        let altoPista = NotchNotificationPreviewLayout.textHeight(
            CajaAsistenteLayout.pista, font: CajaAsistenteLayout.fuentePista, lines: 1, width: ancho)
        suite.expect(abs(CajaAsistenteLayout.altoContenido(.escuchando, ancho: ancho)
                         - (CajaAsistenteLayout.cabecera + CajaAsistenteLayout.espacio + altoPista)) < 0.001,
                     "escuchando mide la cabecera, el espacio y la pista")

        let base = CajaAsistente.escuchando.oido(dicho).pensar()
        let altoDicho = NotchNotificationPreviewLayout.textHeight(
            dicho, font: NotchNotificationPreviewLayout.titleFont, lines: CajaAsistenteLayout.lineasDicho, width: ancho)
        suite.expect(abs(CajaAsistenteLayout.altoContenido(base, ancho: ancho)
                         - (CajaAsistenteLayout.cabecera + CajaAsistenteLayout.espacio + altoDicho)) < 0.001,
                     "pensar mide la cabecera, el espacio y lo dicho con la fuente del título")
        let corta = CajaAsistenteLayout.altoContenido(base.responder(respuestaCorta), ancho: ancho)
        let larga = CajaAsistenteLayout.altoContenido(base.responder(respuestaLarga), ancho: ancho)
        let altoRespuesta = NotchNotificationPreviewLayout.textHeight(
            respuestaCorta, font: NotchNotificationPreviewLayout.bodyFont, lines: CajaAsistenteLayout.lineasTexto, width: ancho)
        suite.expect(abs(corta - (CajaAsistenteLayout.cabecera + 2 * CajaAsistenteLayout.espacio
                                  + altoDicho + altoRespuesta)) < 0.001,
                     "la respuesta corta incluye los dos bloques y sus espacios")
        suite.expect(larga > corta + 0.001, "cuarenta frases ocupan más altura que la respuesta corta")
        let titulo = NotchNotificationPreviewLayout.titleFont
        let cuerpo = NotchNotificationPreviewLayout.bodyFont
        let limite = CajaAsistenteLayout.cabecera + 2 * CajaAsistenteLayout.espacio
            + ceil(titulo.ascender - titulo.descender + titulo.leading) * CGFloat(CajaAsistenteLayout.lineasDicho)
            + ceil(cuerpo.ascender - cuerpo.descender + cuerpo.leading) * CGFloat(CajaAsistenteLayout.lineasTexto) + 2
        suite.expect(larga <= limite + 0.001, "la respuesta larga cabe en dos líneas de título y seis de cuerpo")
    }

    private static func nivelVoz(_ suite: TestSuite) {
        suite.expect(NivelVoz.barras == 17, "las ondas de voz tienen diecisiete barras")
        suite.expect(NivelVoz.rms([]) == 0, "sin muestras el nivel eficaz es cero")
        suite.expect(abs(NivelVoz.rms([0.5, -0.5]) - 0.5) < 0.001, "el nivel eficaz conserva la amplitud de muestras opuestas")
        suite.expect(!NivelVoz.rms([.nan, 0.5]).isNaN, "una muestra NaN no convierte el nivel eficaz en NaN")
        suite.expect(NivelVoz.rms([.nan]) == 0, "una muestra NaN cuenta como silencio")
        suite.expect(NivelVoz.normalizar(rms: 0) == 0, "normalizar silencio devuelve cero")
        suite.expect(NivelVoz.normalizar(rms: .nan) == 0, "normalizar NaN devuelve cero")
        suite.expect(NivelVoz.normalizar(rms: 1) == 1, "normalizar amplitud uno devuelve uno")
        suite.expect(abs(NivelVoz.normalizar(rms: 0.01) - 0.25) < 0.001,
                     "normalizar una centésima produce un cuarto de escala")

        let relleno = NivelVoz.empujar([], 0.5)
        suite.expect(relleno.count == NivelVoz.barras, "empujar sin historial rellena todas las barras")
        suite.expect(relleno.dropLast().allSatisfy { $0 == 0 }, "empujar sin historial rellena con ceros por delante")
        suite.expect(relleno.last == 0.5, "empujar deja el nivel nuevo al final")
        let historial = (0..<NivelVoz.barras).map { Float($0) / Float(NivelVoz.barras - 1) }
        let desplazado = NivelVoz.empujar(historial, 0.25)
        suite.expect(desplazado.count == NivelVoz.barras, "empujar sobre un historial lleno mantiene todas las barras")
        suite.expect(Array(desplazado.dropLast()) == Array(historial.dropFirst()),
                     "empujar descarta el nivel más antiguo y conserva el orden")
        suite.expect(desplazado.last == 0.25, "el historial lleno termina con el nuevo nivel")
        let sobrado = NivelVoz.empujar(Array(repeating: Float(0.5), count: NivelVoz.barras + 3), 1)
        suite.expect(sobrado.count == NivelVoz.barras && sobrado.last == 1,
                     "empujar recorta un historial demasiado largo y conserva el nivel nuevo")

        MainActor.assumeIsolated {
            let vivo = NivelVozEnVivo(niveles: [1])
            suite.expect(vivo.niveles.count == NivelVoz.barras, "el nivel en vivo rellena una entrada corta hasta todas las barras")
            suite.expect(vivo.niveles.dropLast().allSatisfy { $0 == 0 }, "el nivel en vivo rellena con ceros antes de la entrada")
            suite.expect(vivo.niveles.last == 1, "el nivel en vivo conserva la entrada al final")
            vivo.empujar(rms: 0.01)
            suite.expect(vivo.niveles.count == NivelVoz.barras, "empujar en vivo conserva el número de barras")
            suite.expect(abs((vivo.niveles.last ?? -1) - 0.25) < 0.001,
                         "empujar en vivo normaliza el nivel eficaz antes de añadirlo")
            vivo.reiniciar()
            suite.expect(vivo.niveles.count == NivelVoz.barras, "reiniciar conserva el número de barras")
            suite.expect(vivo.niveles.allSatisfy { $0 == 0 }, "reiniciar deja todas las barras en silencio")
        }
    }

    private static func cajaRender(_ suite: TestSuite) {
        MainActor.assumeIsolated {
            let base = CajaAsistente.escuchando.oido(dicho)
            let rampa = (0..<NivelVoz.barras).map { Float($0) / Float(NivelVoz.barras - 1) }
            let casos: [(nombre: String, caja: CajaAsistente, niveles: [Float])] = [
                ("caja-1-escuchando", .escuchando, rampa),
                ("caja-2-transcribiendo", CajaAsistente.escuchando.transcribir(), []),
                ("caja-3-pensando", base.pensar(), []),
                ("caja-4-mirando", base.mirar(), []),
                ("caja-5-respuesta-corta", base.responder(respuestaCorta), []),
                ("caja-6-respuesta-larga", base.responder(respuestaLarga), []),
                ("caja-7-error", base.fallo(textoError), []),
                ("caja-8-pregunta", base.preguntar("¿Pulso \"Enviar\" en WhatsApp?", id: 1, delicado: false), []),
                ("caja-9-pregunta-delicada", base.preguntar("¿Pulso \"Vaciar papelera\" en Finder?", id: 2, delicado: true), [])
            ]
            let directorio = ProcessInfo.processInfo.environment["OPENBAR_ASSISTANT_RENDER_DIR"].map {
                URL(fileURLWithPath: $0, isDirectory: true)
            }
            if let directorio {
                do {
                    try FileManager.default.createDirectory(at: directorio, withIntermediateDirectories: true)
                } catch {
                    suite.expect(false, "se puede crear la carpeta de imágenes del asistente: \(error)")
                }
            }
            for caso in casos {
                let vista = NotchAssistantBoxView(caja: caso.caja, nivel: NivelVozEnVivo(niveles: caso.niveles), cerrar: {})
                    .frame(width: 344).padding(.horizontal, 28).padding(.top, 42).padding(.bottom, 16)
                    .background(Color.black).environment(\.colorScheme, .dark)
                let renderer = ImageRenderer(content: vista)
                renderer.scale = 2
                let imagen = renderer.cgImage
                suite.expect(imagen != nil, "\(caso.nombre) produce una imagen al doble de escala")
                guard let imagen else { continue }
                let altoPintado = Double(imagen.height) / 2 - 58
                suite.expect(altoPintado <= Double(CajaAsistenteLayout.altoContenido(caso.caja, ancho: 344)) + 1,
                             "\(caso.nombre) cabe en la altura de contenido que reserva la isla")
                suite.expect(cerrarVisible(imagen), "\(caso.nombre) muestra un píxel claro en el botón de cerrar")
                if let directorio {
                    let url = directorio.appendingPathComponent(caso.nombre + ".png")
                    guard let destino = CGImageDestinationCreateWithURL(
                        url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                        suite.expect(false, "\(caso.nombre) permite crear el destino PNG")
                        continue
                    }
                    CGImageDestinationAddImage(destino, imagen, nil)
                    suite.expect(CGImageDestinationFinalize(destino), "\(caso.nombre) se guarda como PNG en la carpeta indicada")
                }
            }
        }
    }

    private static func cerrarVisible(_ imagen: CGImage) -> Bool {
        let lado = Int(CajaAsistenteLayout.cerrar * 2)
        let x = Int((28 + 344 - CajaAsistenteLayout.cerrar) * 2)
        let y = (42 + 2) * 2
        guard lado > 0, x >= 0, x + lado <= imagen.width, y + lado <= imagen.height else { return false }
        var pixeles = [UInt8](repeating: 0, count: lado * lado * 4)
        return pixeles.withUnsafeMutableBytes { bytes in
            guard let contexto = CGContext(data: bytes.baseAddress, width: lado, height: lado,
                                          bitsPerComponent: 8, bytesPerRow: lado * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            contexto.draw(imagen, in: CGRect(x: -x, y: y - imagen.height + lado,
                                             width: imagen.width, height: imagen.height))
            for indice in stride(from: 0, to: bytes.count, by: 4) {
                if bytes[indice] > 128 || bytes[indice + 1] > 128 || bytes[indice + 2] > 128 { return true }
            }
            return false
        }
    }

    private static func cajaCableado(_ suite: TestSuite) {
        let servicio = (try? String(contentsOfFile: "Sources/Openbar/Services/Assistant/AssistantVoiceService.swift",
                                    encoding: .utf8)) ?? ""
        suite.expect(servicio.contains("NotchNotice(event: .sessions, title: \"Asistente\", detail: nueva.anuncio, symbol: nueva.simbolo, assistant: nueva)")
                     && !servicio.contains("IslandNoticeService.shared.post")
                     && !servicio.contains("detail: fase, symbol: \"waveform\""),
                     "el asistente publica su caja en la isla en lugar del aviso pasajero")
        let isla = (try? String(contentsOfFile: "Sources/Openbar/Services/Notch/NotchService.swift", encoding: .utf8)) ?? ""
        suite.expect(isla.contains("noticeExpanded = keepsPreview || incoming.assistant != nil")
                     && isla.contains("scheduleNoticeDismissal(after: incoming.assistant?.plazo ?? incoming.event.duration)")
                     && isla.contains("if let assistant { return CajaAsistenteLayout.altoContenido(assistant, ancho: width) }"),
                     "la isla abre la caja del asistente a su medida y la deja su plazo")
        let vista = (try? String(contentsOfFile: "Sources/Openbar/UI/Notch/NotchView.swift", encoding: .utf8)) ?? ""
        suite.expect(vista.contains("NotchAssistantBoxView(caja: caja, nivel: NivelVozEnVivo.shared"),
                     "la isla pinta la caja del asistente con su vista")
        let caja = (try? String(contentsOfFile: "Sources/Openbar/UI/Notch/NotchAssistantBoxView.swift", encoding: .utf8)) ?? ""
        suite.expect(caja.contains("Text(verbatim: caja.rotulo)\n                    .font(Font(CajaAsistenteLayout.fuenteRotulo as CTFont))"),
                     "la vista pinta el rótulo con la fuente que lo pone por encima de la pista")
    }
}
