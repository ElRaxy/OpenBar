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

/// Lo que pasa a texto un audio ya grabado (WAV de 16 kHz mono). `ProcesoVoz` es el de verdad.
protocol MotorDeVoz: AnyObject, Sendable {
    func transcribir(_ wav: URL) async throws -> String
    /// Para el proceso del motor, si lo hay. Se puede volver a transcribir después: arranca otra vez.
    func parar()
}

enum ErrorVoz: LocalizedError, Equatable {
    case noArranca(String)
    case motor(String)
    case cerrado
    case microfono

    var errorDescription: String? {
        switch self {
        case let .noArranca(m): return "el motor local no arranca (\(m))"
        case let .motor(m): return "el motor local falló (\(m))"
        case .cerrado: return "el motor local se cerró sin contestar"
        case .microfono: return "el micrófono no da audio"
        }
    }
}

/// `muster-voz` como proceso persistente: se arranca la primera vez que se dicta, se para tras `inactividad` sin uso
/// (5 min, como Handy) y al salir la app (`pararTodos`). Si la app muere sin pararlo, el ayudante ve el fin de su stdin
/// o que su padre cambió y sale solo. Todo lo del proceso pasa en `cola`, de una en una.
final class ProcesoVoz: MotorDeVoz, @unchecked Sendable {
    let ayudante: URL, modelo: URL, idioma: String
    let inactividad: TimeInterval
    /// Lo más que se espera una línea (cargar o transcribir). Pasado, se mata el proceso y falla.
    let espera: TimeInterval

    private let cola = DispatchQueue(label: "muster-voz")
    private let cerrojo = NSLock()
    private var proceso: Process?
    private var entrada: FileHandle?
    private var salida: FileHandle?
    private var pendiente = Data()
    private var ultimoUso = Date()
    private var temporizador: DispatchSourceTimer?
    private var _roto = false
    private var _ultimoPid: Int32?

    private static let cerrojoTodos = NSLock()
    nonisolated(unsafe) private static var todos: [Weak] = []
    private struct Weak { weak var p: ProcesoVoz? }

    init(ayudante: URL, modelo: URL, idioma: String = UbicacionVoz.idioma,
         inactividad: TimeInterval = Inactividad.limite, espera: TimeInterval = 60) {
        self.ayudante = ayudante; self.modelo = modelo; self.idioma = idioma
        self.inactividad = inactividad; self.espera = espera
        Self.cerrojoTodos.withLock { Self.todos.removeAll { $0.p == nil }; Self.todos.append(Weak(p: self)) }
    }

    /// El pid del ayudante vivo, o nil.
    var pid: Int32? { cerrojo.withLock { proceso?.isRunning == true ? proceso?.processIdentifier : nil } }
    /// No arrancó (falta una biblioteca, el modelo no carga): `MotorElegido` pasa a Apple en esta sesión de la app.
    var roto: Bool { cerrojo.withLock { _roto } }
    /// El pid del último ayudante que se arrancó, vivo o no (para comprobar que se paró).
    var ultimoPid: Int32? { cerrojo.withLock { _ultimoPid } }

    func transcribir(_ wav: URL) async throws -> String {
        try await withCheckedThrowingContinuation { c in
            cola.async { c.resume(with: Result { try self.transcribirYa(wav) }) }
        }
    }

    func parar() {
        // Matarlo fuera de la cola desbloquea una lectura en curso; luego se limpia en orden.
        cerrojo.withLock { proceso }?.terminate()
        cola.sync { cerrar(suave: false) }
    }

    /// Al salir la app: ningún ayudante se queda vivo.
    static func pararTodos() {
        for w in cerrojoTodos.withLock({ todos }) { w.p?.parar() }
    }

    private func transcribirYa(_ wav: URL) throws -> String {
        if cerrojo.withLock({ proceso?.isRunning != true }) { try arrancar() }
        defer { ultimoUso = Date(); programarParada() }
        // Si murió entre dos dictados y aún no consta, la escritura falla: se arranca otra vez y se repite una vez.
        do { try escribir(wav.path + "\n") } catch ErrorVoz.cerrado {
            try arrancar()
            try escribir(wav.path + "\n")
        }
        while true {
            switch SalidaVoz.leer(try leerLinea()) {
            case let .texto(t, _): return t
            case let .error(m): throw ErrorVoz.motor(m)
            case .listo, .ruido: continue
            }
        }
    }

