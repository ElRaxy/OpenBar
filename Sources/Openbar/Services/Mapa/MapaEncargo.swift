// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

struct MapaEncargo: Decodable, Equatable, Sendable {
    var id: String
    var texto: String
    var estado: String
    var resultado: String?
    /// 12-12 (muster 54fb65b): por qué falló la entrega y si el Mapa ya lo reentregó.
    var motivo: String?
    var reentregado = false

    init(id: String, texto: String = "", estado: String, resultado: String? = nil, motivo: String? = nil,
         reentregado: Bool = false) {
        self.id = id
        self.texto = texto
        self.estado = estado
        self.resultado = resultado
        self.motivo = motivo
        self.reentregado = reentregado
    }

    private enum Claves: String, CodingKey, Sendable {
        case id, texto, estado, resultado, motivo, reentrega
    }

    init(from decoder: Decoder) throws {
        let campos = try decoder.container(keyedBy: Claves.self)
        id = try campos.decode(String.self, forKey: .id)
        estado = try campos.decode(String.self, forKey: .estado)
        texto = (try? campos.decode(String.self, forKey: .texto)) ?? ""
        resultado = try? campos.decode(String.self, forKey: .resultado)
        motivo = try? campos.decode(String.self, forKey: .motivo)
        reentregado = (try? campos.decodeNil(forKey: .reentrega)) == false
    }

    var terminado: Bool { estado == "terminado" }
    /// Retenido por bypass y aún sin reentregar: el Mapa lo entregará cuando el orquestador salga de bypass.
    var esperaBypass: Bool { estado == "fallo" && motivo == EncargoVoz.retenido && !reentregado }
}

struct MapaEncargos: Decodable, Equatable, Sendable {
    var lista: [MapaEncargo]

    init(_ lista: [MapaEncargo] = []) {
        self.lista = lista
    }

    private struct ElementoTolerante: Decodable, Sendable {
        let encargo: MapaEncargo?

        init(from decoder: Decoder) {
            encargo = try? MapaEncargo(from: decoder)
        }
    }

    init(from decoder: Decoder) {
        // El envoltorio consume también el elemento roto para conservar los siguientes.
        let elementos = try? [ElementoTolerante](from: decoder)
        lista = elementos?.compactMap(\.encargo) ?? []
    }
}

extension MapaPeticion {
    static let maximoEncargo = 480
    static let esperaEncargo: TimeInterval = 8

    static func encargo(id: String, texto: String, pid: Int?, nombre: String?, token: String) -> URLRequest? {
        guard !id.isEmpty, !texto.isEmpty, texto.unicodeScalars.count <= maximoEncargo else { return nil }
        let valores: [Any] = [pid.map { $0 as Any } ?? NSNull(), nombre.map { $0 as Any } ?? NSNull()]
        guard let datosInstantanea = try? JSONSerialization.data(withJSONObject: valores),
              let instantanea = String(data: datosInstantanea, encoding: .utf8),
              let cuerpo = try? JSONSerialization.data(withJSONObject: [
                  "id": id, "texto": texto, "instantanea": instantanea
              ]),
              let url = URL(string: "http://127.0.0.1:\(puerto)/api/encargo") else { return nil }

        var peticion = URLRequest(url: url)
        peticion.httpMethod = "POST"
        peticion.setValue(token, forHTTPHeaderField: "X-Mapa-Token")
        peticion.setValue("openbar", forHTTPHeaderField: "X-Mapa-Cliente")
        peticion.setValue("http://127.0.0.1:\(puerto)", forHTTPHeaderField: "Origin")
        peticion.setValue("application/json", forHTTPHeaderField: "Content-Type")
        peticion.httpBody = cuerpo
        peticion.timeoutInterval = esperaEncargo
        return peticion
    }
}

extension MapaPeticion {
    /// 13-12: GET /api/encargo?id=<id>, para un encargo seguido que ya no sale entre los 20 últimos de /api/estado.
    static func encargoPorId(_ id: String, token: String) -> URLRequest? {
        guard EncargoAlOrquestador.idValido(id),
              let url = URL(string: "http://127.0.0.1:\(puerto)/api/encargo?id=\(id)") else { return nil }
        var peticion = URLRequest(url: url)
        peticion.httpMethod = "GET"
        peticion.setValue(token, forHTTPHeaderField: "X-Mapa-Token")
        peticion.setValue("openbar", forHTTPHeaderField: "X-Mapa-Cliente")
        peticion.timeoutInterval = 1.5
        return peticion
    }
}

enum RespuestaMapa: Equatable, Sendable {
    case http(Int, Data)
    case noConecta
    case sinRespuesta

