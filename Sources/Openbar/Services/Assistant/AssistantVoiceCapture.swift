// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy
//
// Grabar el micrófono a 16 kHz mono y pasarlo a texto con muster-voz (ProcesoVoz, Microfono), traído tal cual de
// muster (app/Sources/MusterNotch/Funciones/DictadoLocal.swift). Sin el reconocimiento de Apple de respaldo: si falta
// el motor, el asistente lo dice.

import AVFoundation
import Darwin
import Foundation

/// Dictado local (15-11). Alex usa Handy y «funciona de maravilla»: aquí va el mismo motor (transcribe.cpp) con el
/// mismo modelo (parakeet-ultra Q8). Mientras se dicta se graba el micrófono a 16 kHz mono; al soltar, `muster-voz`
/// (un proceso aparte, `app/voz/`) lo pasa a texto. Medido el 15-11 en este Mac: 43 ms para una frase de 5 s con el
/// modelo cargado y 120 ms lanzando el proceso (`progress/muster-notch-dictado-local-2026-11-15.md`).

/// De dónde sale el audio mientras se dicta. `Microfono` es el de verdad; las pruebas leen un WAV.
@MainActor
protocol FuenteAudio: AnyObject {
    func empezar() throws
    /// Para y devuelve lo grabado: 16 kHz mono en [-1, 1].
    func parar() -> [Float]
}

/// Lo que llega del micrófono, desde el hilo de audio.
final class Acumulado: @unchecked Sendable {
    private let cerrojo = NSLock()
    private var muestras: [Float] = []
    private var ultimo: Float = 0
    func anadir(_ m: [Float]) {
        let nivel = NivelVoz.rms(m)
        cerrojo.withLock { muestras += m; ultimo = nivel }
    }
    func tomar() -> [Float] { cerrojo.withLock { let m = muestras; muestras = []; ultimo = 0; return m } }
    /// El rms del último trozo, para las ondas de la isla.
    var nivel: Float { cerrojo.withLock { ultimo } }
}

/// El micrófono por `AVAudioEngine`, convertido a 16 kHz mono mientras graba.
@MainActor
final class Microfono: FuenteAudio {
    private var motor: AVAudioEngine?
    private let acumulado = Acumulado()

    func empezar() throws {
        _ = parar()
        let motor = AVAudioEngine()
        let entrada = motor.inputNode
        let formato = entrada.outputFormat(forBus: 0)
        if UserDefaults.standard.bool(forKey: "notchAssistantVoiceGuardarAudio") {
            try? "\(formato)\n".write(toFile: "/tmp/ob-voz/formato.txt", atomically: true, encoding: .utf8)
        }
        guard formato.sampleRate > 0, formato.channelCount > 0,
              let destino = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(WAV.hz), channels: 1,
                                          interleaved: false),
              let conversor = AVAudioConverter(from: formato, to: destino) else { throw ErrorVoz.microfono }
        conversor.downmix = true
        Self.conectar(entrada, formato: formato, conversor: conversor, destino: destino, a: acumulado)
        motor.prepare()
        try motor.start()
        self.motor = motor
    }

    func parar() -> [Float] {
        motor?.inputNode.removeTap(onBus: 0)
        motor?.stop()
        motor = nil
        return acumulado.tomar()
    }

    func nivel() -> Float { acumulado.nivel }

    /// El micrófono llama a su cierre en el hilo de audio: fuera del actor (ver `MotorApple.esperar`).
    nonisolated static func conectar(_ entrada: AVAudioInputNode, formato: AVAudioFormat, conversor: AVAudioConverter,
                                     destino: AVAudioFormat, a acumulado: Acumulado) {
        entrada.installTap(onBus: 0, bufferSize: 4096, format: formato) { buffer, _ in
            let muestras = Microfono.convertir(buffer, conversor, destino)
            acumulado.anadir(muestras)
        }
    }

    nonisolated static func convertir(_ buffer: AVAudioPCMBuffer, _ conversor: AVAudioConverter,
                                      _ destino: AVAudioFormat) -> [Float] {
        let capacidad = AVAudioFrameCount(Double(buffer.frameLength) * destino.sampleRate / buffer.format.sampleRate + 64)
        guard let salida = AVAudioPCMBuffer(pcmFormat: destino, frameCapacity: capacidad) else { return [] }
        // El conversor llama a este cierre aquí mismo, en este hilo, y una sola vez por trozo.
        nonisolated(unsafe) var dado = false
        nonisolated(unsafe) let trozo = buffer
        var error: NSError?
        conversor.convert(to: salida, error: &error) { _, estado in
            if dado { estado.pointee = .noDataNow; return nil }
            dado = true
            estado.pointee = .haveData
            return trozo
        }
        guard error == nil, let canal = salida.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: canal[0], count: Int(salida.frameLength)))
    }
}

/// Las muestras a un WAV temporal (solo para este usuario, se borra al terminar) y de ahí al motor.
enum TranscripcionLocal {
    /// Menos de un cuarto de segundo es un toque, no un dictado.
    static let minimo = WAV.hz / 4

    static func transcribir(_ muestras: [Float], con voz: MotorDeVoz) async throws -> String {
        guard muestras.count >= minimo else { return "" }
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("muster-voz-\(UUID().uuidString).wav")
        guard FileManager.default.createFile(atPath: wav.path, contents: WAV.pcm16(muestras),
                                             attributes: [.posixPermissions: 0o600]) else { throw ErrorVoz.cerrado }
        defer { try? FileManager.default.removeItem(at: wav) }
        // Depuración (11-12): con `notchAssistantVoiceGuardarAudio` guarda la última grabación para escucharla.
        if UserDefaults.standard.bool(forKey: "notchAssistantVoiceGuardarAudio") {
            let copia = URL(fileURLWithPath: "/tmp/ob-voz/ultimo.wav")
            try? FileManager.default.removeItem(at: copia)
            try? FileManager.default.copyItem(at: wav, to: copia)
        }
        return try await voz.transcribir(wav)
    }
}
