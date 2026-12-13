// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import AppKit
import Combine
import Foundation

/// Lo que la isla enseña del asistente de voz: la fase, lo que se oyó y la respuesta. Sin UI, para poder probarlo.
struct CajaAsistente: Equatable, Sendable {
    enum Fase: String, CaseIterable, Sendable {
        case escuchando, transcribiendo, pensando, mirando, respuesta, hecho, aviso, error
    }
    private(set) var fase: Fase = .escuchando
    /// Lo que dijo la persona, cuando ya está transcrito.
    private(set) var dicho = ""
    /// La respuesta, el resultado de una orden, el aviso o el error.
    private(set) var texto: String?
    /// 11-12 (manos): una pregunta Sí / No pendiente; la vista pinta los dos botones. Cualquier otra fase la quita.
    private(set) var confirmacion: ConfirmacionCaja?

    struct ConfirmacionCaja: Equatable, Sendable {
        let id: Int
        /// Botón delicado (Eliminar, Pagar…): rótulo y símbolo de aviso.
        let delicado: Bool
    }

    /// Una caja nueva al pulsar ⌥ derecha: escuchando, sin nada dicho.
    static let escuchando = CajaAsistente()

    func transcribir() -> Self {
        var c = self
        c.confirmacion = nil
        c.fase = .transcribiendo
        c.texto = nil
        return c
    }

    func oido(_ dicho: String) -> Self {
        var c = self
        c.dicho = dicho.trimmingCharacters(in: .whitespacesAndNewlines)
        return c
    }

    func pensar() -> Self {
        var c = self
        c.confirmacion = nil
        c.fase = .pensando
        c.texto = nil
        return c
    }

    func mirar() -> Self {
        var c = self
        c.confirmacion = nil
        c.fase = .mirando
        c.texto = nil
        return c
    }

    func responder(_ texto: String) -> Self {
        var c = self
        c.confirmacion = nil
        c.fase = .respuesta
        c.texto = texto
        return c
    }

    func hecho(_ texto: String) -> Self {
        var c = self
        c.confirmacion = nil
        c.fase = .hecho
        c.texto = texto
        return c
    }

    func avisar(_ texto: String) -> Self {
        var c = self
        c.confirmacion = nil
        c.fase = .aviso
        c.texto = texto
        return c
    }

    func fallo(_ texto: String) -> Self {
        var c = self
        c.confirmacion = nil
        c.fase = .error
        c.texto = texto
        return c
    }

    /// «¿Pulso "Enviar" en WhatsApp?» con Sí / No.
    func preguntar(_ pregunta: String, id: Int, delicado: Bool) -> Self {
        var c = avisar(pregunta)
        c.confirmacion = ConfirmacionCaja(id: id, delicado: delicado)
        return c
    }

    /// Escuchando, transcribiendo, pensando o mirando: aún no hay resultado.
    var trabajando: Bool {
        switch fase {
        case .escuchando, .transcribiendo, .pensando, .mirando: true
        case .respuesta, .hecho, .aviso, .error: false
        }
    }

    /// La línea pequeña de arriba.
    /// escuchando "Te escucho", transcribiendo "Transcribiendo…", pensando "Pensando…",
    /// mirando "Mirando la pantalla…", respuesta "Asistente", hecho "Hecho", aviso "Asistente", error "No ha salido"
    var rotulo: String {
        if let confirmacion { return confirmacion.delicado ? "Ojo: puede no tener vuelta atrás" : "¿Lo hago?" }
        return switch fase {
        case .escuchando: "Te escucho"
        case .transcribiendo: "Transcribiendo…"
        case .pensando: "Pensando…"
        case .mirando: "Mirando la pantalla…"
        case .respuesta, .aviso: "Asistente"
        case .hecho: "Hecho"
        case .error: "No ha salido"
        }
    }

    /// Símbolo SF de la cabecera (en escuchando la vista pinta ondas en su lugar):
    /// escuchando "waveform", transcribiendo "waveform", pensando "sparkles", mirando "eye",
    /// respuesta "sparkles", hecho "checkmark", aviso "bell.fill", error "exclamationmark.triangle.fill"
    var simbolo: String {
        if let confirmacion { return confirmacion.delicado ? "exclamationmark.triangle.fill" : "hand.tap" }
        return switch fase {
        case .escuchando, .transcribiendo: "waveform"
        case .pensando, .respuesta: "sparkles"
        case .mirando: "eye"
        case .hecho: "checkmark"
        case .aviso: "bell.fill"
        case .error: "exclamationmark.triangle.fill"
        }
    }

    /// Lo que dice VoiceOver: mientras trabaja, el rótulo; con resultado, el texto (o el rótulo si el texto falta o está vacío).
    var anuncio: String {
        guard !trabajando, let texto, !texto.isEmpty else { return rotulo }
        return texto
    }

    /// Segundos que la isla la deja a la vista. Trabajando 600 (red de seguridad: cada fase la vuelve a pedir);
    /// respuesta 15; hecho, aviso y error 8.
    var plazo: TimeInterval {
        // Un segundo más que la pregunta: así la cierra el asistente («Sin respuesta en 15 s»), no la isla.
        if confirmacion != nil { return 16 }
        return switch fase {
        case .escuchando, .transcribiendo, .pensando, .mirando: 600
        case .respuesta: 15
        case .hecho, .aviso, .error: 8
        }
    }
}

