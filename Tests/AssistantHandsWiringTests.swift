// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// Manos por voz: la caja con Sí / No y el cableado que no se compila en el binario de tests (se lee el fuente).
enum AssistantHandsWiringTests {
    static func run(_ suite: TestSuite) {
        suite.run("assistant: manosCajaPregunta") {
            let caja = CajaAsistente.escuchando.oido("pulsa enviar").preguntar("¿Pulso \"Enviar\" en WhatsApp?", id: 7, delicado: false)
            suite.expect(caja.confirmacion?.id == 7 && caja.rotulo == "¿Lo hago?" && caja.plazo == 16, "la caja pregunta con Sí / No y espera 16 s")
            suite.expect(caja.texto == "¿Pulso \"Enviar\" en WhatsApp?" && caja.dicho == "pulsa enviar", "la caja enseña lo dicho y la pregunta")
            suite.expect(caja.preguntar("¿Pulso \"Eliminar\"?", id: 8, delicado: true).rotulo == "Ojo: puede no tener vuelta atrás", "un botón delicado avisa")
            for siguiente in [caja.pensar(), caja.hecho("x"), caja.avisar("x"), caja.fallo("x"), caja.responder("x"), caja.transcribir(), caja.mirar()] {
                suite.expect(siguiente.confirmacion == nil, "cualquier otra fase quita los botones Sí / No")
            }
            let ancho: CGFloat = 344
            suite.expect(CajaAsistenteLayout.altoContenido(caja, ancho: ancho) == CajaAsistenteLayout.altoContenido(caja.avisar(caja.texto ?? ""), ancho: ancho)
                + CajaAsistenteLayout.espacio + CajaAsistenteLayout.botones, "el alto cuenta la fila de Sí / No")
        }
        suite.run("assistant: manosSinFocoYSiemprePregunta") {
            let leer = { (ruta: String) in (try? String(contentsOfFile: ruta, encoding: .utf8)) ?? "" }
            let efectos = leer("Sources/Openbar/Services/Assistant/AssistantHandsEffects.swift")
            let servicio = leer("Sources/Openbar/Services/Assistant/AssistantVoiceService.swift")
            suite.expect(efectos.contains("kAXPressAction") && efectos.contains("kAXSelectedTextAttribute"), "pulsa y escribe con acciones AX")
            for prohibido in ["activate(", "AXRaise", "kAXRaiseAction", "CGEvent", "postToPid", "SetFrontProcess", "NSWorkspace.shared.open", "kAXFrontmostAttribute"] {
                suite.expect(!efectos.contains(prohibido), "las manos no usan \(prohibido)")
            }
            suite.expect(servicio.contains("case let .manos(peticion):\n                // También desde un atajo aprendido: cada vez se pregunta.\n                resumen.append(await confirmarManos(peticion))"),
                         "toda orden de manos, también la de un atajo, pasa por la pregunta")
            suite.expect(!servicio.contains(".pulsar(") && !servicio.contains(".escribir("), "el servicio no pulsa ni escribe por su cuenta")
            let isla = leer("Sources/Openbar/Services/Notch/NotchService.swift")
            suite.expect(isla.contains("    private func dismissNotice() {\n        assistantQuestionLeaves(for: nil)")
                         && isla.contains("assistantQuestionLeaves(for: incoming)\n        mutatePresentation")
                         && servicio.contains("NotchService.assistantQuestionLeft = { id in MainActor.assumeIsolated { AssistantVoiceService.shared.preguntaFuera(id) } }"),
                         "si la isla quita o sustituye la pregunta, el asistente lo sabe y no hace nada")
            suite.expect(servicio.contains("if let id = esperaManos?.id { preguntaFuera(id) }"), "un turno nuevo o la ✕ dejan la pregunta sin respuesta")
        }
    }
}
