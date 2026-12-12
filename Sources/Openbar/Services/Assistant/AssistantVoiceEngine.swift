// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy
//
// Dictado local con muster-voz (Cohere Transcribe 2 nano desde el 11-12): protocolo, ubicación del motor y WAV, traído tal cual de muster (MusterNotchCore).

import Foundation

/// Dictado local (15-11): el mismo motor y el mismo modelo que Handy (transcribe.cpp con parakeet-ultra Q8), en un
/// proceso aparte, `muster-voz` (`app/voz/muster-voz.c`). Aquí va la lógica pura: leer lo que dice el proceso, dónde
/// están el ayudante y el modelo, qué motor toca, cuándo se para por inactividad y el WAV que se le pasa.

/// Una línea de `muster-voz` por stdout.
public enum SalidaVoz: Equatable, Sendable {
    /// El modelo está cargado.
    case listo(cargaMs: Int, backend: String)
    case texto(String, ms: Int)
    case error(String)
    /// No es una línea del protocolo (vacía, log suelto, JSON sin ninguna de las claves).
    case ruido

    public static func leer(_ linea: String) -> SalidaVoz {
        let l = linea.trimmingCharacters(in: .whitespacesAndNewlines)
        guard l.hasPrefix("{"), let datos = l.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: datos)) as? [String: Any] else { return .ruido }
        if let e = o["error"] as? String { return .error(e) }
        if let t = o["texto"] as? String {
            return .texto(t.trimmingCharacters(in: .whitespacesAndNewlines), ms: (o["ms"] as? NSNumber)?.intValue ?? 0)
        }
        if o["listo"] as? Bool == true {
            return .listo(cargaMs: (o["carga_ms"] as? NSNumber)?.intValue ?? 0, backend: o["backend"] as? String ?? "")
        }
        return .ruido
    }
}

/// Dónde viven el ayudante y el modelo. Nada se descarga desde la app: `app/voz/preparar.sh` deja el ayudante en
/// `motor/` y, si Handy ya tiene el modelo en la caché de Hugging Face, se usa ese (solo lectura).
public enum UbicacionVoz {
    /// 11-12: Cohere Transcribe 2 nano (Apache-2.0, 456M) en lugar de parakeet-ultra: parakeet ignora la pista de idioma
    /// y las órdenes cortas salían en ruso o italiano; Cohere obedece el «es» y pesa menos (528 MB frente a 740).
    /// Necesita transcribe.cpp 0.6.0 o posterior (`Tools/voz/preparar.sh`).
    public static let nombreModelo = "cohere-transcribe-2.0-nano-Q8_0.gguf"
    static let repoModelo = "models--handy-computer--cohere-transcribe-2.0-nano-gguf"
    public static let idioma = "es"

    public static func soporte(casa: String) -> String { casa + "/Library/Application Support/MusterNotch" }

    /// Candidatos del ayudante, en orden: la variable `MUSTER_VOZ_AYUDANTE` (pruebas) y la instalación.
    public static func ayudante(casa: String, entorno: [String: String], existe: (String) -> Bool) -> String? {
        [entorno["MUSTER_VOZ_AYUDANTE"], soporte(casa: casa) + "/motor/muster-voz"].compactMap { $0 }.first(where: existe)
    }

    /// El modelo: el propio de MusterNotch y, si no, el que descargó Handy (cualquier instantánea de la caché).
    public static func modelo(casa: String, entorno: [String: String], existe: (String) -> Bool,
                              listar: (String) -> [String]) -> String? {
        let cache = (entorno["HF_HOME"].map { $0 + "/hub" } ?? casa + "/.cache/huggingface/hub")
            + "/" + repoModelo + "/snapshots"
        let deHandy = listar(cache).sorted().map { "\(cache)/\($0)/\(nombreModelo)" }
        return ([entorno["MUSTER_VOZ_MODELO"], soporte(casa: casa) + "/modelos/" + nombreModelo].compactMap { $0 } + deHandy)
            .first(where: existe)
    }
}

/// Qué motor dicta. El local si están el ayudante y el modelo y no ha fallado al arrancar en esta sesión de la app;
/// si no, el reconocimiento de Apple en el dispositivo, que dice él mismo por qué no puede si tampoco está.
public enum EleccionVoz: Equatable, Sendable {
    case local(ayudante: String, modelo: String)
    case apple

    public static func elegir(ayudante: String?, modelo: String?, localRoto: Bool) -> EleccionVoz {
        guard !localRoto, let ayudante, let modelo else { return .apple }
        return .local(ayudante: ayudante, modelo: modelo)
    }
}

/// El proceso del motor se para tras 5 min sin dictar, como `model_unload_timeout: min5` de Handy.
public enum Inactividad {
    public static let limite: TimeInterval = 300

    public static func toca(ultimoUso: Date, ahora: Date, limite: TimeInterval = limite) -> Bool {
        ahora.timeIntervalSince(ultimoUso) >= limite
    }
}

/// WAV de 16 kHz mono en PCM de 16 bits: lo que lee `muster-voz`.
public enum WAV {
    public static let hz = 16_000

