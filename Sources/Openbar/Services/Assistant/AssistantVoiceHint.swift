// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

enum PistaVoz {
    static let silencio: TimeInterval = 3 * 86_400

    static func mostrar(vozActiva: Bool, ultimoUso: Date?, descartada: Bool, ahora: Date) -> Bool {
        vozActiva && !descartada && (ultimoUso == nil || ahora.timeIntervalSince(ultimoUso!) >= silencio)
    }

    static func ejemplo(_ ejemplos: [String], ahora: Date, calendario: Calendar) -> String {
        guard !ejemplos.isEmpty else { return "" }
        let diaDelAño = calendario.ordinality(of: .day, in: .year, for: ahora) ?? 0
        return ejemplos[diaDelAño % ejemplos.count]
    }
}
