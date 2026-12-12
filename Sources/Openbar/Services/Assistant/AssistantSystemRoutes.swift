// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

public enum CambioNivel: Codable, Equatable, Sendable {
    case subir, bajar, fijar(Int)
}

public enum AjusteSistema: Codable, Equatable, Sendable {
    case volumen(CambioNivel)
    case silenciar(Bool)
    case brillo(CambioNivel)
    case modoOscuro(Bool)
    case bloquearPantalla
    case despierto(minutos: Int?)
    case noMolestar
    /// 12-12: no se hace (borra para siempre); la caja lo explica en lugar de mandarlo a claude.
    case vaciarPapelera
}

public enum OrdenFichero: Codable, Equatable, Sendable {
    case abrirCarpeta(String)
    case ultimaDescarga
    case buscar(palabras: [String], tipo: String?)
}

enum OrdenSistema {
    private static let numeros = [
        "cero": 0, "cinco": 5, "diez": 10, "quince": 15, "veinte": 20, "veinticinco": 25,
        "treinta": 30, "cuarenta": 40, "cincuenta": 50, "sesenta": 60, "setenta": 70,
        "ochenta": 80, "noventa": 90, "cien": 100, "ciento": 100,
    ]
    private static let patronNumero = "(?:[0-9]{1,3}|" + numeros.keys.sorted().joined(separator: "|") + ")"
    private static let verbosCarpeta = "(?:abre|abrir|abreme|ahora me|abre me|ensename|muestrame|ve a)"
    private static let vacias: Set<String> = [
        "de", "del", "la", "el", "los", "las", "mi", "mis", "un", "una", "que", "se", "llama", "llamado", "en", "y",
    ]
    private static let ajustes: [(String, AjusteSistema)] = [
        (#"^(?:silencia(?: el (?:mac|sonido))?|silencio|mutea|mute|quita el (?:sonido|volumen)|pon (?:el )?silencio)$"#,
         .silenciar(true)),
        (#"^(?:(?:quita|quitale) el silencio|desilencia|(?:activa|devuelve|pon) el sonido|unmute)$"#,
         .silenciar(false)),
        (#"^(?:(?:pon|ponme|activa) (?:el )?|(?:cambia|pasa) a )?(?:modo|tema) oscuro$"#,
         .modoOscuro(true)),
        (#"^(?:(?:pon|ponme|activa) (?:el )?|(?:cambia|pasa) a )?(?:modo|tema) claro$"#,
         .modoOscuro(false)),
        (#"^(?:quita|desactiva) (?:el )?modo oscuro$"#, .modoOscuro(false)),
        (#"^(?:bloquea|bloquear) (?:la pantalla|el mac|el ordenador|pantalla)$"#, .bloquearPantalla),
        (#"^(?:(?:(?:activa|pon) |modo |activa el modo )?no molestar|modo concentracion)$"#, .noMolestar),
    ]

    static func leer(_ parte: String) -> AccionAsistente? {
        let texto = normalizar(parte)
        let niveles: [(String, (CambioNivel) -> AjusteSistema)] = [
            ("(?:volumen|sonido)", AjusteSistema.volumen),
            ("brillo(?: de la pantalla)?", AjusteSistema.brillo),
        ]
        for (sustantivo, ajuste) in niveles {
            if let cambio = cambio(texto, sustantivo: sustantivo) { return .ajuste(ajuste(cambio)) }
        }
        for (patron, ajuste) in ajustes where coincide(patron, en: texto) { return .ajuste(ajuste) }

        let despierto = "(?:(?:manten|deja) el (?:mac|ordenador) despierto|manten despierto el mac|que no se duerma el mac)"
        let duracion = "(?:\(patronNumero) (?:minutos|min|horas?)|una hora|media hora)"
        if let partes = capturas("^\(despierto)(?: (?:durante |por )?(\(duracion)))?$", en: texto) {
            let plazo = partes[0]
            if plazo.isEmpty { return .ajuste(.despierto(minutos: nil)) }
            let minutos: Int
            switch plazo {
            case "una hora": minutos = 60
            case "media hora": minutos = 30
            default:
                let palabras = plazo.split(separator: " ").map(String.init)
                guard let cantidad = numero(palabras[0]) else { return nil }
                minutos = cantidad * (palabras[1].hasPrefix("hora") ? 60 : 1)
            }
            return .ajuste(.despierto(minutos: min(1440, minutos)))
        }

        let ultima = #"^(?:(?:ensename|muestrame|abre|abreme|ahora me) )?(?:(?:lo|el|la) )?(?:ultimo que (?:descargue|he descargado|he bajado)|ultima descarga)$"#
        if coincide(ultima, en: texto) { return .fichero(.ultimaDescarga) }

        let explicita = "^\(verbosCarpeta) (?:la carpeta(?: de| del)?|mi carpeta de) (.+)$"
        if let nombre = capturas(explicita, en: texto)?.first {
            guard nombre != "de", nombre != "del" else { return nil }
            return .fichero(.abrirCarpeta(nombreOriginal(parte, normalizado: nombre) ?? nombre))
        }
        let conocida = "^\(verbosCarpeta) (?:(?:mis|el|las|los) )?(descargas|documentos|escritorio|imagenes)$"
        if let nombre = capturas(conocida, en: texto)?.first { return .fichero(.abrirCarpeta(nombre)) }

        let buscar = #"^(?:busca|buscame|buscar|encuentra|encuentrame|donde esta) (?:(?:el|la|los|las|mi|mis|un|una) )?(pdfs?|archivos?|ficheros?|documentos?)(?: (.+))?$"#
        if let partes = capturas(buscar, en: texto) {
            let palabras = partes[1].split(separator: " ").map(String.init).filter { !vacias.contains($0) }
            guard !palabras.isEmpty else { return nil }
            return .fichero(.buscar(palabras: palabras, tipo: partes[0].hasPrefix("pdf") ? "pdf" : nil))
        }
        return nil
    }

    static func normalizar(_ texto: String) -> String {
        texto.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es"))
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func numero(_ palabra: String) -> Int? {
        let texto = normalizar(palabra)
        if let valor = numeros[texto] { return valor }
        guard coincide(#"^[0-9]{1,3}$"#, en: texto) else { return nil }
        return Int(texto)
    }

    private static func cambio(_ texto: String, sustantivo: String) -> CambioNivel? {
        let inicio = "(?:(?:pon|ponme|sube|subeme|baja|bajame|deja) )?(?:el )?\(sustantivo) "
        // El valor explícito tiene prioridad sobre el verbo «sube» o «baja».
        if let valor = capturas("^\(inicio)(?:(?:al|a|en) )?(\(patronNumero))(?: (?:por ciento|porciento))?$", en: texto)?.first,
           let nivel = numero(valor) { return .fijar(min(100, nivel)) }
        if let extremo = capturas("^\(inicio)(al maximo|a tope|al minimo|a la mitad|al medio|a medias)$", en: texto)?.first {
            // 12-12: «a la mitad» es el 50 %.
            return .fijar(["al minimo": 0, "al maximo": 100, "a tope": 100][extremo] ?? 50)
        }
        let relativos: [(String, CambioNivel)] = [
            ("(?:sube|subeme|aumenta|mas)", .subir),
            ("(?:baja|bajame|reduce|menos)", .bajar),
        ]
        for (verbo, cambio) in relativos {
            if coincide("^\(verbo) (?:(?:un poco|mas) )?(?:el )?\(sustantivo)(?: un poco)?$", en: texto) {
                return cambio
            }
        }
        return nil
    }

    private static func coincide(_ patron: String, en texto: String) -> Bool {
        texto.range(of: patron, options: .regularExpression) != nil
    }

    private static func capturas(_ patron: String, en texto: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: patron),
              let match = regex.firstMatch(in: texto, range: NSRange(texto.startIndex..., in: texto)) else { return nil }
        return (1..<match.numberOfRanges).map { indice in
            Range(match.range(at: indice), in: texto).map { String(texto[$0]) } ?? ""
        }
    }

    private static func nombreOriginal(_ parte: String, normalizado: String) -> String? {
        // Los índices pertenecen al original: plegar puede cambiar la longitud de una palabra.
        let palabras = parte.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let cantidad = normalizado.split(separator: " ").count
        guard cantidad > 0, palabras.count >= cantidad,
              let primera = palabras.suffix(cantidad).first, let ultima = palabras.last else { return nil }
        let nombre = String(parte[primera.startIndex..<ultima.endIndex])
        return normalizar(nombre) == normalizado ? nombre : nil
    }
}

protocol EfectosSistema {
    func volumen() -> Double?
    func fijarVolumen(_ nivel: Double) -> Bool
    func silenciar(_ silencio: Bool) -> Bool
    func brillo() -> Double?
    func fijarBrillo(_ nivel: Double) -> Bool
    func fijarModoOscuro(_ oscuro: Bool) -> Bool
    func bloquearPantalla() -> Bool
    func mantenerDespierto(minutos: Int?) -> Bool
}

enum AjustesPorVoz {
    static let paso = 10
    static let brilloMinimo = 5

    static func aplicar(_ ajuste: AjusteSistema, con efectos: EfectosSistema) -> String {
        switch ajuste {
        case let .volumen(cambio):
            guard let nivel = nivel(cambio, minimo: 0, leer: efectos.volumen) else {
                return "No puedo leer el volumen de esta salida"
            }
            return efectos.fijarVolumen(Double(nivel) / 100)
                ? "Volumen al \(nivel) %" : "No puedo cambiar el volumen de esta salida"
        case let .silenciar(silencio):
            guard efectos.silenciar(silencio) else { return "No puedo silenciar esta salida" }
            return silencio ? "Sonido silenciado" : "Sonido activado"
        case let .brillo(cambio):
            let fallo = "El brillo necesita el control de brillo de Openbar encendido"
            guard let nivel = nivel(cambio, minimo: brilloMinimo, leer: efectos.brillo) else { return fallo }
            return efectos.fijarBrillo(Double(nivel) / 100) ? "Brillo al \(nivel) %" : fallo
        case let .modoOscuro(oscuro):
            guard efectos.fijarModoOscuro(oscuro) else { return "No he podido cambiar el aspecto" }
            return oscuro ? "Modo oscuro" : "Modo claro"
        case .bloquearPantalla:
            return efectos.bloquearPantalla() ? "Pantalla bloqueada" : "No he podido bloquear la pantalla"
        case let .despierto(minutos):
            guard efectos.mantenerDespierto(minutos: minutos) else { return "Mantener despierto está apagado en Openbar" }
            guard let minutos = minutos else { return "Mac despierto" }
            return minutos % 60 == 0 ? "Mac despierto \(minutos / 60) h" : "Mac despierto \(minutos) min"
        case .noMolestar:
            return "No molestar no tiene una vía fiable sin tocar la pantalla: actívalo en el Centro de control"
        case .vaciarPapelera:
            return "Vaciar la papelera no lo hago por voz: borra para siempre. Vacíala desde el Finder"
        }
    }

    private static func nivel(_ cambio: CambioNivel, minimo: Int, leer: () -> Double?) -> Int? {
        let valor: Int
        switch cambio {
        case let .fijar(n): valor = n
        case .subir, .bajar:
            guard let actual = leer() else { return nil }
            valor = Int((actual * 100).rounded()) + (cambio == .subir ? paso : -paso)
        }
        return max(minimo, min(100, valor))
    }
}

protocol DiscoFicheros {
    var casa: String { get }
    func nombres(en directorio: String) -> [String]
    func esDirectorio(_ ruta: String) -> Bool
    func esPaquete(_ ruta: String) -> Bool
    func fecha(_ ruta: String) -> Date?
    func buscar(expresion: String, en ambitos: [String]) -> [String]
    func abrir(_ ruta: String) -> Bool
}

enum FicherosPorVoz {
    static let conocidas: [String: (ruta: String, nombre: String)] = [
        "descargas": ("Downloads", "Descargas"), "documentos": ("Documents", "Documentos"),
        "escritorio": ("Desktop", "Escritorio"), "imagenes": ("Pictures", "Imágenes"), "musica": ("Music", "Música"),
        "peliculas": ("Movies", "Películas"), "videos": ("Movies", "Películas"),
        "inicio": ("", "tu carpeta personal"), "personal": ("", "tu carpeta personal"),
        "casa": ("", "tu carpeta personal"), "usuario": ("", "tu carpeta personal"),
    ]
    static let abribles: Set<String> = [
        "pdf", "png", "jpg", "jpeg", "heic", "gif", "webp", "tiff", "txt", "md",
        "rtf", "csv", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key",
        "mp4", "mov", "m4v", "mp3", "m4a", "wav",
    ]

    static func rutaSegura(_ ruta: String, casa: String) -> String? {
        guard ruta.hasPrefix("/"), casa.hasPrefix("/") else { return nil }
        let componentes = ruta.split(separator: "/")
        let hogar = casa.split(separator: "/")
        // Se valida sin resolver enlaces ni borrar componentes que oculten una salida de la casa. El disco no
        // distingue mayúsculas: «library» también es ~/Library.
        guard !componentes.contains(where: { $0 == ".." || $0.hasPrefix(".") }),
              componentes.starts(with: hogar), componentes.dropFirst(hogar.count).first?.lowercased() != "library" else { return nil }
        return "/" + componentes.joined(separator: "/")
    }

    static func carpeta(_ nombre: String, disco: DiscoFicheros) -> (ruta: String, nombre: String)? {
        let clave = plegar(nombre)
        let compacta = clave.replacingOccurrences(of: " ", with: "")
        guard !compacta.isEmpty else { return nil }
        if let conocida = conocidas[clave] ?? conocidas[compacta] {
            let ruta = conocida.ruta.isEmpty ? disco.casa : disco.casa + "/" + conocida.ruta
            guard let segura = rutaSegura(ruta, casa: disco.casa) else { return nil }
            return (segura, conocida.nombre)
        }
        for base in [disco.casa, disco.casa + "/Desktop", disco.casa + "/Documents", disco.casa + "/Downloads"] {
            for entrada in disco.nombres(en: base).sorted() {
                guard !entrada.hasPrefix("."), !entrada.contains("/") else { continue }
                let candidata = plegar(entrada)
                guard candidata == clave || candidata.replacingOccurrences(of: " ", with: "") == compacta,
                      let ruta = rutaSegura(base + "/" + entrada, casa: disco.casa),
                      disco.esDirectorio(ruta), !disco.esPaquete(ruta) else { continue }
                return (ruta, entrada)
            }
        }
        return nil
    }

    static func ejecutar(_ orden: OrdenFichero, disco: DiscoFicheros) -> String {
        switch orden {
        case let .abrirCarpeta(nombre):
            guard let encontrada = carpeta(nombre, disco: disco),
                  let ruta = rutaSegura(encontrada.ruta, casa: disco.casa) else {
                return "No encuentro la carpeta \(nombre)"
            }
            return disco.abrir(ruta) ? "Abro \(encontrada.nombre)" : "No he podido abrir \(encontrada.nombre)"
        case .ultimaDescarga:
            let descargas = disco.casa + "/Downloads"
            guard let ruta = ultimaDescarga(disco: disco) else { return "Descargas está vacía" }
            let nombre = (ruta as NSString).lastPathComponent
            let abrible = esAbrible(ruta, disco: disco)
            guard disco.abrir(abrible ? ruta : descargas) else { return "No he podido abrir \(nombre)" }
            return abrible ? "Abro \(nombre), lo último de Descargas" : "Lo último es \(nombre): abro Descargas"
        case let .buscar(palabras, tipo):
            return buscar(palabras, tipo: tipo, disco: disco)
        }
    }

    /// Lo último que llegó a Descargas (sin ocultos ni descargas a medias); también lo que manda AirDrop (12-12).
    static func ultimaDescarga(disco: DiscoFicheros) -> String? {
        let descargas = disco.casa + "/Downloads"
        let incompletas: Set<String> = ["crdownload", "download", "part"]
        let rutas = disco.nombres(en: descargas).compactMap { nombre -> String? in
            guard !nombre.hasPrefix("."), !nombre.contains("/"),
                  !incompletas.contains(extensionDe(nombre)) else { return nil }
            return rutaSegura(descargas + "/" + nombre, casa: disco.casa)
        }
        return recientes(rutas, disco: disco).first
    }

    private static func buscar(_ palabras: [String], tipo: String?, disco: DiscoFicheros) -> String {
        guard !palabras.isEmpty else { return "¿Qué busco?" }
        let texto = palabras.joined(separator: " ")
        guard let expresion = CommandBarFileSearchSupport.expression(for: texto) else {
            return "No encuentro nada con «\(texto)»"
        }
        let ambitos = CommandBarFileSearchSupport.resolvedScopes(
            ["~"], homeDirectory: disco.casa, homeChildren: disco.nombres(en: disco.casa),
            isSearchableDirectory: { disco.esDirectorio($0) && !disco.esPaquete($0) }
        )
        let seguras = disco.buscar(expresion: expresion, en: ambitos).filter { rutaSegura($0, casa: disco.casa) != nil }
        let ofrecibles = CommandBarFileSearchSupport.offerable(
            paths: seguras, patterns: CommandBarFileSearchSupport.shippedIgnores, isPackage: disco.esPaquete
        )
        let resultados = recientes(ofrecibles.filter { tipo == nil || extensionDe($0) == tipo }, disco: disco)
        guard let ruta = resultados.first else {
            return "No encuentro ningún \(tipo?.uppercased() ?? "fichero") con «\(texto)»"
        }
        let nombre = (ruta as NSString).lastPathComponent
        let abrible = esAbrible(ruta, disco: disco)
        guard disco.abrir(abrible ? ruta : (ruta as NSString).deletingLastPathComponent) else {
            return "No he podido abrir \(nombre)"
        }
        var mensaje = abrible ? "Abro \(nombre)" : "Abro la carpeta de \(nombre)"
        if resultados.count > 1 {
            let otros = resultados.dropFirst().prefix(2).map { ($0 as NSString).lastPathComponent }
            mensaje += ", el más reciente de \(resultados.count) · también: " + otros.joined(separator: ", ")
        }
        return mensaje
    }

    private static func plegar(_ nombre: String) -> String {
        nombre.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es"))
            .lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func extensionDe(_ ruta: String) -> String {
        (ruta as NSString).pathExtension.lowercased()
    }

    private static func esAbrible(_ ruta: String, disco: DiscoFicheros) -> Bool {
        abribles.contains(extensionDe(ruta)) && !disco.esDirectorio(ruta) && !disco.esPaquete(ruta)
    }

    private static func recientes(_ rutas: [String], disco: DiscoFicheros) -> [String] {
        // Una sola lectura por fecha evita que el criterio cambie durante la ordenación.
        rutas.map { (ruta: $0, fecha: disco.fecha($0)) }.sorted { a, b in
            switch (a.fecha, b.fecha) {
            case let (primera?, segunda?) where primera != segunda: return primera > segunda
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.ruta < b.ruta
            }
        }.map { $0.ruta }
    }
}
