// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy
//
// Rutas de voz del asistente (Asistente, PorVoz, OrdenRapida), traídas tal cual de muster (MusterNotchCore), código nuestro.

import Foundation

public enum AccionAsistente: Codable, Equatable, Sendable {
    case abrirApp(String)
    case musica(OrdenRapida)
    /// 05-12 (Alex: «ábreme Google» acabó en claude): una web conocida o un dominio, en el navegador de Alex.
    case abrirWeb(String)
    /// 11-12 (estilo Atticus): ajustes del Mac y ficheros; la lectura vive en AssistantSystemRoutes.swift.
    case ajuste(AjusteSistema)
    case fichero(OrdenFichero)
    /// 11-12 (Alex, estilo Atticus): colocar ventanas por voz sin activar nada; frases en AssistantWindows.swift.
    case colocar(VentanaPedida, ColocacionVentana)
    case ladoALado(VentanaPedida, VentanaPedida)
    /// 11-12 (Alex): pulsar un botón o escribir en una app, siempre tras un Sí en la isla; frases en AssistantHands.swift.
    case manos(PeticionManos)
    /// 12-12 (diagnóstico de la voz): órdenes que caían en claude; frases en AssistantMoreRoutes.swift.
    case minimizar(VentanaPedida)
    case hora(ciudad: String?)
    case fecha
    case temporizador(minutos: Int)
    case captura
    /// 13-12: vigilar una zona con una plantilla de Observar (NotchWatchPresets.swift); Alex elige la zona.
    case vigilar(NotchWatchPreset)
    /// 12-12: cerrar, wifi, bluetooth, música, recordatorios, AirDrop; siempre tras un Sí en la isla (AssistantDelicate.swift).
    case delicada(AccionDelicada)

    static let webs = ["google": "https://www.google.com", "youtube": "https://www.youtube.com",
                       "gmail": "https://mail.google.com", "github": "https://github.com", "twitter": "https://x.com",
                       "x": "https://x.com", "chatgpt": "https://chatgpt.com", "wikipedia": "https://es.wikipedia.org",
                       "correo": "https://mail.google.com", "el correo": "https://mail.google.com",
                       "mi correo": "https://mail.google.com", "mail": "https://mail.google.com"]
    /// Lo que se dice por cortesía o para llamar la atención y no es orden (QA de voz 05-12: «…, por favor»).
    static let coletillas: Set<String> = ["por favor", "porfa", "oye", "gracias", "venga", "anda", "vale", "porfavor"]

    /// «busca recetas», «busca en Google recetas»: la búsqueda en Google. «busca en YouTube lofi», «busca lofi en
    /// YouTube»: la de YouTube (12-12; antes abría Google con «en YouTube lofi»).
    public static func busqueda(_ texto: String) -> String? {
        let n = texto.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        for patron in [#"(?i)^(?:b[uú]scame|busca|buscar|pon|ponme)\s+en\s+you\s?tube\s+(.+)$"#,
                       #"(?i)^(?:b[uú]scame|busca|buscar)\s+(.+?)\s+en\s+you\s?tube$"#] {
            if let consulta = Asistente.capturas(patron, en: n)?.first { return youtube(consulta) }
        }
        guard let r = n.range(of: #"(?i)^(?:b[uú]scame|busca|buscar)\s+(?:en\s+google\s+)?(.+)$"#, options: .regularExpression)
        else { return nil }
        let consulta = n[r].replacingOccurrences(of: #"(?i)^(?:b[uú]scame|busca|buscar)\s+(?:en\s+google\s+)?"#, with: "",
                                                  options: .regularExpression)
        guard !consulta.isEmpty, let q = consulta.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        return "https://www.google.com/search?q=" + q
    }

    static let resultadosYoutube = "https://www.youtube.com/results?search_query="

    /// La búsqueda de YouTube de una consulta.
    static func youtube(_ consulta: String) -> String? {
        guard !consulta.isEmpty, let q = consulta.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        return resultadosYoutube + q
    }

    /// La dirección de una web pedida por voz, o nil si no lo es («Google», «google.com», «marca.es»).
    public static func web(_ nombre: String) -> String? {
        if let url = conocida(nombre) { return url }
        let n = plegada(nombre)
        guard n.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}$"#, options: .regularExpression) != nil else { return nil }
        return "https://" + n
    }