    static func de(_ error: Error) -> RespuestaMapa {
        guard let error = error as? URLError else { return .sinRespuesta }
        switch error.code {
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet,
             .badURL, .unsupportedURL:
            return .noConecta
        default:
            return .sinRespuesta
        }
    }

    static func pedir(_ peticion: URLRequest, con sesion: URLSession) async -> RespuestaMapa {
        do {
            let (datos, respuesta) = try await sesion.data(for: peticion)
            guard let respuesta = respuesta as? HTTPURLResponse else { return .sinRespuesta }
            return .http(respuesta.statusCode, datos)
        } catch {
            return de(error)
        }
    }
}

enum EncargoNoEnviado: String, Equatable, Sendable {
    case sinToken, noAutorizado, mapaCaido, mapaSinEstado, sinOrquestador, orquestadorNoClaude, vacio, largo,
         rechazado, orquestadorFuera, encargosNoDisponibles, orquestadorDesconectado
}

enum NivelEncargo: Equatable, Sendable {
    case hecho, aviso, error
}

enum EncargoVoz: Equatable, Sendable {
    case enviado(id: String)
    case sinEntregar(id: String, motivo: String)
    case noConsta(id: String?)
    case noEnviado(EncargoNoEnviado)

    var texto: String {
        switch self {
        case let .enviado(id):
            return "Encargo enviado al orquestador · \(id)"
        case let .sinEntregar(id, motivo) where motivo == Self.retenido:
            return "El orquestador está en bypass: lo guardo como \(id) y se lo entrego cuando salga"
        case let .sinEntregar(id, motivo):
            return "\(Self.frase(motivo)) · Guardado en el Mapa como \(id), sin entregar"
        case let .noConsta(id):
            return "No sé si llegó: míralo en el Mapa" + (id.map { " · \($0)" } ?? "")
        case let .noEnviado(motivo):
            switch motivo {
            case .sinToken:
                return "No tengo el token del Mapa: no lo he enviado"
            case .noAutorizado:
                return "El Mapa no acepta el token: no lo he enviado"
            case .mapaCaido:
                return "No conecto con el Mapa: no lo he enviado"
            case .mapaSinEstado:
                return "El Mapa no tiene el estado ahora: no lo he enviado"
            case .sinOrquestador:
                return "No hay orquestador en el Mapa: no lo he enviado"
            case .orquestadorNoClaude:
                return "El orquestador no es una sesión de Claude: no lo he enviado"
            case .vacio:
                return "No he oído el encargo: no lo he enviado"
            case .largo:
                return "El encargo pasa de 480 caracteres: dilo más corto"
            case .rechazado:
                return "El Mapa ha rechazado el encargo: no lo he enviado"
            case .orquestadorFuera:
                return "El orquestador ya no está en el Mapa: no lo he enviado"
            case .encargosNoDisponibles:
                return "El Mapa no puede guardar encargos ahora: no lo he enviado"
            case .orquestadorDesconectado:
                return "El orquestador no está abierto: no lo he enviado"
            }
        }
    }

    var nivel: NivelEncargo {
        switch self {
        case .enviado:
            return .hecho
        case .noConsta, .noEnviado(.vacio), .noEnviado(.largo):
            return .aviso
        case let .sinEntregar(_, motivo) where motivo == Self.retenido:
            return .aviso
        case .sinEntregar, .noEnviado:
            return .error
        }
    }

    var seguir: String? {
        switch self {
        case let .enviado(id):
            return id
        case let .noConsta(id):
            return id
        case let .sinEntregar(id, motivo) where motivo == Self.retenido:
            return id
        case .sinEntregar, .noEnviado:
            return nil
        }
    }

    var registro: String {
        switch self {
        case .enviado:
            return "enviado"
        case let .sinEntregar(_, motivo):
            return "sinEntregar:\(motivo)"
        case .noConsta:
            return "noConsta"
        case let .noEnviado(motivo):
            return "noEnviado:\(motivo.rawValue)"
        }
    }

    /// 12-12: el Mapa (muster 54fb65b) reentrega estos encargos cuando el orquestador sale de bypass.
    static let retenido = "bloqueado:retendria"

    private static func frase(_ motivo: String) -> String {
        switch motivo {
        case "bloqueado:retendria":
            return "El orquestador está en bypass: no le llegan los mensajes"
        case "instantanea_cambiada":
            return "El orquestador cambió de sesión: vuelve a decirlo"
        case "no_escribible":
            return "El orquestador no es una sesión de Claude"
        case "bloqueado:ocupada":
            return "El orquestador está ocupado: prueba cuando acabe"
        case "bloqueado:pide_permiso":
            return "El orquestador espera un permiso: contéstale en cmux"
        case "bloqueado:terminada", "bloqueado:no_existe":
            return "La sesión del orquestador ya no está"
        case "bloqueado:en_curso":
            return "El orquestador está recibiendo otro mensaje: prueba en un momento"
        default:
            return "El Mapa no puede escribir al orquestador"
        }
    }
}

