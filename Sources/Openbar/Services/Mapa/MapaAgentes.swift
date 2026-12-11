// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

struct MapaNodo: Decodable, Equatable, Sendable {
    var id: String
    var tipo: String?
    var nombre: String?
    var titulo: String?
    var estado: String?
    var padre: String?
    var nivel: String?
    var resumen: String?
    var herramienta: String?
    var modoPermisos: String?
    var hibernada: Bool
    var okCommit: Bool
    var okPermiso: Bool

    init(id: String, tipo: String? = "claude", nombre: String? = nil, titulo: String? = nil, estado: String? = nil,
         padre: String? = nil, nivel: String? = nil, resumen: String? = nil, herramienta: String? = nil,
         modoPermisos: String? = nil, hibernada: Bool = false, okCommit: Bool = false, okPermiso: Bool = false) {
        self.id = id
        self.tipo = tipo
        self.nombre = nombre
        self.titulo = titulo
        self.estado = estado
        self.padre = padre
        self.nivel = nivel
        self.resumen = resumen
        self.herramienta = herramienta
        self.modoPermisos = modoPermisos
        self.hibernada = hibernada
        // Un nodo ok_* es un OK pendiente aunque no traiga el objeto `pide`, igual que al decodificarlo.
        self.okCommit = okCommit || tipo == "ok_commit"
        self.okPermiso = okPermiso || tipo == "ok_permiso"
    }

    private enum CodingKeys: String, CodingKey {
        case id, tipo, nombre, titulo, estado, padre, nivel, resumen, herramienta, hibernada, pide
        case modoPermisos = "modo_permisos"
    }

    private enum ClavesPide: String, CodingKey {
        case okCommit = "ok_commit"
        case okPermiso = "ok_permiso"
    }

    /// Un campo nuevo o mal formado no debe ocultar una sesión identificable.
    init(from decoder: Decoder) throws {
        let campos = try decoder.container(keyedBy: CodingKeys.self)
        id = try campos.decode(String.self, forKey: .id)
        tipo = try? campos.decodeIfPresent(String.self, forKey: .tipo)
        nombre = try? campos.decodeIfPresent(String.self, forKey: .nombre)
        titulo = try? campos.decodeIfPresent(String.self, forKey: .titulo)
        estado = try? campos.decodeIfPresent(String.self, forKey: .estado)
        padre = try? campos.decodeIfPresent(String.self, forKey: .padre)
        nivel = try? campos.decodeIfPresent(String.self, forKey: .nivel)
        resumen = try? campos.decodeIfPresent(String.self, forKey: .resumen)
        herramienta = try? campos.decodeIfPresent(String.self, forKey: .herramienta)
        modoPermisos = try? campos.decodeIfPresent(String.self, forKey: .modoPermisos)
        hibernada = (try? campos.decodeIfPresent(Bool.self, forKey: .hibernada)) == true

        let pide = try? campos.nestedContainer(keyedBy: ClavesPide.self, forKey: .pide)
        let commit = pide.flatMap { try? $0.nestedContainer(keyedBy: ClavesPide.self, forKey: .okCommit) }
        let permiso = pide.flatMap { try? $0.nestedContainer(keyedBy: ClavesPide.self, forKey: .okPermiso) }
        okCommit = tipo == "ok_commit" || commit != nil
        okPermiso = tipo == "ok_permiso" || permiso != nil
    }

    var etiqueta: String {
        if let titulo = titulo?.trimmingCharacters(in: .whitespacesAndNewlines), !titulo.isEmpty {
            return titulo
        }
        let nombre = nombre?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let pareceId = nombre.range(of: "^cc-|^[a-f0-9-]{8,}$", options: [.regularExpression, .caseInsensitive]) != nil
        return nombre.isEmpty || pareceId ? "Sesión sin nombre" : nombre
    }

    var enBypass: Bool { modoPermisos == "bypassPermissions" }

    var enMarcha: Bool { !hibernada && (estado == "trabajando" || estado == "sin_avance") }
}

struct MapaEstado: Decodable, Equatable, Sendable {
    var nodos: [MapaNodo]

    init(nodos: [MapaNodo]) {
        self.nodos = nodos
    }

    private struct ElementoTolerante: Decodable {
        let nodo: MapaNodo?

        init(from decoder: Decoder) throws {
            nodo = try? MapaNodo(from: decoder)
        }
    }

    private struct Envoltorio: Decodable {
        let nodos: [ElementoTolerante]
    }

    /// Un elemento roto no debe descartar los demás nodos del Mapa.
    init(from decoder: Decoder) throws {
        nodos = try Envoltorio(from: decoder).nodos.compactMap(\.nodo)
    }

