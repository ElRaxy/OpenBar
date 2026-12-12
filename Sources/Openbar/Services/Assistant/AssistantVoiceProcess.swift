// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy
//
// El proceso `muster-voz` (ProcesoVoz) y su error, separados de AssistantVoiceCapture.swift (12-12) para probar el
// arranque con un ayudante falso: aquí no hay micrófono ni AVFoundation.

import Darwin
import Foundation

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

    /// 12-12: con prioridad de usuario; en segundo plano el arranque en frío medía 1161 ms frente a 121 (diagnóstico).
    private let cola = DispatchQueue(label: "muster-voz", qos: .userInitiated)
    private let cerrojo = NSLock()
    private var proceso: Process?
    private var entrada: FileHandle?
    private var salida: FileHandle?
    private var pendiente = Data()
    private var ultimoUso = Date()
    private var temporizador: DispatchSourceTimer?
    private var _roto = false
    private var _ultimoPid: Int32?
    /// El arranque que aún no ha servido ningún dictado (quién lo hizo y lo que tardó), y la medida del último dictado.
    private var arranquePendiente: (origen: MedidaDictado.Ayudante, cargaMs: Int, arranqueMs: Int)?
    private var _ultimaMedida: MedidaDictado?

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
    /// Tiempos del último dictado (sin el texto): el servicio los deja en el registro.
    var ultimaMedida: MedidaDictado? { cerrojo.withLock { _ultimaMedida } }

    func transcribir(_ wav: URL) async throws -> String {
        let pedido = Date()
        return try await withCheckedThrowingContinuation { c in
            cola.async { c.resume(with: Result { try self.transcribirYa(wav, pedido: pedido) }) }
        }
    }

    /// 12-12: arranca el ayudante al pulsar ⌥ derecha si no está vivo, para que al soltar ya esté cargado (Alex mantiene
    /// la tecla 1,36 s de mediana y el arranque en frío son 0,12 s). No transcribe nada; si falla, el dictado lo vuelve a
    /// intentar al soltar y dice el error entonces. Si no llega ningún dictado, se para solo tras `inactividad`.
    func precalentar() {
        cola.async {
            guard self.cerrojo.withLock({ self.proceso?.isRunning != true }) else { return }
            try? self.arrancar(origen: .precalentado)
            self.ultimoUso = Date()
            self.programarParada()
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

    private func transcribirYa(_ wav: URL, pedido: Date) throws -> String {
        if cerrojo.withLock({ proceso?.isRunning != true }) { try arrancar(origen: .alSoltar) }
        defer { ultimoUso = Date(); programarParada() }
        // Si murió entre dos dictados y aún no consta, la escritura falla: se arranca otra vez y se repite una vez.
        do { try escribir(wav.path + "\n") } catch ErrorVoz.cerrado {
            try arrancar(origen: .alSoltar)
            try escribir(wav.path + "\n")
        }
        while true {
            switch SalidaVoz.leer(try leerLinea()) {
            case let .texto(t, ms):
                let arranque = arranquePendiente
                arranquePendiente = nil
                let medida = MedidaDictado(ayudante: arranque?.origen ?? .yaVivo, cargaMs: arranque?.cargaMs,
                                           arranqueMs: arranque?.arranqueMs, motorMs: ms,
                                           totalMs: Int(Date().timeIntervalSince(pedido) * 1000))
                cerrojo.withLock { _ultimaMedida = medida }
                return t
            case let .error(m): throw ErrorVoz.motor(m)
            case .listo, .ruido: continue
            }
        }
    }

    private func arrancar(origen: MedidaDictado.Ayudante) throws {
        cerrar(suave: false)
        let inicio = Date()
        let p = Process()
        p.executableURL = ayudante
        p.arguments = [modelo.path, idioma]
        // 12-12: sin esto, el ayudante de una app LSUIElement corre con prioridad de fondo (App Nap).
        p.qualityOfService = .userInitiated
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
                case let .listo(cargaMs, _):
                    arranquePendiente = (origen, cargaMs, Int(Date().timeIntervalSince(inicio) * 1000))
                    return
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