struct EncargoAlOrquestador: Sendable {
    typealias Transporte = @Sendable (URLRequest) async -> RespuestaMapa
    let transporte: Transporte

    init(transporte: @escaping Transporte) {
        self.transporte = transporte
    }

    static func limpiar(_ dicho: String) -> String {
        var escalares = String.UnicodeScalarView()
        for escalar in dicho.unicodeScalars {
            switch escalar.properties.generalCategory {
            case .control, .format, .surrogate, .privateUse, .unassigned:
                escalares.append(" ")
            default:
                escalares.append(escalar.value == 0x2028 || escalar.value == 0x2029 ? " " : escalar)
            }
        }
        return colapsarEspacios(String(escalares))
    }

    func enviar(_ dicho: String, token: String?) async -> EncargoVoz {
        guard let token else { return .noEnviado(.sinToken) }
        let texto = Self.limpiar(dicho)
        guard !texto.isEmpty else { return .noEnviado(.vacio) }
        guard texto.unicodeScalars.count <= MapaPeticion.maximoEncargo else { return .noEnviado(.largo) }

        let estado: MapaEstado
        switch await transporte(MapaPeticion.estado(token: token)) {
        case .noConecta, .sinRespuesta:
            return .noEnviado(.mapaCaido)
        case .http(401, _), .http(403, _):
            return .noEnviado(.noAutorizado)
        case let .http(200, datos):
            guard let leido = MapaEstado.decodificar(datos) else { return .noEnviado(.mapaCaido) }
            estado = leido
        default:
            return .noEnviado(.mapaCaido)
        }

        guard let nodo = MapaTarjeta.orquestador(estado) else { return .noEnviado(.sinOrquestador) }
        // 12-12: tras el apagón el Mapa seguía marcando la sesión muerta (sin tipo, «desconectada»).
        guard nodo.estado != "desconectada" else { return .noEnviado(.orquestadorDesconectado) }
        guard nodo.tipo == "claude" else { return .noEnviado(.orquestadorNoClaude) }
        guard let post = MapaPeticion.encargo(id: nodo.id, texto: texto, pid: nodo.pid,
                                             nombre: nodo.nombre, token: token) else {
            return .noEnviado(.rechazado)
        }
        return Self.interpretar(await transporte(post))
    }

    static func interpretar(_ respuesta: RespuestaMapa) -> EncargoVoz {
        switch respuesta {
        case .noConecta:
            return .noEnviado(.mapaCaido)
        case .sinRespuesta:
            return .noConsta(id: nil)
        case .http(401, _), .http(403, _):
            return .noEnviado(.noAutorizado)
        case let .http(codigo, datos):
            let cuerpo = (try? JSONSerialization.jsonObject(with: datos)) as? [String: Any]
            if let encargo = cuerpo?["encargo"] as? [String: Any],
               let id = encargo["id"] as? String, idValido(id) {
                if let resultado = cuerpo?["resultado"] as? String, !resultado.isEmpty {
                    if resultado == "escrito", codigo == 200 { return .enviado(id: id) }
                    if resultado == "no_consta" { return .noConsta(id: id) }
                    return .sinEntregar(id: id, motivo: resultado)
                }
                return .noConsta(id: id)
            }

            let motivo = (cuerpo?["error"] as? String) ?? (cuerpo?["motivo"] as? String)
            switch motivo {
            case "estado_no_disponible":
                return .noEnviado(.mapaSinEstado)
            case "encargos_no_disponibles":
                // 12-12: el Mapa falló antes de crear el encargo; el de después de escribir es «entrega_no_guardada».
                return .noEnviado(.encargosNoDisponibles)
            case "entrega_no_guardada":
                let id = cuerpo?["id"] as? String
                return .noConsta(id: id.flatMap { idValido($0) ? $0 : nil })
            case "no_encontrado":
                return .noEnviado(.orquestadorFuera)
            case "no_autorizado":
                return .noEnviado(.noAutorizado)
            case "peticion_invalida", "tipo_no_admitido", "origen_rechazado", "host_rechazado",
                 "metodo_no_permitido":
                return .noEnviado(.rechazado)
            default:
                // El Mapa puede fallar al guardar la entrega después de haber escrito el mensaje.
                return .noConsta(id: nil)
            }
        }
    }

    static func idValido(_ id: String) -> Bool {
        let escalares = Array(id.unicodeScalars)
        return escalares.count == 10 && escalares[0].value == 0x45 && escalares[1].value == 0x2d
            && escalares.dropFirst(2).allSatisfy {
                (0x30...0x39).contains($0.value) || (0x61...0x66).contains($0.value)
            }
    }
}

