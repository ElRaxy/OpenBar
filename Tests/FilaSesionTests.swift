// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// La fila de una sesión con menos piezas a la vez (VanguardIA fork, 12-12): «Bash ·», «main», el modelo y el
/// contexto bajo el aviso salen de la fila.
enum FilaSesionTests {
    static func run(_ suite: TestSuite) {
        suite.run("fila: menos piezas") { fila(suite) }
        suite.run("fila: cableado") { cableado(suite) }
        suite.run("fila: jerarquía") { jerarquia(suite) }
    }

    /// Lo que te necesita se ve sin leer y lo repetido se dice una vez (15-12).
    static func jerarquia(_ suite: TestSuite) {
        let vanguardia = Array(repeating: "VanguardIA", count: 6)
        suite.expect(FilaSesion.proyectoComun(vanguardia + ["brumly", "kairo"]) == "VanguardIA",
                     "seis de ocho en VanguardIA: la cabecera lo dice una vez")
        suite.expect(FilaSesion.proyectoComun(["VanguardIA"]) == nil, "con una fila no hay nada que repetir")
        suite.expect(FilaSesion.proyectoComun(["a", "b", "c"]) == nil, "sin mayoría, cada fila lleva el suyo")
        suite.expect(FilaSesion.proyectoComun(["a", "b"]) == "a", "empate a la mitad: el de más arriba")
        suite.expect(FilaSesion.proyectoComun(["b", "a", "a", "b"]) == "b", "empate: el primero de la lista")
        suite.expect(FilaSesion.lavado(.waitingPermission) > 0 && FilaSesion.lavado(.waitingInput) > 0,
                     "un permiso y una pregunta tiñen la fila")
        suite.expect(FilaSesion.lavado(.limited) > 0 && FilaSesion.lavado(.limited) < FilaSesion.lavado(.waitingInput),
                     "la parada por el límite, más suave que lo que te espera")
        for fase in [ClaudeSessionPhase.generating, .runningTool, .background, .finished, .idle] {
            suite.expect(FilaSesion.lavado(fase) == 0, "\(fase) no tiñe la fila")
        }
        suite.expect([FilaSesion.nombre, FilaSesion.linea, FilaSesion.marca, FilaSesion.reloj].allSatisfy { $0 >= 11 },
                     "nada de la fila por debajo de 11 pt")
        let lista = (try? String(contentsOfFile: "Sources/Openbar/UI/Notch/NotchClaudeSessionsView.swift", encoding: .utf8)) ?? ""
        suite.expect(lista.contains("FilaSesion.lavado(session.phase)"), "la fila pinta su lavado")
        suite.expect(lista.contains("FilaSesion.proyectoComun(group.sessions.map(\\.project))")
                     && lista.contains("session.project == comun"), "la cabecera nombra el proyecto común y sus filas no")
        suite.expect(lista.contains(".font(.system(size: FilaSesion.linea))") && !lista.contains(".font(.system(size: 10.5))"),
                     "la segunda línea a 11,5 pt")
        let cabecera = (try? String(contentsOfFile: "Sources/Openbar/UI/Notch/NotchSessionGroupViews.swift", encoding: .utf8)) ?? ""
        suite.expect(!cabecera.contains(".font(.system(size: 9"), "la cabecera sin letra de 9 o 9,5 pt")
    }

    /// Texto, como el «cableado» del Mapa: la lista de Sesiones no entra en el binario de tests.
    static func cableado(_ suite: TestSuite) {
        let lista = (try? String(contentsOfFile: "Sources/Openbar/UI/Notch/NotchClaudeSessionsView.swift", encoding: .utf8)) ?? ""
        suite.expect(!lista.isEmpty, "se lee el fuente de la lista")
        suite.expect(lista.components(separatedBy: "FilaSesion.herramienta(").count == 3,
                     "la segunda línea quita «Bash» al pedir permiso y al ejecutar")
        suite.expect(lista.contains("FilaSesion.ramaVisible(") && lista.contains("FilaSesion.contextoVisible("),
                     "la rama por defecto y el contexto bajo el aviso salen de la fila")
        suite.expect(!lista.contains("NotchModelChip("), "el modelo va al tooltip, no a la fila")
        suite.expect(lista.contains(".help(lectura)"), "el tooltip de la fila lleva lo que salió")
        let cuotas = (try? String(contentsOfFile: "Sources/Openbar/UI/Notch/NotchSessionGroupQuotas.swift", encoding: .utf8)) ?? ""
        suite.expect(!cuotas.contains("arrow.clockwise") && cuotas.contains(".help(Self.lectura("),
                     "la hora de reinicio va al tooltip de las cuotas")
    }

    /// La fila enseña menos piezas a la vez (12-12).
    static func fila(_ suite: TestSuite) {
        suite.expect(FilaSesion.herramienta("Bash", resumen: "python3 subir.py") == nil, "el comando ya dice que es Bash")
        suite.expect(FilaSesion.herramienta("Bash", resumen: nil) == "Bash", "sin comando, el nombre se queda")
        suite.expect(FilaSesion.herramienta("Bash", resumen: "") == "Bash", "con comando vacío, también")
        suite.expect(FilaSesion.herramienta("Edit", resumen: "App.swift") == "Edit", "otra herramienta conserva su nombre")
        suite.expect(!FilaSesion.ramaVisible(rama: "main", worktree: nil), "«main» a secas no se enseña")
        suite.expect(!FilaSesion.ramaVisible(rama: "master", worktree: nil), "ni «master»")
        suite.expect(FilaSesion.ramaVisible(rama: "feat/subida", worktree: nil), "una rama de trabajo, sí")
        suite.expect(FilaSesion.ramaVisible(rama: "main", worktree: "pulido"), "en un worktree, aunque sea main")
        suite.expect(!FilaSesion.ramaVisible(rama: nil, worktree: nil), "sin rama, nada")
        suite.expect(!FilaSesion.contextoVisible(0.59), "contexto al 59 %: al tooltip")
        suite.expect(FilaSesion.contextoVisible(ClaudeContextUse.warnShare), "al 75 % avisa en la fila")
        suite.expect(!FilaSesion.contextoVisible(nil), "sin lectura, nada")
        suite.expect(FilaSesion.lectura(modelo: "Opus", esfuerzo: "high", contexto: nil) == "Opus · high",
                     "el tooltip junta lo que salió de la fila")
    }
}
