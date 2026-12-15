// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// La primera lectura de los transcripts de las sesiones, a la vez (VanguardIA fork, 15-12).
///
/// Un transcript largo pesa cientos de MB (402 MB el mayor de Alex) y la primera lectura lo recorre entero desde el
/// byte 0. El servicio publica la lista al final de cada pasada, así que tras arrancar la app la página de Sesiones
/// esperaba la suma de todas las lecturas (6 s con diez sesiones de tamaño real). Leídos a la vez, espera al más
/// largo. Cada fichero conserva su cursor, su lector y sus hechos en orden: el motor los recibe igual que antes.
enum PrimeraLectura {
    struct Leido {
        let cursor: AgentLogCursor
        let lector: ClaudeTranscriptReader
        let hechos: [ClaudeTranscriptFact]
    }

    /// Lee cada ruta entera, a la vez, y devuelve los resultados en el orden de `rutas`.
    static func leer(_ rutas: [String], policy: ClaudeContentPolicy, now: Date,
                     lectura: ((String) -> Leido)? = nil) -> [Leido] {
        let lectura = lectura ?? { leerUna($0, policy: policy, now: now) }
        var leidos = [Leido?](repeating: nil, count: rutas.count)
        leidos.withUnsafeMutableBufferPointer { salida in
            let salida = salida
            DispatchQueue.concurrentPerform(iterations: rutas.count) { indice in
                salida[indice] = lectura(rutas[indice])
            }
        }
        return leidos.map { $0! }
    }

    /// Lo mismo que hace `ClaudeSessionService.read` con un lector nuevo.
    static func leerUna(_ ruta: String, policy: ClaudeContentPolicy, now: Date) -> Leido {
        let cursor = AgentLogCursor(path: ruta, provider: .claude)
        var lector = ClaudeTranscriptReader(policy: policy, path: ruta)
        var hechos: [ClaudeTranscriptFact] = []
        AgentLogReader.readAppended(cursor) { linea in
            hechos.append(contentsOf: lector.parse(linea, now: now))
        }
        return Leido(cursor: cursor, lector: lector, hechos: hechos)
    }
}
