// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// 13-12: las plantillas de Observar y la frase de voz que las lanza.
enum NotchWatchPresetTests {
    static func run(_ suite: TestSuite) {
        suite.run("watch: plantillasPonenSuRegla") { plantillasPonenSuRegla(suite) }
        suite.run("watch: plantillasLasCumpleElVigilante") { plantillasLasCumpleElVigilante(suite) }
        suite.run("watch: frasesDeVoz") { frasesDeVoz(suite) }
    }

    static func plantillasPonenSuRegla(_ suite: TestSuite) {
        suite.expect(NotchWatchPreset.allCases == [.changes, .done, .settles, .full],
                     "cuatro baldosas, la regla de siempre primero")
        suite.expect(NotchWatchPreset.changes.condition == .changes && NotchWatchPreset.changes.matchText == nil
                        && NotchWatchPreset.changes.matchNumber == nil && NotchWatchPreset.changes.value == nil,
                     "cualquier cambio no espera texto ni número")
        suite.expect(NotchWatchPreset.done.condition == .contains && NotchWatchPreset.done.matchText == "Done",
                     "«hasta que diga Done» busca el texto Done")
        suite.expect(NotchWatchPreset.settles.condition == .settles && NotchWatchPreset.settles.value == "30 s",
                     "«hasta que se quede quieta» enseña los 30 s de calma que exige el vigilante")
        suite.expect(NotchWatchPreset.full.condition == .reaches && NotchWatchPreset.full.matchNumber == "100"
                        && NotchWatchPreset.full.value == "100 %",
                     "«hasta que llegue a 100» espera el número 100")
        let es = Locale(identifier: "es_ES"), us = Locale(identifier: "en_US")
        suite.expect(NotchWatchSupport.typedNumber(NotchWatchPreset.full.matchNumber ?? "", locale: es) == 100
                        && NotchWatchSupport.typedNumber(NotchWatchPreset.full.matchNumber ?? "", locale: us) == 100,
                     "el 100 de la plantilla se lee igual con coma o con punto decimal")
    }

    /// La regla que pone cada plantilla acaba la vigilancia con lo que dice su nombre.
    static func plantillasLasCumpleElVigilante(_ suite: TestSuite) {
        var hecho = NotchWatchTracker(condition: NotchWatchPreset.done.condition, text: NotchWatchPreset.done.matchText ?? "")
        suite.expect(hecho.observe(signature: "a", reading: "Compilando…", at: Date(timeIntervalSince1970: 0)) == nil,
                     "sin Done no avisa")
        let fin = hecho.observe(signature: "b", reading: "✓ Done in 12 s", at: Date(timeIntervalSince1970: 5))
        suite.expect(fin != nil, "con Done avisa; obtuvo \(String(describing: fin))")
        var lleno = NotchWatchTracker(condition: NotchWatchPreset.full.condition, target: Double(NotchWatchPreset.fullNumber))
        suite.expect(lleno.observe(signature: "a", reading: "87 %", at: Date(timeIntervalSince1970: 0)) == nil,
                     "al 87 % no avisa")
        let lleno100 = lleno.observe(signature: "b", reading: "100 %", at: Date(timeIntervalSince1970: 5))
        suite.expect(lleno100 != nil, "al 100 % avisa; obtuvo \(String(describing: lleno100))")
    }

    static func frasesDeVoz(_ suite: TestSuite) {
        let casos: [(String, NotchWatchPreset)] = [
            ("vigila esta zona", .changes),
            ("Vigila esto", .changes),
            ("vigila esta zona hasta que acabe", .settles),
            ("vigila esta zona hasta que termine", .settles),
            ("Vigila esta zona hasta que se quede quieta", .settles),
            ("vigila esta zona hasta que diga Done", .done),
            ("observa esta ventana hasta que ponga done", .done),
            ("vigila esta zona hasta que llegue al 100 %", .full),
            ("vigila esto hasta que llegue al cien por cien", .full),
            ("vigila esta zona hasta que llegue a cien", .full),
            ("vigila esta zona avísame cuando cambie", .changes),
        ]
        for (frase, esperada) in casos {
            let obtenido = Asistente.interpretar(frase, atajos: .init())
            suite.expect(obtenido == .acciones([.vigilar(esperada)]), "«\(frase)» → vigilar \(esperada); obtuvo \(obtenido)")
            if case .local = RutaAsistente.elegir(frase, atajos: .init(), appExiste: { _ in true }) {} else {
                suite.expect(false, "«\(frase)» va por la ruta local")
            }
        }
        for frase in ["vigila esta zona hasta que diga listo", "vigila a los niños", "vigila esta zona hasta mañana"] {
            let obtenido = Asistente.interpretar(frase, atajos: .init())
            if case .acciones(let acciones) = obtenido {
                suite.expect(!acciones.contains { if case .vigilar = $0 { return true } else { return false } },
                             "«\(frase)» no es una plantilla de vigilar; obtuvo \(obtenido)")
            }
        }
    }
}