    static func decodificar(_ datos: Data) -> MapaEstado? {
        guard let cuerpo = try? JSONDecoder().decode(Envoltorio.self, from: datos) else { return nil }
        return MapaEstado(nodos: cuerpo.nodos.compactMap(\.nodo))
    }
}

enum MapaLectura: Equatable, Sendable {
    case estado(MapaEstado)
    case sinToken
    case noAutorizado
    case sinRespuesta

    static func de(hayToken: Bool, codigo: Int?, cuerpo: Data?) -> MapaLectura {
        guard hayToken else { return .sinToken }
        if codigo == 401 || codigo == 403 { return .noAutorizado }
        guard codigo == 200, let cuerpo, let estado = MapaEstado.decodificar(cuerpo) else {
            return .sinRespuesta
        }
        return .estado(estado)
    }
}

/// Evita que una lectura lenta haga parpadear la tarjeta.
struct MapaConexion: Sendable {
    static let fallosParaOcultar = 3
    private(set) var fallos = 0
    private(set) var ultimo: MapaEstado? = nil

    init() {}

    mutating func registrar(_ lectura: MapaLectura) -> MapaEstado? {
        switch lectura {
        case let .estado(estado):
            fallos = 0
            ultimo = estado
        case .sinToken, .noAutorizado:
            fallos = 0
            ultimo = nil
        case .sinRespuesta:
            fallos += 1
            if fallos >= Self.fallosParaOcultar { ultimo = nil }
        }
        return ultimo
    }
}

struct MapaTarjeta: Equatable, Sendable {
    struct Orquestador: Equatable, Sendable {
        var id: String
        var nombre: String
        var estado: String
        var enBypass: Bool
        var trabaja: Bool
        var espera: Bool
    }

    struct Delegada: Equatable, Sendable, Identifiable {
        var id: String
        var nombre: String
        var agente: String
    }

    var orquestador: Orquestador?
    /// Vacía cuando no caben una por línea: entonces sale `lineaDelegadas`.
    var delegadas: [Delegada]
    var delegadasEnMarcha: Int
    var delegadasSinAvance: Int
    var oksCommit: Int
    var oksPermiso: Int

    static let maxDelegadas = 2
    /// Cabecera incluida: la tarjeta no empuja la lista de sesiones más abajo.
    static let maxLineas = 4
    static let titulo = "Mapa de agentes"
    static let avisoBypass = "En bypass: no le llegan tus mensajes"

    static func componer(_ estado: MapaEstado?) -> MapaTarjeta? {
        guard let estado else { return nil }
        let elegido = Self.orquestador(estado)
        let orquestador = elegido.map { nodo in
            Orquestador(id: nodo.id, nombre: nodo.etiqueta, estado: textoEstado(nodo.estado),
                        enBypass: nodo.enBypass, trabaja: nodo.enMarcha, espera: nodo.estado == "te_necesita")
        }
        let enMarcha = estado.nodos.filter {
            $0.padre != nil && ($0.tipo == "claude" || $0.tipo == "codex") && $0.enMarcha && $0.id != elegido?.id
        }
        let oksCommit = estado.nodos.filter { !$0.hibernada && $0.okCommit }.count
        let oksPermiso = estado.nodos.filter { !$0.hibernada && $0.okPermiso }.count
        guard orquestador != nil || !enMarcha.isEmpty || oksCommit > 0 || oksPermiso > 0 else { return nil }
        // Cabecera, orquestador y OK tienen su línea; las delegadas van una por línea solo si caben todas.
        let fijas = 1 + (orquestador == nil ? 0 : 1) + (oksCommit + oksPermiso > 0 ? 1 : 0)
        let caben = enMarcha.count <= min(maxDelegadas, maxLineas - fijas)
        let delegadas = caben ? enMarcha.map {
            Delegada(id: $0.id, nombre: $0.etiqueta, agente: $0.tipo == "codex" ? "Codex" : "Claude")
        } : []
        return MapaTarjeta(orquestador: orquestador, delegadas: delegadas, delegadasEnMarcha: enMarcha.count,
                           delegadasSinAvance: enMarcha.filter { $0.estado == "sin_avance" }.count,
                           oksCommit: oksCommit, oksPermiso: oksPermiso)
    }

    /// La tarjeta ya enseña al orquestador: la lista de abajo no lo repite, salvo que te espere, porque su
    /// pregunta o su permiso se contestan en la fila.
    static func sesionesDebajo(_ sesiones: [ClaudeSession], orquestador id: String?) -> [ClaudeSession] {
        guard let id else { return sesiones }
        return sesiones.filter { $0.id != id || $0.phase.isWaiting }
    }

