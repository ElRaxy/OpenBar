// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy
//
// Mantener ⌥ derecha para hablar (GestoOpcionDerecha), traído tal cual de muster.

import Foundation

/// La espera permite escribir los símbolos de ⌥ sin activar el dictado.
struct GestoOpcionDerecha {
    // El temporizador va con reloj monótono y `ahora` con Date: sin margen, podía vencer unos µs antes y no empezar.
    static let espera: TimeInterval = 0.3

    enum Salida: Equatable {
        case nada, armarEspera, empezar, terminar
    }

    private enum Estado {
        case reposo
        case esperando(desde: Date, anulada: Bool)
        case activo
    }

    private(set) var anulada: Bool = false
    private var estado: Estado = .reposo {
        didSet {
            if case .esperando(_, let anulada) = estado {
                self.anulada = anulada
            } else {
                anulada = false
            }
        }
    }

    mutating func cambioModificadores(opcionDerecha: Bool, otros: Bool, ahora: Date) -> Salida {
        guard opcionDerecha else {
            let salida: Salida
            if case .activo = estado { salida = .terminar } else { salida = .nada }
            estado = .reposo
            return salida
        }

        switch estado {
        case .reposo:
            estado = .esperando(desde: ahora, anulada: otros)
            return otros ? .nada : .armarEspera
        case .esperando(let desde, _):
            if otros { estado = .esperando(desde: desde, anulada: true) }
            return .nada
        case .activo:
            return .nada
        }
    }

    mutating func otraTecla() -> Salida {
        if case .esperando(let desde, _) = estado {
            estado = .esperando(desde: desde, anulada: true)
        }
        return .nada
    }

    mutating func venceEspera(ahora: Date) -> Salida {
        guard case .esperando(let desde, false) = estado,
              ahora.timeIntervalSince(desde) >= Self.espera - 0.005 else { return .nada }
        estado = .activo
        return .empezar
    }
}