    public static func pcm16(_ muestras: [Float], hz: Int = hz) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let datos = UInt32(muestras.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + datos); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(hz)); u32(UInt32(hz * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(datos)
        d.reserveCapacity(d.count + muestras.count * 2)
        for m in muestras {
            let v = m.isFinite ? max(-1, min(1, m)) : 0
            u16(UInt16(bitPattern: Int16((v * 32767).rounded())))
        }
        return d
    }

    /// Las muestras de un WAV PCM de 16 bits (para las pruebas y el banco); nil si no lo es.
    public static func leerPCM16(_ d: Data) -> (hz: Int, canales: Int, muestras: [Float])? {
        let b = [UInt8](d)
        func u32(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24 }
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        guard b.count >= 12, Array(b[0..<4]) == Array("RIFF".utf8), Array(b[8..<12]) == Array("WAVE".utf8) else { return nil }
        var i = 12, hz = 0, canales = 0, bits = 0
        while i + 8 <= b.count {
            let id = String(decoding: b[i..<i + 4], as: UTF8.self), largo = u32(i + 4)
            if id == "fmt " { canales = u16(i + 10); hz = u32(i + 12); bits = u16(i + 22) }
            if id == "data" {
                guard bits == 16 else { return nil }
                let fin = min(b.count, i + 8 + largo)
                let muestras = stride(from: i + 8, to: fin - 1, by: 2).map { Float(Int16(bitPattern: UInt16(u16($0)))) / 32768 }
                return (hz, canales, muestras)
            }
            i += 8 + largo + (largo & 1)
        }
        return nil
    }
}

/// 12-12 (diagnóstico, propuesta 3): los tiempos de un dictado, para el registro de la app. Nunca lleva el texto.
public struct MedidaDictado: Equatable, Sendable {
    /// Quién arrancó el ayudante que sirvió este dictado.
    public enum Ayudante: String, Sendable {
        case yaVivo = "ya_vivo", precalentado, alSoltar = "al_soltar"
    }
    public var ayudante: Ayudante
    /// `carga_ms` que dice el motor y lo que tardó el arranque entero, si este dictado estrenó el ayudante.
    public var cargaMs: Int?
    public var arranqueMs: Int?
    /// `ms` que dice el motor para esta transcripción.
    public var motorMs: Int
    /// Desde que se pidió la transcripción hasta el texto, cola incluida.
    public var totalMs: Int

    /// «asistente: dictado motor_ms=31 total_ms=40 ayudante=precalentado carga_ms=83 arranque_ms=120 …».
    public func registro(soltarATextoMs: Int?, audioMs: Int) -> String {
        var partes = ["asistente: dictado", "motor_ms=\(motorMs)", "total_ms=\(totalMs)", "ayudante=\(ayudante.rawValue)"]
        if let cargaMs { partes.append("carga_ms=\(cargaMs)") }
        if let arranqueMs { partes.append("arranque_ms=\(arranqueMs)") }
        if let soltarATextoMs { partes.append("soltar_a_texto_ms=\(soltarATextoMs)") }
        partes.append("audio_ms=\(audioMs)")
        return partes.joined(separator: " ")
    }
}

/// 12-12: el motivo de un error de voz para el registro, sin nada de lo dicho.
public enum MotivoVoz {
    public static func de(_ error: Error) -> String {
        guard let voz = error as? ErrorVoz else { return "otro(\(type(of: error)))" }
        switch voz {
        case let .noArranca(m): return "motor_no_arranca(\(m.prefix(80)))"
        case let .motor(m): return "motor_fallo(\(m.prefix(80)))"
        case .cerrado: return "motor_cerrado"
        case .microfono: return "microfono_sin_audio"
        }
    }
}

/// 12-12 (diagnóstico, propuesta 2): la app es LSUIElement y macOS la deja en App Nap; mientras Alex dicta y espera la
/// respuesta, una actividad `.userInitiated` la saca de ahí. Se abre al pulsar y se cierra al pintar la respuesta, al
/// anular o al parar; como red, sola a los `tope` segundos. Sin AppKit: el arranque y el cierre se inyectan.
final class ActividadVoz {
    let tope: TimeInterval
    private let empezar: () -> AnyObject
    private let terminar: (AnyObject) -> Void
    private let programar: (TimeInterval, @escaping () -> Void) -> Void
    private var token: AnyObject?
    private var generacion = 0

    init(tope: TimeInterval = 90, empezar: @escaping () -> AnyObject, terminar: @escaping (AnyObject) -> Void,
         programar: @escaping (TimeInterval, @escaping () -> Void) -> Void) {
        self.tope = tope
        self.empezar = empezar
        self.terminar = terminar
        self.programar = programar
    }

    var abierta: Bool { token != nil }

    /// Si ya está abierta no abre otra: la del pulsar sigue hasta la respuesta.
    func abrir() {
        guard token == nil else { return }
        token = empezar()
        generacion &+= 1
        let esta = generacion
        programar(tope) { [weak self] in
            guard let self, self.generacion == esta else { return }
            self.cerrar()
        }
    }

    func cerrar() {
        guard let abierto = token else { return }
        token = nil
        generacion &+= 1
        terminar(abierto)
    }
}
