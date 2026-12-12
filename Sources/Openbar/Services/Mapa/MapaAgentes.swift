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
    /// Segundos en su estado actual (`desde_s`).
    var desdeS: Double?
    var okCommit: Bool
    var okPermiso: Bool
    /// Con el nombre, la `instantanea` que pide /api/encargo para no escribir a otra sesión.
    var pid: Int?

    init(id: String, tipo: String? = "claude", nombre: String? = nil, titulo: String? = nil, estado: String? = nil,
         padre: String? = nil, nivel: String? = nil, resumen: String? = nil, herramienta: String? = nil,
         modoPermisos: String? = nil, hibernada: Bool = false, desdeS: Double? = nil, okCommit: Bool = false,
         okPermiso: Bool = false, pid: Int? = nil) {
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
        self.desdeS = desdeS
        // Un nodo ok_* es un OK pendiente aunque no traiga el objeto `pide`, igual que al decodificarlo.
        self.okCommit = okCommit || tipo == "ok_commit"
        self.okPermiso = okPermiso || tipo == "ok_permiso"
        self.pid = pid
    }

    private enum CodingKeys: String, CodingKey {
        case id, tipo, nombre, titulo, estado, padre, nivel, resumen, herramienta, hibernada, pide, pid
        case modoPermisos = "modo_permisos"
        case desdeS = "desde_s"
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
        desdeS = (try? campos.decodeIfPresent(Double.self, forKey: .desdeS)) ?? nil
        pid = (try? campos.decodeIfPresent(Int.self, forKey: .pid)) ?? nil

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
        return alias ?? "Sesión sin nombre"
    }

    /// El nombre corto del nodo («Biel»), si no es un id; el título va aparte.
    var alias: String? {
        let nombre = nombre?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let pareceId = nombre.range(of: "^cc-|^[a-f0-9-]{8,}$", options: [.regularExpression, .caseInsensitive]) != nil
        return nombre.isEmpty || pareceId ? nil : nombre
    }

    var enBypass: Bool { modoPermisos == "bypassPermissions" }

    var enMarcha: Bool { !hibernada && (estado == "trabajando" || estado == "sin_avance") }
}

struct MapaEstado: Decodable, Equatable, Sendable {
    var nodos: [MapaNodo]
    /// Los últimos encargos (`encargos.py`), para avisar de su resultado.
    var encargos: [MapaEncargo]

    init(nodos: [MapaNodo], encargos: [MapaEncargo] = []) {
        self.nodos = nodos
        self.encargos = encargos
    }

    private struct ElementoTolerante: Decodable {
        let nodo: MapaNodo?

        init(from decoder: Decoder) throws {
            nodo = try? MapaNodo(from: decoder)
        }
    }

    private struct Envoltorio: Decodable {
        let nodos: [ElementoTolerante]
        let encargos: MapaEncargos?
    }

    /// Un elemento roto no debe descartar los demás nodos del Mapa.
    init(from decoder: Decoder) throws {
        let cuerpo = try Envoltorio(from: decoder)
        nodos = cuerpo.nodos.compactMap(\.nodo)
        encargos = cuerpo.encargos?.lista ?? []
    }

    static func decodificar(_ datos: Data) -> MapaEstado? {
        guard let cuerpo = try? JSONDecoder().decode(Envoltorio.self, from: datos) else { return nil }
        return MapaEstado(nodos: cuerpo.nodos.compactMap(\.nodo), encargos: cuerpo.encargos?.lista ?? [])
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
        var enBypass: Bool
        var codex = false
        /// El estado tal como lo da el Mapa, para la fila de respaldo.
        var estadoMapa: String? = nil
        /// Desde cuándo está en ese estado, si el Mapa lo dice.
        var desde: Date? = nil
    }

    struct Delegada: Equatable, Sendable, Identifiable {
        var id: String
        var nombre: String
        var agente: String
        /// El nombre corto del nodo, si lo tiene; `nombre` es entonces su encargo.
        var alias: String? = nil
        var sinAvance = false
    }

    var orquestador: Orquestador?
    /// Las primeras en marcha, hasta `maxDelegadas`; el resto va en `lineaMas`.
    var delegadas: [Delegada]
    var delegadasEnMarcha: Int
    var oksCommit: Int
    var oksPermiso: Int

    static let maxDelegadas = 2
    static let titulo = "Mapa de agentes"
    static let avisoBypassCorto = "orquestador en bypass"
    /// La clave del grupo en `notchSessionsCollapsedGroups`, junto a las de proyecto y agente.
    static let claveGrupo = "mapa:agentes"
    static let avisoBypass = "En bypass: no le llegan tus mensajes"