    /// Solo las webs de la lista; también partidas por el motor («You Tube», 11-12).
    static func conocida(_ nombre: String) -> String? {
        let n = plegada(nombre)
        return webs[n] ?? webs[n.replacingOccurrences(of: " ", with: "")]
    }

    private static func plegada(_ nombre: String) -> String {
        nombre.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es"))
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }
}

public enum Interpretacion: Equatable, Sendable {
    case acciones([AccionAsistente])
    case ensenar(frase: String, [AccionAsistente])
    case olvidar(String)
    case recordar(String)
    case olvidarRecuerdo(String)
    case corregirRecuerdo(viejo: String, nuevo: String)
    case listarRecuerdos
    case nada
}

public struct AtajosAprendidos: Codable, Equatable, Sendable {
    private var frases: [String: [AccionAsistente]] = [:]

    public init() {}

    public subscript(frase: String) -> [AccionAsistente]? { frases[Asistente.plegar(frase)] }

    public mutating func ensenar(_ frase: String, acciones: [AccionAsistente]) {
        let clave = Asistente.plegar(frase)
        guard !clave.isEmpty, !acciones.isEmpty else { return }
        frases[clave] = acciones
    }

    @discardableResult public mutating func olvidar(_ frase: String) -> Bool {
        frases.removeValue(forKey: Asistente.plegar(frase)) != nil
    }

    public static func cargar(de url: URL) -> Self {
        guard let datos = try? Data(contentsOf: url),
              let atajos = try? JSONDecoder().decode(Self.self, from: datos) else { return .init() }
        return atajos
    }