    private func arrancar() throws {
        cerrar(suave: false)
        let p = Process()
        p.executableURL = ayudante
        p.arguments = [modelo.path, idioma]
        let i = Pipe(), o = Pipe()
        p.standardInput = i
        p.standardOutput = o
        p.standardError = FileHandle.nullDevice
        // Escribir a un ayudante muerto no debe tirar la app con SIGPIPE: falla la escritura y ya.
        _ = fcntl(i.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try p.run() } catch {
            cerrojo.withLock { _roto = true }
            throw ErrorVoz.noArranca(error.localizedDescription)
        }
        cerrojo.withLock { proceso = p; _ultimoPid = p.processIdentifier }
        entrada = i.fileHandleForWriting
        salida = o.fileHandleForReading
        pendiente = Data()
        do {
            while true {
                switch SalidaVoz.leer(try leerLinea()) {
                case .listo: return
                case let .error(m): throw ErrorVoz.noArranca(m)
                case .texto, .ruido: continue
                }
            }
        } catch {
            cerrojo.withLock { _roto = true }
            cerrar(suave: false)
            if let e = error as? ErrorVoz, e != .cerrado { throw e }
            throw ErrorVoz.noArranca("se cerró al cargar")
        }
    }

    private func escribir(_ s: String) throws {
        guard let entrada else { throw ErrorVoz.cerrado }
        do { try entrada.write(contentsOf: Data(s.utf8)) } catch { cerrar(suave: false); throw ErrorVoz.cerrado }
    }

    private func leerLinea() throws -> String {
        let vigia = DispatchWorkItem { [weak self] in self?.cerrojo.withLock { self?.proceso }?.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + espera, execute: vigia)
        defer { vigia.cancel() }
        while true {
            if let n = pendiente.firstIndex(of: 0x0A) {
                let linea = String(decoding: pendiente[pendiente.startIndex..<n], as: UTF8.self)
                pendiente.removeSubrange(pendiente.startIndex...n)
                return linea
            }
            // `read(2)` devuelve lo que haya; `FileHandle.read(upToCount:)` esperaría a llenar el trozo entero.
            var trozo = [UInt8](repeating: 0, count: 65_536)
            let n = salida.map { s in trozo.withUnsafeMutableBytes { Darwin.read(s.fileDescriptor, $0.baseAddress, $0.count) } } ?? 0
            guard n > 0 else {
                cerrar(suave: false)
                throw ErrorVoz.cerrado
            }
            pendiente.append(contentsOf: trozo[0..<n])
        }
    }

    private func programarParada() {
        temporizador?.cancel()
        let t = DispatchSource.makeTimerSource(queue: cola)
        t.schedule(deadline: .now() + inactividad)
        t.setEventHandler { [weak self] in
            guard let self, Inactividad.toca(ultimoUso: self.ultimoUso, ahora: Date(), limite: self.inactividad) else { return }
            self.cerrar(suave: true)
        }
        t.resume()
        temporizador = t
    }

    /// Suave: cierra stdin y el ayudante libera el modelo y sale; si no, SIGTERM. No espera aquí: `parar()` llega desde
    /// el actor principal y `waitUntilExit` lo bloqueaba entero (visto en las pruebas). Si a los 2 s sigue, SIGKILL.
    private func cerrar(suave: Bool) {
        temporizador?.cancel(); temporizador = nil
        let p = cerrojo.withLock { () -> Process? in let p = proceso; proceso = nil; return p }
        try? entrada?.close(); entrada = nil
        try? salida?.close(); salida = nil
        pendiente = Data()
        guard let p else { return }
        if !suave && p.isRunning { p.terminate() }
        let rezagado = p
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if rezagado.isRunning { kill(rezagado.processIdentifier, SIGKILL) }
        }
    }
}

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
