// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// Las sesiones que llevan más de dos horas esperando tu respuesta (VanguardIA fork): se apartan a un grupo
/// plegado al final de Sesiones, con cualquier agrupación. Un permiso nunca se aparta, lleve lo que lleve.
enum SesionesOlvidadas {
    /// Desde cuánto tiempo esperando tu respuesta una sesión pasa a «Olvidadas» (justo en el umbral, ya cuenta).
    static let umbral: TimeInterval = 2 * 3600
    /// La clave del grupo, aparte de las de proyecto y agente.
    static let claveGrupo = "olvidadas"
    /// En `notchSessionsCollapsedGroups` se guarda abierto (no plegado): así nace plegado.
    static let claveAbierta = "olvidadas:abierta"

    /// Desde cuándo la sesión espera tu respuesta: una pregunta suya, o su turno terminado esperando que escribas.
    /// Nil si pide un permiso (aunque sea detrás de una pregunta), si trabaja o si no se sabe desde cuándo espera.
    static func esperaDesde(_ sesion: ClaudeSession) -> Date? {
        // La única puerta entre un permiso y el grupo: con ella fuera, un permiso de horas se apartaría.
        guard sesion.phase != .waitingPermission, !sesion.asks.contains(where: { !$0.asksQuestions }) else { return nil }
        switch sesion.phase {
        case .waitingInput, .waitingPermission:
            // Lo mismo que cuenta la fila («esperando 3 h»): el registro de Claude Code, no cuándo la vio la isla.
            return sesion.permission?.since ?? sesion.phaseSince
        case .finished, .idle:
            guard let acabo = sesion.turnEndedAt, acabo >= (sesion.turnStarted ?? .distantPast) else { return nil }
            return acabo
        case .generating, .runningTool, .background, .limited:
            return nil
        }
    }

    static func olvidada(_ sesion: ClaudeSession, ahora: Date) -> Bool {
        guard let desde = esperaDesde(sesion) else { return false }
        return ahora.timeIntervalSince(desde) >= umbral
    }

    /// Lo que cuentan la isla cerrada y la barra de menús: todo menos las olvidadas (12-12). Un permiso nunca es
    /// olvidada, así que nunca sale de la cuenta.
    static func contables(_ sesiones: [ClaudeSession], ahora: Date) -> [ClaudeSession] {
        sesiones.filter { !olvidada($0, ahora: ahora) }
    }

    /// La lista sin las olvidadas, en su orden, y las olvidadas de la que menos lleva a la que más.
    static func separar(_ ordenadas: [ClaudeSession], ahora: Date) -> (resto: [ClaudeSession], olvidadas: [ClaudeSession]) {
        var resto: [ClaudeSession] = []
        var olvidadas: [(sesion: ClaudeSession, desde: Date)] = []
        for sesion in ordenadas {
            if olvidada(sesion, ahora: ahora), let desde = esperaDesde(sesion) {
                olvidadas.append((sesion, desde))
            } else {
                resto.append(sesion)
            }
        }
        let recientes = olvidadas.enumerated().sorted { a, b in
            a.element.desde != b.element.desde ? a.element.desde > b.element.desde : a.offset < b.offset
        }
        return (resto, recientes.map(\.element.sesion))
    }

    /// El grupo, sin esperas que contar: nada de lo que hay dentro pide permiso, así que no lleva la mano ni el ámbar.
    static func grupo(_ olvidadas: [ClaudeSession], titulo: String) -> NotchSessionGroup {
        NotchSessionGroup(key: claveGrupo, kind: .project, title: titulo, sessions: olvidadas, waiting: 0)
    }

    /// Plegado mientras no se haya abierto a mano.
    static func plegado(_ claves: [String]) -> Bool { !claves.contains(claveAbierta) }
}