    public func guardar(en url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

public enum Asistente {
    public static func plegar(_ texto: String) -> String {
        texto.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es"))
            .components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    public static func interpretar(_ texto: String, atajos: AtajosAprendidos) -> Interpretacion {
        let limpio = texto.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if ["que recuerdas", "que sabes de mi"].contains(plegar(limpio)) { return .listarRecuerdos }
        if ["recuerda", "recuerda que", "olvida que"].contains(plegar(limpio)) { return .nada }
        if let partes = capturas(#"(?is)^recuerda\s+(?:que\s+)?(.+)$"#, en: limpio) {
            return .recordar(partes[0])
        }
        if let partes = capturas(#"(?is)^olvida\s+que\s+(.+)$"#, en: limpio) {
            return .olvidarRecuerdo(partes[0])
        }
        if let partes = capturas(#"(?is)^corrige\s+(.+?)\s+por\s+(.+)$"#, en: limpio) {
            return .corregirRecuerdo(viejo: partes[0], nuevo: partes[1])
        }
        if let partes = capturas(#"(?i)^cuando\s+diga\s+(.+?)(?:\s*,\s*|\s+haz\s+)(.+)$"#, en: limpio) {
            let frase = plegar(partes[0])
            guard !frase.isEmpty, let acciones = acciones(partes[1]) else { return .nada }
            return .ensenar(frase: frase, acciones)
        }
        if let partes = capturas(#"(?i)^olvida\s+(.+)$"#, en: limpio) {
            let frase = plegar(partes[0])
            return frase.isEmpty ? .nada : .olvidar(frase)
        }
        if let acciones = atajos[limpio], !acciones.isEmpty { return .acciones(acciones) }
        if let todas = acciones(limpio) { return .acciones(todas) }
        // 05-12: «…, te voy a matar, ábreme Google»: la orden suele ir al final, detrás de lo demás.
        let ultima = limpio.components(separatedBy: CharacterSet(charactersIn: ",.;:")).last ?? limpio
        // Solo abrir: «cuando diga , pausa» es un atajo mal dicho, no una orden de música.
        guard ultima != limpio, let finales = acciones(ultima),
              finales.allSatisfy({ if case .musica = $0 { return false } else { return true } }) else { return .nada }
        return .acciones(finales)
    }

    private static func acciones(_ texto: String) -> [AccionAsistente]? {
        // Primero validar todas las partes; el intérprete nunca ejecuta efectos secundarios.
        // «pon Chrome y Ghostty lado a lado» lleva una «y» que no separa órdenes: se lee entera antes de partir.
        if let pareja = OrdenVentana.ladoALado(texto) { return [pareja] }
        // 12-12: «recuérdame comprar pan y leche» se apunta entera, antes de partir por « y ».
        if let entera = OrdenDelicada.leerEntera(texto) { return [entera] }
        // «escribe pan y leche»: lo que se escribe lleva «y» y comas, así que la orden de manos se queda con el resto.
        if var leida = OrdenManos.partir(texto) {
            // «pulsa enviar, por favor» no busca un botón «enviar, por favor»; lo que se escribe se deja entero.
            let sinCortesia = texto.replacingOccurrences(of: #"(?i)(?:[,\s]+(?:por favor|porfa|porfavor|gracias))+[\s.!]*$"#,
                                                        with: "", options: .regularExpression)
            if leida.peticion.pulsar != nil, let corta = OrdenManos.partir(sinCortesia) { leida = corta }
            return manos(leida.peticion, tras: leida.antes)
        }
        // 12-12: «al treinta y cinco», «a las 9 y media» no son dos órdenes.
        let separado = NumeroHablado.compactar(texto)
            .replacingOccurrences(of: #"\s*,\s*|\s+[yY](?:\s+|$)"#, with: "\n", options: .regularExpression)
        var resultado: [AccionAsistente] = []
        for parte in separado.components(separatedBy: "\n") {
            let limpio = parte.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            if AccionAsistente.coletillas.contains(plegar(limpio)) { continue }
            // 11-12: antes que Google, así «busca el PDF de la nómina» busca en el Mac y «busca recetas» sigue en Google.
            if let accion = OrdenSistema.leer(limpio) ?? OrdenMas.leer(limpio) ?? OrdenDelicada.leer(limpio) {
                resultado.append(accion)
            } else if let url = AccionAsistente.busqueda(limpio) {
                // «abre Google y busca X»: basta con la búsqueda, sin una pestaña de Google vacía delante.
                resultado.removeAll { $0 == .abrirWeb(AccionAsistente.webs["google"] ?? "") }
                // «abre YouTube y busca X» (12-12): la búsqueda va en YouTube, no en Google.
                if resultado.last == .abrirWeb(AccionAsistente.webs["youtube"] ?? ""),
                   url.hasPrefix("https://www.google.com/search?q="),
                   let enYoutube = URLComponents(string: url)?.queryItems?.first?.value.flatMap(AccionAsistente.youtube) {
                    resultado[resultado.count - 1] = .abrirWeb(enYoutube)
                } else {
                    resultado.append(.abrirWeb(url))
                }
            } else if let orden = OrdenRapida.leer(limpio) {
                resultado.append(.musica(orden))
            } else if let ventana = OrdenVentana.leer(limpio) {
                resultado.append(ventana)
            } else if let url = OrdenMas.web(limpio) {
                // 12-12: «pon YouTube», «ve a YouTube».
                resultado.append(.abrirWeb(url))
            } else if let nombre = capturas(#"(?i)^(?:ahora|abre)\s+me\s+(.+)$"#, en: limpio)?.first,
                      let url = AccionAsistente.conocida(nombre) {
                // 11-12: así oye el motor «ábreme» con la voz de Alex; solo con webs de la lista, para no abrir nada raro.
                resultado.append(.abrirWeb(url))
            } else if let nombre = capturas(#"(?i)^(?:abre|abrir|ábreme|abreme|ábrime)\s+(?:la\s+web\s+de\s+)?(.+)$"#, en: limpio)?.first,
                      let url = AccionAsistente.web(nombre) {
                resultado.append(.abrirWeb(url))
            } else if let nombre = capturas(#"(?i)^(?:abre|abrir|ábreme|abreme)\s+(.+)$"#, en: limpio)?.first,
                      !plegar(nombre).isEmpty,
                      !nombre.contains("/"), !nombre.contains("\\") {
                // 12-12: «abre la calculadora», «abre los ajustes».
                resultado.append(.abrirApp(NombreApp.limpio(nombre)))
            } else {
                return nil
            }
        }
        return resultado.isEmpty ? nil : resultado
    }

    private static func manos(_ peticion: PeticionManos, tras antes: String) -> [AccionAsistente]? {
        let partes = antes.replacingOccurrences(of: #"\s*,\s*|\s+[yY](?:\s+|$)"#, with: "\n", options: .regularExpression)
            .components(separatedBy: "\n").map { plegar($0) }.filter { !$0.isEmpty }
        let previas: [AccionAsistente]
        if partes.allSatisfy({ AccionAsistente.coletillas.contains($0) }) {
            previas = []
        } else if let leidas = acciones(antes) {
            previas = leidas
        } else {
            return nil
        }
        var peticion = peticion
        // «abre Notas y escribe hola»: sin «en …», la orden va a la app que se acaba de abrir, no a la de delante.
        if peticion.app == .delante, case let .abrirApp(nombre)? = previas.last { peticion.app = .app(nombre) }
        return previas + [.manos(peticion)]
    }

    static func capturas(_ patron: String, en texto: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: patron),
              let match = regex.firstMatch(in: texto, range: NSRange(texto.startIndex..., in: texto)) else { return nil }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: texto).map { String(texto[$0]) } }
    }
}

public enum PorVoz {
    public enum Destino: Equatable {
        case orquestador(String), claude
    }

    public static func destino(_ texto: String) -> Destino {
        let original = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        let palabras = Array(original.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(5))
        for (indice, palabra) in palabras.enumerated() {
            guard normalizar(String(palabra)) == "orquestador",
                  indice == 0 || normalizar(String(palabras[indice - 1])) == "al" else { continue }
            // Los índices del original conservan las tildes y mayúsculas aunque el plegado cambie la longitud.
            let resto = original[palabra.endIndex...]
            var encargo = resto.drop(while: { $0.isWhitespace || $0.isPunctuation })
            if normalizar(String(encargo.prefix(3))) == "que" {
                let sinQue = encargo.dropFirst(3)
                if sinQue.isEmpty || sinQue.first.map({ $0.isWhitespace || $0.isPunctuation }) == true {
                    encargo = sinQue.drop(while: { $0.isWhitespace || $0.isPunctuation })
                }
            }
            guard !encargo.isEmpty else { return .claude }
            return .orquestador(String(encargo))
        }
        return .claude
    }

    private static func normalizar(_ texto: String) -> String {
        texto.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es"))
    }
}

/// Plan muster (30-11), fase 1 del asistente: una frase del campo del orquestador que es una orden de música se hace en
/// el Mac, sin IA ni orquestador. Solo cuenta la frase entera; lo demás sigue yendo al orquestador.
public enum OrdenRapida: String, Codable, Sendable {
    case siguiente, anterior, pausar, reanudar

    static let frases: [String: OrdenRapida] = [
        "siguiente": .siguiente, "siguiente cancion": .siguiente, "siguiente tema": .siguiente,
        "pasa la cancion": .siguiente, "salta la cancion": .siguiente, "next": .siguiente,
        "anterior": .anterior, "cancion anterior": .anterior, "la anterior": .anterior, "tema anterior": .anterior,
        "pausa": .pausar, "pausa la musica": .pausar, "para la musica": .pausar, "pause": .pausar,
        "reanuda": .reanudar, "reanuda la musica": .reanudar, "pon la musica": .reanudar, "play": .reanudar,
        "continua la musica": .reanudar, "sigue la musica": .reanudar,
        // QA de voz 05-12: el motor oye «pon música» como «por música» en 3 de 4 voces.
        "pon musica": .reanudar, "por musica": .reanudar, "pon algo de musica": .reanudar,
    ]

    public static func leer(_ texto: String) -> OrdenRapida? {
        return frases[Asistente.plegar(texto)]
    }

    public var hecho: String {
        switch self {
        case .siguiente: "Siguiente canción"
        case .anterior: "Canción anterior"
        case .pausar: "Música en pausa"
        case .reanudar: "Música en marcha"
        }
    }
}

/// Por dónde va lo dicho (RutaVoz de muster, sin efectos): lo que se hace en el Mac, «mira esto», el orquestador y, si
/// no, claude.
enum RutaAsistente: Equatable {
    case local(Interpretacion), mira, orquestador(String), claude

    /// `appExiste`: «abre el PR de muster» no es una app; si alguna no existe, el texto sigue su camino.
    static func elegir(_ texto: String, atajos: AtajosAprendidos, appExiste: (String) -> Bool) -> RutaAsistente {
        let interpretacion = Asistente.interpretar(texto, atajos: atajos)
        if interpretacion != .nada, appsExisten(interpretacion, appExiste) { return .local(interpretacion) }
        if MiraEsto.es(texto) { return .mira }
        if case let .orquestador(encargo) = PorVoz.destino(texto) { return .orquestador(encargo) }
        return .claude
    }

    static func appsExisten(_ interpretacion: Interpretacion, _ appExiste: (String) -> Bool) -> Bool {
        let acciones: [AccionAsistente]
        switch interpretacion {
        case let .acciones(a), let .ensenar(_, a): acciones = a
        default: return true
        }
        return acciones.allSatisfy { if case let .abrirApp(n) = $0 { return appExiste(n) } else { return true } }
    }
}