/// Medidas de la caja. La vista pinta los mismos bloques que se miden aquí, para que la isla no la corte.
enum CajaAsistenteLayout {
    struct Bloque: Identifiable, Equatable {
        enum Tipo: Equatable, Hashable { case dicho, pista, texto }
        let tipo: Tipo
        let texto: String
        let fuente: NSFont
        let lineas: Int
        /// Opacidad del blanco del texto.
        let opacidad: Double
        var id: Tipo { tipo }
    }
    static let cabecera: CGFloat = NotchNotificationPreviewLayout.headerHeight
    static let espacio: CGFloat = NotchNotificationPreviewLayout.spacing
    static let lineasDicho = 2
    static let lineasTexto = 6
    /// Lado del botón de cerrar.
    static let cerrar: CGFloat = 24
    static let pista = "Suelta ⌥ derecha y voy"
    /// 13-12 (N6): el rótulo de la cabecera («Te escucho») manda sobre la pista que va debajo, no al revés.
    static let fuenteRotulo = NSFont.systemFont(ofSize: 13, weight: .semibold)
    static let fuentePista = NSFont.systemFont(ofSize: 12)
    /// Alto de la fila de Sí / No.
    static let botones: CGFloat = 26

    /// En orden: el dicho (titleFont, 2 líneas) si no está vacío; la pista (fuentePista, 1 línea) solo escuchando y sin
    /// dicho; el texto (bodyFont, 6 líneas) si existe y no está vacío. Con una pregunta Sí / No, lo que decide es la
    /// pregunta: va con titleFont y entera, y lo dicho pasa a bodyFont atenuado.
    static func bloques(_ caja: CajaAsistente) -> [Bloque] {
        let titulo = NotchNotificationPreviewLayout.titleFont
        let cuerpo = NotchNotificationPreviewLayout.bodyFont
        let pregunta = caja.confirmacion != nil
        var bloques: [Bloque] = []
        if !caja.dicho.isEmpty {
            bloques.append(Bloque(tipo: .dicho, texto: caja.dicho, fuente: pregunta ? cuerpo : titulo,
                                  lineas: lineasDicho, opacidad: pregunta ? 0.55 : 1))
        }
        if caja.fase == .escuchando, caja.dicho.isEmpty {
            bloques.append(Bloque(tipo: .pista, texto: pista, fuente: fuentePista, lineas: 1, opacidad: 0.55))
        }
        if let texto = caja.texto, !texto.isEmpty {
            bloques.append(Bloque(tipo: .texto, texto: texto, fuente: pregunta ? titulo : cuerpo,
                                  lineas: lineasTexto, opacidad: pregunta ? 1 : 0.85))
        }
        return bloques
    }

    /// cabecera + suma de (espacio + textHeight(bloque.texto, font: bloque.fuente, lines: bloque.lineas, width: ancho)).
    static func altoContenido(_ caja: CajaAsistente, ancho: CGFloat) -> CGFloat {
        bloques(caja).reduce(cabecera) { alto, bloque in
            alto + espacio + NotchNotificationPreviewLayout.textHeight(
                bloque.texto, font: bloque.fuente, lines: bloque.lineas, width: ancho)
        } + (caja.confirmacion == nil ? 0 : espacio + botones)
    }
}

/// Las ondas de «escuchando»: los últimos niveles del micrófono, de 0 a 1.
enum NivelVoz {
    static let barras = 17

    /// Raíz de la media de los cuadrados; 0 si no hay muestras; los NaN cuentan como 0.
    static func rms(_ muestras: [Float]) -> Float {
        guard !muestras.isEmpty else { return 0 }
        // Double evita desbordar al elevar al cuadrado muestras Float finitas.
        let cuadrados = muestras.reduce(0.0) { suma, muestra in
            let valor = muestra.isNaN ? 0 : Double(muestra)
            return suma + valor * valor
        }
        return Float(sqrt(cuadrados / Double(muestras.count)))
    }

    /// De rms a 0...1 por decibelios (la de muster): NaN o <= 0 → 0; si no, min(1, max(0, (20 * log10(rms) + 50) / 40)).
    static func normalizar(rms: Float) -> Float {
        guard !rms.isNaN, rms > 0 else { return 0 }
        return min(1, max(0, (20 * log10(rms) + 50) / 40))
    }

    /// Añade al final y deja siempre `barras` valores (si llegan menos, rellena con 0 por delante).
    static func empujar(_ niveles: [Float], _ nuevo: Float) -> [Float] {
        let ultimos = niveles.suffix(barras - 1)
        return Array(repeating: 0, count: barras - 1 - ultimos.count)
            + ultimos.map { $0.isNaN ? 0 : $0 }
            + [nuevo.isNaN ? 0 : nuevo]
    }
}

@MainActor final class NivelVozEnVivo: ObservableObject {
    static let shared = NivelVozEnVivo()
    @Published private(set) var niveles: [Float]

    /// `niveles` se ajusta a `barras` valores con la misma regla que `empujar` (recorta por delante o rellena con 0).
    init(niveles: [Float] = []) {
        let ultimos = niveles.suffix(NivelVoz.barras)
        self.niveles = Array(repeating: 0, count: NivelVoz.barras - ultimos.count)
            + ultimos.map { $0.isNaN ? 0 : $0 }
    }

    func reiniciar() {
        niveles = NivelVoz.empujar([], 0)
    }

    func empujar(rms: Float) {
        niveles = NivelVoz.empujar(niveles, NivelVoz.normalizar(rms: rms))
    }
}