struct MapaAvisosEncargo: Sendable {
    static let seguimientoMaximo: TimeInterval = 6 * 3600
    static let largoResultado = 90
    private(set) var seguidos: [String: Date] = [:]
    private var avisados: Set<String> = []
    private var tieneLineaBase = false

    init() {}

    mutating func seguir(_ id: String, ahora: Date) {
        seguidos[id] = ahora
    }

    mutating func sigue(ahora: Date) -> Bool {
        seguidos = seguidos.filter { ahora.timeIntervalSince($0.value) <= Self.seguimientoMaximo }
        return !seguidos.isEmpty
    }

    mutating func revisar(_ encargos: [MapaEncargo], ahora: Date) -> MapaEncargo? {
        if !tieneLineaBase {
            for encargo in encargos where encargo.terminado && seguidos[encargo.id] == nil {
                avisados.insert(encargo.id)
            }
            tieneLineaBase = true
        }

        _ = sigue(ahora: ahora)
        // 13-12: un seguido que no sale en la lista no se suelta aquí: se consulta por id (`ConsultaEncargos`) y solo
        // se olvida si el Mapa dice que no existe, o a las seis horas.
        let fallidos = Set(encargos.filter { $0.estado == "fallo" && !$0.esperaBypass }.map(\.id))
        seguidos = seguidos.filter { !fallidos.contains($0.key) }
        return encargos.first { $0.terminado && !avisados.contains($0.id) }
    }

    /// Los seguidos que no están en `encargos`, en orden fijo.
    func fuera(de encargos: [MapaEncargo]) -> [String] {
        let presentes = Set(encargos.map(\.id))
        return seguidos.keys.filter { !presentes.contains($0) }.sorted()
    }

    mutating func olvidar(_ id: String) {
        seguidos.removeValue(forKey: id)
    }

    mutating func avisado(_ id: String) {
        avisados.insert(id)
        seguidos.removeValue(forKey: id)
    }

    static func aviso(_ encargo: MapaEncargo) -> (titulo: String, detalle: String) {
        var detalle = colapsarEspacios(encargo.resultado ?? "")
        if detalle.isEmpty { detalle = colapsarEspacios(encargo.texto) }
        if detalle.isEmpty { detalle = "Terminado" }
        if detalle.count > largoResultado {
            detalle = String(detalle.prefix(largoResultado - 1)) + "…"
        }
        return (titulo: "Encargo \(encargo.id) hecho", detalle: detalle)
    }
}

/// Lo que dice el Mapa de un encargo pedido por id.
enum EncargoPorId: Equatable, Sendable {
    case encontrado(MapaEncargo)
    /// 404 o id que el Mapa no acepta (400): no va a aparecer, se deja de seguir.
    case noExiste
    /// Mapa caído, sin token válido, 503…: se vuelve a preguntar en el ciclo siguiente.
    case noConsta

    private struct Cuerpo: Decodable { let encargo: MapaEncargo }

    static func interpretar(_ respuesta: RespuestaMapa, id: String) -> EncargoPorId {
        switch respuesta {
        case let .http(200, datos):
            guard let encargo = (try? JSONDecoder().decode(Cuerpo.self, from: datos))?.encargo,
                  encargo.id == id else { return .noConsta }
            return .encontrado(encargo)
        case .http(404, _), .http(400, _):
            return .noExiste
        default:
            return .noConsta
        }
    }
}

/// 13-12: completa los últimos 20 de /api/estado con los encargos seguidos que ya no salen en ellos, pidiéndolos por
/// id. Una petición por id y llamada; el servicio la llama una vez por ciclo.
struct ConsultaEncargos: Sendable {
    let transporte: EncargoAlOrquestador.Transporte

    init(transporte: @escaping EncargoAlOrquestador.Transporte) {
        self.transporte = transporte
    }

    func completar(_ encargos: [MapaEncargo], fuera: [String],
                   token: String) async -> (encargos: [MapaEncargo], olvidar: [String]) {
        var lista = encargos
        var olvidar: [String] = []
        var pedidos = Set(encargos.map(\.id))
        for id in fuera where pedidos.insert(id).inserted {
            guard let peticion = MapaPeticion.encargoPorId(id, token: token) else {
                olvidar.append(id)
                continue
            }
            switch EncargoPorId.interpretar(await transporte(peticion), id: id) {
            case let .encontrado(encargo): lista.append(encargo)
            case .noExiste: olvidar.append(id)
            case .noConsta: break
            }
        }
        return (lista, olvidar)
    }
}

private func colapsarEspacios(_ texto: String) -> String {
    texto.unicodeScalars.split(whereSeparator: { $0.properties.isWhitespace })
        .map { String(String.UnicodeScalarView($0)) }
        .joined(separator: " ")
}
