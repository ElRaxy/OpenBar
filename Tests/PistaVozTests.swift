// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

enum PistaVozTests {
    static func run(_ suite: TestSuite) {
        suite.run("asistente: pista de la voz") {
            var calendario = Calendar(identifier: .gregorian)
            calendario.timeZone = TimeZone(secondsFromGMT: 0)!
            let ahora = calendario.date(from: DateComponents(year: 2026, month: 12, day: 16))!
            let dia: TimeInterval = 86_400

            suite.expect(!PistaVoz.mostrar(vozActiva: false, ultimoUso: nil, descartada: false, ahora: ahora),
                         "con la voz apagada no aparece la pista")
            suite.expect(!PistaVoz.mostrar(vozActiva: true, ultimoUso: nil, descartada: true, ahora: ahora),
                         "una pista descartada no vuelve a aparecer")
            suite.expect(PistaVoz.mostrar(vozActiva: true, ultimoUso: nil, descartada: false, ahora: ahora),
                         "si nunca se ha usado la voz aparece la pista")
            suite.expect(!PistaVoz.mostrar(vozActiva: true, ultimoUso: ahora.addingTimeInterval(-2 * dia),
                                          descartada: false, ahora: ahora),
                         "un uso hace dos días mantiene oculta la pista")
            suite.expect(PistaVoz.mostrar(vozActiva: true, ultimoUso: ahora.addingTimeInterval(-3 * dia),
                                         descartada: false, ahora: ahora),
                         "al cumplirse exactamente tres días reaparece la pista")
            suite.expect(PistaVoz.mostrar(vozActiva: true, ultimoUso: ahora.addingTimeInterval(-4 * dia),
                                         descartada: false, ahora: ahora),
                         "tras cuatro días sin uso aparece la pista")

            let ejemplos = ["abre Safari", "pon esta ventana a la izquierda", "dile al orquestador…"]
            let hoy = PistaVoz.ejemplo(ejemplos, ahora: ahora, calendario: calendario)
            let tarde = PistaVoz.ejemplo(ejemplos, ahora: ahora.addingTimeInterval(dia - 1), calendario: calendario)
            let mañana = PistaVoz.ejemplo(ejemplos, ahora: ahora.addingTimeInterval(dia), calendario: calendario)
            suite.expect(hoy == ejemplos[2], "el día 350 del año elige el tercer ejemplo")
            suite.expect(hoy == tarde, "el ejemplo permanece estable durante el mismo día")
            suite.expect(hoy != mañana, "el ejemplo cambia entre dos días consecutivos")
            suite.expect(PistaVoz.ejemplo([], ahora: ahora, calendario: calendario) == "",
                         "sin ejemplos se devuelve una cadena vacía")

            // Lo que enseña la pista en castellano no puede acabar en claude.
            for ejemplo in FeatureStrings.notchClaudeSessions(.es).voiceHintExamples {
                let frase = ejemplo.trimmingCharacters(in: CharacterSet(charactersIn: "«»"))
                    .replacingOccurrences(of: "…", with: " que revise el plan")
                suite.expect(RutaAsistente.elegir(frase, atajos: .init(), appExiste: { _ in true }) != .claude,
                             "la pista enseña «\(frase)», que va por una ruta propia y no a claude")
            }
        }
    }
}
