// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// La respuesta de la voz cabe en una línea de la isla: sin markdown y, si es larga, solo la primera frase.
enum LineaCortaTests {
    static func run(_ suite: TestSuite) {
        suite.run("asistente: respuesta en una línea") {
            suite.expect(LineaCorta.de(nil) == nil && LineaCorta.de("  \n ") == nil, "sin texto no hay línea")
            suite.expect(LineaCorta.de("# Hecho\n- **Safari** abierto\n- `3` pestañas") == "Hecho Safari abierto 3 pestañas",
                         "títulos, viñetas, negrita y código se quitan y todo va en una línea")
            suite.expect(LineaCorta.de("Mira [el PR](https://x.y/1) y <https://x.y>") == "Mira el PR y https://x.y",
                         "un enlace deja su texto y una URL entre <> queda sola")
            suite.expect(LineaCorta.de("usa mi_var_x y 2 * 3 * 4") == "usa mi_var_x y 2 * 3 * 4",
                         "snake_case y una multiplicación no se toman por cursiva")
            let larga = "He abierto Safari en la ventana de la izquierda. Después he puesto Notas a la derecha y he cerrado Mail."
            suite.expect(LineaCorta.de(larga) == "He abierto Safari en la ventana de la izquierda.",
                         "una respuesta larga se queda en su primera frase")
            let corta = "Hecho. Ya está."
            suite.expect(LineaCorta.de(corta) == corta, "una respuesta corta va entera aunque tenga dos frases")
            let sinPunto = String(repeating: "palabra ", count: 12) + "final"
            suite.expect(LineaCorta.de(sinPunto) == sinPunto, "larga y sin punto, va entera y la vista la recorta")
        }
    }
}
