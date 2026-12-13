// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy
//
// 13-12 (Alex, módulos de la isla): plantillas de «Observar» para su día y la frase de voz que las lanza.
// Solo datos y lectura de frases; el efecto (elegir la zona) vive en NotchWatchService.start(_:).

import Foundation

/// Una regla de aviso lista para usar: qué condición y, si la lleva, qué texto o número espera.
public enum NotchWatchPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Cualquier cambio, la regla de siempre.
    case changes
    /// Hasta que la zona diga «Done»: lo que escriben Claude Code, Codex y la mayoría de builds.
    case done
    /// Hasta que se quede quieta: un log o una barra que deja de moverse cuando acaba el trabajo.
    case settles
    /// Hasta que llegue a 100 (o a 100 %): subidas, renders, descargas.
    case full

    public var id: String { rawValue }

    static let doneText = "Done"
    static let fullNumber = 100

    var condition: NotchWatchCondition {
        switch self {
        case .changes: return .changes
        case .done: return .contains
        case .settles: return .settles
        case .full: return .reaches
        }
    }

    var matchText: String? { self == .done ? Self.doneText : nil }
    /// Escrito sin separadores, para que se lea igual con cualquier región.
    var matchNumber: String? { self == .full ? String(Self.fullNumber) : nil }

    /// Lo que la baldosa enseña debajo de la regla: el texto, el número o los segundos de calma.
    var value: String? {
        switch self {
        case .changes: return nil
        case .done: return Self.doneText
        case .settles: return "\(Int(NotchWatchTracker.settleInterval)) s"
        case .full: return "\(Self.fullNumber) %"
        }
    }

    /// Lo que contesta la voz al lanzarla, en castellano como el resto de la voz.
    var avisoHablado: String {
        switch self {
        case .changes: return "cuando cambie"
        case .done: return "cuando diga \(Self.doneText)"
        case .settles: return "cuando se quede quieta"
        case .full: return "cuando llegue al \(Self.fullNumber) %"
        }
    }

    // MARK: Voz

    private static let zona =
        #"^(?:vigila|vigilame|observa|observame) (?:esta zona|esta parte|esto|una zona|la zona|esta ventana|este trozo)(?: (.+))?$"#

    /// «vigila esta zona», «vigila esto hasta que diga done», «observa esta zona hasta que llegue al cien».
    /// La frase llega plegada (sin tildes, en minúscula). Lo que no reconoce el final no es una orden de vigilar.
    static func leer(_ frase: String) -> NotchWatchPreset? {
        let t = frase.trimmingCharacters(in: .whitespaces)
        guard let regex = try? NSRegularExpression(pattern: zona),
              let m = regex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        guard let rango = Range(m.range(at: 1), in: t) else { return .changes }
        return final(String(t[rango]))
    }

    private static func final(_ cola: String) -> NotchWatchPreset? {
        let reglas: [(String, NotchWatchPreset)] = [
            (#"^(?:hasta que|avisame cuando|cuando) (?:diga|ponga|salga|muestre|aparezca)(?: un| el)? done$"#, .done),
            (#"^(?:hasta que|avisame cuando|cuando) (?:llegue|este|se ponga)(?: al| a| en)? (?:100|cien)(?: ?%| por ?ciento| por ?cien)?$"#, .full),
            (#"^(?:hasta que|avisame cuando|cuando) (?:acabe|termine|se quede quieta|se quede quieto|se pare|deje de cambiar|deje de moverse|pare)$"#, .settles),
            (#"^(?:hasta que|avisame cuando|cuando) cambie$"#, .changes),
        ]
        return reglas.first { cola.range(of: $0.0, options: .regularExpression) != nil }?.1
    }
}