    static func componer(_ estado: MapaEstado?, ahora: Date = Date()) -> MapaTarjeta? {
        guard let estado else { return nil }
        let elegido = Self.orquestador(estado)
        let orquestador = elegido.map { nodo in
            Orquestador(id: nodo.id, nombre: nodo.etiqueta, enBypass: nodo.enBypass,
                        codex: nodo.tipo == "codex", estadoMapa: nodo.estado,
                        // En segundos enteros, para que dos lecturas seguidas den la misma fecha.
                        desde: nodo.desdeS.map { Date(timeIntervalSince1970: (ahora.timeIntervalSince1970 - $0).rounded()) })
        }
        let enMarcha = estado.nodos.filter {
            $0.padre != nil && ($0.tipo == "claude" || $0.tipo == "codex") && $0.enMarcha && $0.id != elegido?.id
        }
        let oksCommit = estado.nodos.filter { !$0.hibernada && $0.okCommit }.count
        let oksPermiso = estado.nodos.filter { !$0.hibernada && $0.okPermiso }.count
        guard orquestador != nil || !enMarcha.isEmpty || oksCommit > 0 || oksPermiso > 0 else { return nil }
        let delegadas = enMarcha.prefix(maxDelegadas).map { nodo in
            let alias = nodo.alias.flatMap { $0 == nodo.etiqueta ? nil : $0 }
            return Delegada(id: nodo.id, nombre: nodo.etiqueta, agente: nodo.tipo == "codex" ? "Codex" : "Claude",
                            alias: alias, sinAvance: nodo.estado == "sin_avance")
        }
        return MapaTarjeta(orquestador: orquestador, delegadas: Array(delegadas), delegadasEnMarcha: enMarcha.count,
                           oksCommit: oksCommit, oksPermiso: oksPermiso)
    }

    /// La sesión que Openbar lista para el orquestador, cruzada por id: el `id` del nodo es el `sessionId` de
    /// Claude Code (`lector.py`), el mismo que `ClaudeSession.id`.
    func sesionDelOrquestador(_ sesiones: [ClaudeSession]) -> ClaudeSession? {
        guard let id = orquestador?.id else { return nil }
        return sesiones.first { $0.id == id }
    }

    /// El grupo del Mapa en Sesiones, con la fila del orquestador; si te espera, la cabecera lleva la mano (y plegada,
    /// el ámbar) como cualquier otro grupo.
    /// Plegado, la cabecera enseña la cara del orquestador y las de sus delegadas del raíl (12-12, N5); las que no
    /// caben van en «+N» (`delegadasMas`).
    func grupo(_ lider: ClaudeSession) -> NotchSessionGroup {
        NotchSessionGroup(key: Self.claveGrupo, kind: .project, title: Self.titulo,
                          sessions: [lider] + delegadas.map(Self.cara),
                          waiting: lider.phase.isWaiting ? 1 : 0)
    }

    /// Una delegada con la forma de una sesión, solo para su cara: su agente y, si trabaja, su color.
    static func cara(_ delegada: Delegada) -> ClaudeSession {
        var sesion = ClaudeSession(id: "mapa:delegada:" + delegada.id, pid: 0, cwd: "", project: titulo,
                                   name: delegada.alias ?? delegada.nombre, host: .unknown,
                                   phase: delegada.sinAvance ? .idle : .generating, phaseSince: desde,
                                   timeline: [], subagents: [], tokens: AgentTokens(), cost: 0, hooked: false)
        sesion.provider = delegada.agente == "Codex" ? .codex : .claude
        return sesion
    }

    /// La fila del orquestador sin «auto» cuando la cabecera ya avisa del bypass: una sola señal (12-12, N4).
    func filaDelOrquestador(_ lider: ClaudeSession) -> ClaudeSession {
        guard orquestador?.enBypass == true else { return lider }
        var fila = lider
        fila.autoMode = false
        return fila
    }