    static func orquestador(_ estado: MapaEstado) -> MapaNodo? {
        estado.nodos.enumerated()
            .filter { !$0.element.hibernada && ($0.element.nivel == "central" || $0.element.nivel == "area") }
            .sorted { izquierda, derecha in
                let primera = (izquierda.element.nivel == "central" ? 0 : 1,
                               izquierda.element.tipo == "claude" ? 0 : 1, izquierda.offset)
                let segunda = (derecha.element.nivel == "central" ? 0 : 1,
                               derecha.element.tipo == "claude" ? 0 : 1, derecha.offset)
                return primera < segunda
            }
            .first?.element
    }

    static func textoEstado(_ estado: String?) -> String {
        switch estado {
        case "trabajando": "trabajando"
        case "sin_avance": "sin avance"
        case "te_necesita": "te espera"
        case "lista": "lista"
        case "parada": "parada"
        case "fallida": "ha fallado"
        case "desconectada": "desconectada"
        default: "no consta"
        }
    }

    var lineaOks: String? {
        if oksCommit > 0 && oksPermiso > 0 {
            return "\(oksCommit + oksPermiso) OK te esperan: \(oksCommit) de commit, \(oksPermiso) de permiso"
        }
        if oksCommit > 0 {
            return oksCommit == 1 ? "1 OK de commit te espera" : "\(oksCommit) OK de commit te esperan"
        }
        if oksPermiso > 0 {
            return oksPermiso == 1 ? "1 OK de permiso te espera" : "\(oksPermiso) OK de permiso te esperan"
        }
        return nil
    }

    var lineaDelegadas: String? {
        guard delegadas.isEmpty, delegadasEnMarcha > 0 else { return nil }
        let n = delegadasEnMarcha, quietas = delegadasSinAvance
        if quietas == 0 { return n == 1 ? "1 delegada trabajando" : "\(n) delegadas trabajando" }
        if quietas == n { return n == 1 ? "1 delegada sin avance" : "\(n) delegadas sin avance" }
        return "\(n) delegadas, \(quietas) sin avance"
    }

    var lineas: Int {
        1 + (orquestador == nil ? 0 : 1) + max(delegadas.count, lineaDelegadas == nil ? 0 : 1) + (lineaOks == nil ? 0 : 1)
    }
}

enum MapaDestino: Equatable, Sendable {
    case sesion(String)
    case mapa(vista: String)

    static func orquestador(_ id: String, sesiones: Set<String>) -> MapaDestino {
        sesiones.contains(id) ? .sesion(id) : .mapa(vista: "arbol")
    }
}

enum MapaPeticion {
    static let puerto = 8765
    static let vistas = ["bandeja", "carga", "mesas", "arbol", "equipos"]

    static var rutaToken: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/vanguardia-mapa/token").path
    }

    static func leerToken(_ ruta: String) -> String? {
        guard let contenido = try? String(contentsOfFile: ruta, encoding: .utf8) else { return nil }
        let token = contenido.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, token.unicodeScalars.allSatisfy({ (0x21...0x7e).contains($0.value) }) else { return nil }
        return token
    }

    static func estado(token: String) -> URLRequest {
        var peticion = URLRequest(url: URL(string: "http://127.0.0.1:\(puerto)/api/estado")!)
        peticion.httpMethod = "GET"
        peticion.setValue(token, forHTTPHeaderField: "X-Mapa-Token")
        peticion.setValue("openbar", forHTTPHeaderField: "X-Mapa-Cliente")
        peticion.timeoutInterval = 1.5
        return peticion
    }

    static func abrir(vista: String, token: String) -> URLRequest? {
        guard vistas.contains(vista), let cuerpo = try? JSONSerialization.data(withJSONObject: ["v": vista]) else {
            return nil
        }
        var peticion = URLRequest(url: URL(string: "http://127.0.0.1:\(puerto)/api/abrir-mapa")!)
        peticion.httpMethod = "POST"
        peticion.setValue(token, forHTTPHeaderField: "X-Mapa-Token")
        peticion.setValue("openbar", forHTTPHeaderField: "X-Mapa-Cliente")
        peticion.setValue("http://127.0.0.1:\(puerto)", forHTTPHeaderField: "Origin")
        peticion.setValue("application/json", forHTTPHeaderField: "Content-Type")
        peticion.httpBody = cuerpo
        peticion.timeoutInterval = 6
        return peticion
    }
}
