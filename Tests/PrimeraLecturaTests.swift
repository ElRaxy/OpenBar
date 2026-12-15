// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// La primera lectura de los transcripts, a la vez (VanguardIA fork, 15-12): los mismos hechos que leyendo uno tras
/// otro, en el mismo orden, y sin esperar a la suma.
enum PrimeraLecturaTests {
    static func run(_ suite: TestSuite) {
        suite.run("primera lectura: mismos hechos") { mismos(suite) }
        suite.run("primera lectura: a la vez") { aLaVez(suite) }
        suite.run("primera lectura: cableado") { cableado(suite) }
    }

    static func transcript(_ carpeta: URL, _ nombre: String, vueltas: Int, rama: String) -> String {
        var texto = ""
        for i in 0..<vueltas {
            let hora = String(format: "2026-12-15T06:%02d:%02d.000Z", i / 60 % 60, i % 60)
            texto += #"{"type":"assistant","timestamp":"\#(hora)","sessionId":"\#(nombre)","gitBranch":"\#(rama)","message":{"model":"claude-opus-5-5","id":"m\#(i)","role":"assistant","content":[{"type":"tool_use","id":"t\#(i)","name":"Bash","input":{"command":"ls \#(i)"}}],"usage":{"input_tokens":3,"output_tokens":20}}}"# + "\n"
            texto += #"{"type":"user","timestamp":"\#(hora)","sessionId":"\#(nombre)","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t\#(i)","content":"ok"}]}}"# + "\n"
        }
        let ruta = carpeta.appending(path: nombre + ".jsonl").path
        FileManager.default.createFile(atPath: ruta, contents: Data(texto.utf8))
        return ruta
    }

    static func carpeta() -> URL {
        let carpeta = FileManager.default.temporaryDirectory.appending(path: "primera-lectura-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
        return carpeta
    }

    static func mismos(_ suite: TestSuite) {
        let dir = carpeta()
        defer { try? FileManager.default.removeItem(at: dir) }
        let rutas = [transcript(dir, "a", vueltas: 40, rama: "main"), transcript(dir, "b", vueltas: 3, rama: "feat/b"),
                     transcript(dir, "c", vueltas: 120, rama: "feat/c")]
        let ahora = Date(timeIntervalSince1970: 1_797_000_000)
        let politica = ClaudeContentPolicy(previews: true)
        let juntas = PrimeraLectura.leer(rutas, policy: politica, now: ahora)
        let sueltas = rutas.map { PrimeraLectura.leerUna($0, policy: politica, now: ahora) }
        suite.expect(juntas.count == 3, "una lectura por ruta")
        suite.expect(juntas.map(\.hechos) == sueltas.map(\.hechos), "los mismos hechos, en el orden de las rutas")
        suite.expect(juntas.map(\.cursor.offset) == sueltas.map(\.cursor.offset), "cada cursor al final de su fichero")
        suite.expect(juntas.map(\.cursor.path) == rutas, "cada cursor con su ruta")
        suite.expect(juntas[1].hechos.contains(.branch("feat/b")) && !juntas[1].hechos.contains(.branch("feat/c")),
                     "los hechos de un fichero no se mezclan con los de otro")
        // Lo que se añade después lo lee el cursor guardado, como un tick normal.
        let mas = #"{"type":"assistant","timestamp":"2026-12-15T07:00:00.000Z","sessionId":"b","gitBranch":"feat/b2","message":{"model":"claude-opus-5-5","id":"mx","role":"assistant","content":[],"usage":{"input_tokens":1,"output_tokens":1}}}"# + "\n"
        if let handle = FileHandle(forWritingAtPath: rutas[1]) {
            handle.seekToEndOfFile()
            handle.write(Data(mas.utf8))
            try? handle.close()
        }
        var lector = juntas[1].lector
        var nuevos: [ClaudeTranscriptFact] = []
        AgentLogReader.readAppended(juntas[1].cursor) { nuevos += lector.parse($0, now: ahora) }
        suite.expect(nuevos.contains(.branch("feat/b2")) && nuevos.count < 6, "el siguiente tick lee solo lo nuevo: \(nuevos.count)")
    }

    /// Cuatro lecturas de 0,2 s: a la vez, coinciden al menos dos; una tras otra, nunca.
    static func aLaVez(_ suite: TestSuite) {
        let cerrojo = NSLock()
        var dentro = 0, maximo = 0
        let vacio = PrimeraLectura.Leido(cursor: AgentLogCursor(path: "/nada", provider: .claude),
                                         lector: ClaudeTranscriptReader(policy: ClaudeContentPolicy(), path: "/nada"), hechos: [])
        let inicio = Date()
        _ = PrimeraLectura.leer(["1", "2", "3", "4"], policy: ClaudeContentPolicy(), now: Date()) { _ in
            cerrojo.withLock { dentro += 1; maximo = max(maximo, dentro) }
            Thread.sleep(forTimeInterval: 0.2)
            cerrojo.withLock { dentro -= 1 }
            return vacio
        }
        let tardo = Date().timeIntervalSince(inicio)
        suite.expect(maximo >= 2, "coinciden al menos dos lecturas: \(maximo)")
        suite.expect(tardo < 0.7, "cuatro lecturas de 0,2 s tardan menos que su suma: \(tardo)")
    }

    static func cableado(_ suite: TestSuite) {
        let fuente = (try? String(contentsOfFile: "Sources/Openbar/Services/ClaudeSessions/ClaudeSessionService.swift",
                                  encoding: .utf8)) ?? ""
        let llamada = fuente.range(of: "leerPrimeras(records.filter { $0.host.remoteAlias == nil }, now: now)")
        let bucle = fuente.range(of: "for record in records where record.host.remoteAlias == nil {")
        suite.expect(llamada != nil && bucle != nil && llamada!.lowerBound < bucle!.lowerBound,
                     "el servicio lee las nuevas a la vez antes del bucle que las leería una a una")
        suite.expect(fuente.contains("PrimeraLectura.leer(nuevas.map(\\.ruta), policy: engine.policy, now: now)"),
                     "con la política del motor")
    }
}