    /// Si el orquestador te espera: lo mismo que pone la mano en la cabecera (`grupo(_:).waiting`), con su sesión
    /// listada o, si Openbar no la lista, con la fila de respaldo del Mapa.
    func orquestadorEspera(_ sesiones: [ClaudeSession], ahora: Date) -> Bool {
        guard let lider = sesionDelOrquestador(sesiones) ?? orquestador.map({ Self.filaRespaldo($0, ahora: ahora) })
        else { return false }
        return grupo(lider).waiting > 0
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

    var oks: Int { oksCommit + oksPermiso }

    /// El contador de la cabecera del grupo: el orquestador y sus delegadas en marcha.
    var cuenta: Int { (orquestador == nil ? 0 : 1) + delegadasEnMarcha }

    /// Las delegadas en marcha que no caben en el raíl.
    var delegadasMas: Int { delegadasEnMarcha - delegadas.count }

    var lineaMas: String? { delegadasMas > 0 ? "\(delegadasMas) más" : nil }

    /// Las delegadas como compañeras de equipo (#311), para colgarlas del raíl del orquestador.
    var companeras: [ClaudeTeammate] {
        var usados = Set<String>()
        return delegadas.map { delegada in
            // El raíl identifica a cada compañera por su nombre: dos iguales se pisarían.
            var nombre = delegada.alias ?? delegada.nombre
            if usados.contains(nombre) { nombre += " · " + delegada.id }
            usados.insert(nombre)
            return ClaudeTeammate(name: nombre, agentType: delegada.agente.lowercased(),
                                  color: delegada.agente == "Codex" ? "blue" : "orange", pane: nil,
                                  state: delegada.sinAvance ? .idle : .working, since: Self.desde,
                                  task: delegada.alias == nil ? nil : delegada.nombre, asks: nil, activity: nil,
                                  requestID: nil)
        }
    }

    /// Fijo: el Mapa no dice desde cuándo trabaja cada delegada, y una fecha nueva en cada lectura reiniciaría
    /// la animación de su Clawd.
    static let desde = Date(timeIntervalSince1970: 0)

    /// La sesión del orquestador con sus delegadas detrás de sus compañeras de equipo, si las tiene.
    static func conDelegadas(_ sesion: ClaudeSession, _ tarjeta: MapaTarjeta) -> ClaudeSession {
        var copia = sesion
        let propias = sesion.team?.members ?? []
        copia.team = ClaudeTeam(name: sesion.team?.name ?? claveGrupo, members: propias + tarjeta.companeras)
        return copia
    }

    /// La fila del orquestador cuando Openbar no lista su sesión: los datos del Mapa con la forma de una sesión.
    static func filaRespaldo(_ orquestador: Orquestador, ahora: Date) -> ClaudeSession {
        var sesion = ClaudeSession(id: orquestador.id, pid: 0, cwd: "", project: titulo, name: orquestador.nombre,
                                   host: .unknown, phase: fase(orquestador.estadoMapa), phaseSince: orquestador.desde ?? ahora,
                                   timeline: [], subagents: [], tokens: AgentTokens(), cost: 0, hooked: false)
        sesion.provider = orquestador.codex ? .codex : .claude
        sesion.autoMode = orquestador.enBypass
        return sesion
    }

    static func fase(_ estado: String?) -> ClaudeSessionPhase {
        switch estado {
        case "trabajando", "sin_avance": .generating
        case "te_necesita": .waitingInput
        case "lista", "fallida": .finished
        default: .idle
        }
    }
}

/// El pliegue del grupo del Mapa en Sesiones: plegado por defecto y abierto solo mientras el orquestador te espera.
/// Lo que Alex pliega o despliega a mano se respeta hasta el siguiente flanco de la espera: al empezar a esperar se
/// abre, y al terminar vuelve a lo que Alex tenía fuera de las esperas (plegado si nunca lo abrió).
struct MapaPliegue: Equatable {
    /// En `notchSessionsCollapsedGroups`: Alex lo dejó abierto fuera de las esperas.
    static let claveAbierto = "mapa:abierto"
    /// Si el orquestador te esperaba en la última lectura.
    private(set) var esperando = false
    /// Lo que Alex eligió a mano durante esta espera (true, plegado); nil, abierto por la espera.
    private(set) var plegadoEnEspera: Bool? = nil

    func plegado(abiertoFuera: Bool) -> Bool { esperando ? plegadoEnEspera ?? false : !abiertoFuera }

    /// Una lectura nueva: en un flanco de la espera se olvida lo elegido durante la anterior.
    mutating func espera(_ ahora: Bool) {
        guard ahora != esperando else { return }
        esperando = ahora
        plegadoEnEspera = nil
    }

    /// Alex pulsa la cabecera. Devuelve el `abiertoFuera` que queda: solo cambia fuera de una espera.
    mutating func pulsar(abiertoFuera: Bool) -> Bool {
        guard !esperando else {
            plegadoEnEspera = !plegado(abiertoFuera: abiertoFuera)
            return abiertoFuera
        }
        return !abiertoFuera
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
