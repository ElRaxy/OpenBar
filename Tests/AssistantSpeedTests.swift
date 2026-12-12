// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// 12-12 (diagnóstico de la voz, propuestas 1-3): el ayudante arranca al pulsar, con prioridad de usuario, y el
/// registro deja los tiempos y los motivos de error sin nada de lo que dice Alex. El ayudante es un guion falso que
/// apunta cada arranque en un fichero: no hay micrófono ni motor de verdad.
enum AssistantSpeedTests {
    static func run(_ suite: TestSuite) {
        suite.run("assistant: precalentarArrancaUnaVez") { precalentarArrancaUnaVez(suite) }
        suite.run("assistant: precalentarAnuladoSeApagaSolo") { precalentarAnuladoSeApagaSolo(suite) }
        suite.run("assistant: precalentarSinAyudanteNoRompeElDictado") { precalentarSinAyudanteNoRompeElDictado(suite) }
        suite.run("assistant: actividadSeCierraSiempre") { actividadSeCierraSiempre(suite) }
        suite.run("assistant: registroSinLoDicho") { registroSinLoDicho(suite) }
        suite.run("assistant: velocidadCableado") { velocidadCableado(suite) }
    }

    /// Un ayudante falso: apunta el arranque en `$1` (el «modelo»), dice listo y contesta «hola» a cada WAV.
    private static func ayudanteFalso() -> (carpeta: URL, ayudante: URL, contador: URL) {
        let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent("voz-falsa-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
        let ayudante = carpeta.appendingPathComponent("muster-voz")
        let guion = """
        #!/bin/sh
        echo arranque >> "$1"
        echo '{"listo":true,"carga_ms":7,"backend":"falso"}'
        while IFS= read -r linea; do echo '{"texto":"hola","ms":3}'; done
        """
        FileManager.default.createFile(atPath: ayudante.path, contents: Data(guion.utf8),
                                       attributes: [.posixPermissions: 0o755])
        return (carpeta, ayudante, carpeta.appendingPathComponent("arranques.txt"))
    }

    private static func arranques(_ contador: URL) -> Int {
        ((try? String(contentsOf: contador, encoding: .utf8)) ?? "").split(separator: "\n").count
    }

    private static func esperar(_ hasta: TimeInterval = 3, _ condicion: () -> Bool) -> Bool {
        let limite = Date().addingTimeInterval(hasta)
        while !condicion() {
            if Date() > limite { return false }
            usleep(20_000)
        }
        return true
    }

    private static func transcribir(_ proceso: ProcesoVoz, _ wav: URL) -> Result<String, Error> {
        let hecho = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var resultado: Result<String, Error> = .failure(ErrorVoz.cerrado)
        Task.detached {
            do { resultado = .success(try await proceso.transcribir(wav)) } catch { resultado = .failure(error) }
            hecho.signal()
        }
        _ = hecho.wait(timeout: .now() + 10)
        return resultado
    }

    static func precalentarArrancaUnaVez(_ suite: TestSuite) {
        let falso = ayudanteFalso()
        defer { try? FileManager.default.removeItem(at: falso.carpeta) }
        let proceso = ProcesoVoz(ayudante: falso.ayudante, modelo: falso.contador, inactividad: 30, espera: 5)
        defer { proceso.parar() }
        proceso.precalentar()
        proceso.precalentar()
        suite.expect(esperar { proceso.pid != nil }, "precalentar deja el ayudante vivo sin dictar nada")
        let wav = falso.carpeta.appendingPathComponent("a.wav")
        let primero = transcribir(proceso, wav)
        suite.expect((try? primero.get()) == "hola", "el dictado usa el ayudante ya arrancado")
        suite.expect(arranques(falso.contador) == 1, "dos precalentar y un dictado arrancan el ayudante una sola vez; obtuvo \(arranques(falso.contador))")
        let medida = proceso.ultimaMedida
        suite.expect(medida?.ayudante == .precalentado && medida?.cargaMs == 7 && medida?.motorMs == 3
                     && medida?.arranqueMs != nil, "la medida dice que lo arrancó precalentar, con carga_ms y ms del motor")
        _ = transcribir(proceso, wav)
        suite.expect(proceso.ultimaMedida?.ayudante == .yaVivo && proceso.ultimaMedida?.cargaMs == nil,
                     "el segundo dictado ya lo encuentra vivo")
        proceso.precalentar()
        _ = transcribir(proceso, wav)
        suite.expect(arranques(falso.contador) == 1, "precalentar con el ayudante vivo no lo vuelve a arrancar")
        let pid = proceso.pid
        proceso.parar()
        suite.expect(proceso.pid == nil, "parar lo quita")
        suite.expect(esperar { pid.map { kill($0, 0) != 0 } ?? false }, "y el proceso muere")
    }

    /// Una pulsación anulada deja el ayudante cargado hasta la inactividad, y luego se apaga solo; parar lo corta ya.
    static func precalentarAnuladoSeApagaSolo(_ suite: TestSuite) {
        let falso = ayudanteFalso()
        defer { try? FileManager.default.removeItem(at: falso.carpeta) }
        let proceso = ProcesoVoz(ayudante: falso.ayudante, modelo: falso.contador, inactividad: 0.4, espera: 5)
        defer { proceso.parar() }
        proceso.precalentar()
        suite.expect(esperar { proceso.pid != nil }, "precalentar lo arranca")
        let pid = proceso.ultimoPid
        suite.expect(esperar { proceso.pid == nil }, "sin dictado, se para solo tras la inactividad")
        suite.expect(esperar { pid.map { kill($0, 0) != 0 } ?? false }, "y no queda vivo")

        let otro = ProcesoVoz(ayudante: falso.ayudante, modelo: falso.contador, inactividad: 30, espera: 5)
        otro.precalentar()
        otro.parar()
        let ultimo = otro.ultimoPid
        suite.expect(otro.pid == nil, "precalentar y parar en seguida no deja el ayudante en marcha")
        suite.expect(esperar { ultimo.map { kill($0, 0) != 0 } ?? true }, "ni vivo")
    }

    static func precalentarSinAyudanteNoRompeElDictado(_ suite: TestSuite) {
        let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent("voz-sin-\(UUID().uuidString)")
        let proceso = ProcesoVoz(ayudante: carpeta.appendingPathComponent("no-existe"),
                                 modelo: carpeta.appendingPathComponent("m"), inactividad: 30, espera: 2)
        defer { proceso.parar() }
        proceso.precalentar()
        suite.expect(esperar { proceso.roto }, "sin ayudante, precalentar no arranca nada y lo marca")
        guard case let .failure(error) = transcribir(proceso, carpeta.appendingPathComponent("a.wav")),
              case .noArranca = error as? ErrorVoz else {
            suite.expect(false, "el dictado dice que el motor no arranca")
            return
        }
        suite.expect(proceso.pid == nil, "y no queda nada vivo")
    }

    static func actividadSeCierraSiempre(_ suite: TestSuite) {
        final class Token {}
        var abiertas = 0, cerradas = 0
        var programadas: [(TimeInterval, () -> Void)] = []
        let actividad = ActividadVoz(tope: 90, empezar: { abiertas += 1; return Token() },
                                     terminar: { _ in cerradas += 1 },
                                     programar: { programadas.append(($0, $1)) })
        actividad.abrir()
        actividad.abrir()
        suite.expect(abiertas == 1 && actividad.abierta, "pulsar y empezar abren una sola actividad")
        actividad.cerrar()
        actividad.cerrar()
        suite.expect(cerradas == 1 && !actividad.abierta, "pintar la respuesta y parar la cierran una sola vez")
        programadas.first?.1()
        suite.expect(cerradas == 1, "el tope de una actividad ya cerrada no cierra nada más")
        actividad.abrir()
        suite.expect(abiertas == 2 && programadas.last?.0 == 90, "la siguiente pulsación abre otra, con su tope de 90 s")
        programadas.last?.1()
        suite.expect(cerradas == 2 && !actividad.abierta, "si nada la cierra, el tope la cierra")
        programadas.first?.1()
        actividad.abrir()
        programadas[1].1()
        suite.expect(actividad.abierta, "el tope de una actividad vieja no cierra la nueva")
        actividad.cerrar()
        suite.expect(abiertas == cerradas, "cada actividad abierta se cierra")
    }

    private struct ErrorDePrueba: Error {}

    static func registroSinLoDicho(_ suite: TestSuite) {
        let frio = MedidaDictado(ayudante: .alSoltar, cargaMs: 83, arranqueMs: 120, motorMs: 31, totalMs: 160)
        suite.expect(frio.registro(soltarATextoMs: 420, audioMs: 1350)
                     == "asistente: dictado motor_ms=31 total_ms=160 ayudante=al_soltar carga_ms=83 arranque_ms=120 soltar_a_texto_ms=420 audio_ms=1350",
                     "el registro del dictado en frío lleva carga_ms, arranque y soltar → texto")
        let caliente = MedidaDictado(ayudante: .yaVivo, cargaMs: nil, arranqueMs: nil, motorMs: 18, totalMs: 20)
        suite.expect(caliente.registro(soltarATextoMs: nil, audioMs: 900)
                     == "asistente: dictado motor_ms=18 total_ms=20 ayudante=ya_vivo audio_ms=900", "en caliente, sin carga")
        suite.expect(MotivoVoz.de(ErrorVoz.noArranca("dyld: falta libggml")) == "motor_no_arranca(dyld: falta libggml)"
                     && MotivoVoz.de(ErrorVoz.cerrado) == "motor_cerrado" && MotivoVoz.de(ErrorVoz.microfono) == "microfono_sin_audio"
                     && MotivoVoz.de(ErrorDePrueba()) == "otro(ErrorDePrueba)", "cada error de voz tiene su motivo")
    }

    /// El servicio y la isla no entran en el binario de tests: el cableado se comprueba en el fuente.
    static func velocidadCableado(_ suite: TestSuite) {
        let leer = { (ruta: String) in (try? String(contentsOfFile: ruta, encoding: .utf8)) ?? "" }
        let servicio = leer("Sources/Openbar/Services/Assistant/AssistantVoiceService.swift")
        let proceso = leer("Sources/Openbar/Services/Assistant/AssistantVoiceProcess.swift")
        guard let preparar = servicio.range(of: "    private func preparar() {"),
              let fin = servicio.range(of: "\n    }\n", range: preparar.upperBound..<servicio.endIndex) else {
            suite.expect(false, "no se pudo leer preparar()")
            return
        }
        let cuerpo = servicio[preparar.upperBound..<fin.lowerBound]
        suite.expect(cuerpo.contains("actividad.abrir()") && cuerpo.contains(".precalentar()"),
                     "pulsar abre la actividad y precalienta el ayudante")
        suite.expect(proceso.contains("p.qualityOfService = .userInitiated")
                     && proceso.contains(#"DispatchQueue(label: "muster-voz", qos: .userInitiated)"#),
                     "el ayudante y su cola van con prioridad de usuario")
        suite.expect(servicio.contains("beginActivity(options: .userInitiated"), "la app sale de App Nap mientras dicta")
        for funcion in ["    func stop() {", "    func cerrar() {", "    private func anular() {", "    private func mostrar(_ nueva: CajaAsistente?) {"] {
            guard let inicio = servicio.range(of: funcion),
                  let final = servicio.range(of: "\n    }\n", range: inicio.upperBound..<servicio.endIndex) else {
                suite.expect(false, "no se pudo leer \(funcion)")
                continue
            }
            suite.expect(servicio[inicio.upperBound..<final.lowerBound].contains("actividad.cerrar()"),
                         "\(funcion.trimmingCharacters(in: .whitespaces)) cierra la actividad")
        }
        let lineas = servicio.split(separator: "\n")
        let errores = lineas.indices.filter { lineas[$0].contains("nivel: .error") }
        suite.expect(!errores.isEmpty && errores.allSatisfy { i in
            (i..<min(i + 2, lineas.count)).contains { lineas[$0].contains("motivo:") }
        }, "cada aviso de error deja su motivo en el registro")
        let registros = lineas.filter { $0.contains("DiagnosticsLog.info(") }
        suite.expect(!registros.isEmpty && registros.allSatisfy { !$0.contains("\\(texto") && !$0.contains("\\(encargo") && !$0.contains("\\(recuerdo") },
                     "el registro nunca lleva lo que dijo Alex")
    }
}
