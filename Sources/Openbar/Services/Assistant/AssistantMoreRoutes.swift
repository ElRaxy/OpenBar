// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy
//
// 12-12 (diagnóstico de la voz, propuesta 4): órdenes que caían en claude y se pueden hacer en el Mac sin riesgo.
// Solo lectura de frases, sin efectos: los efectos viven en AssistantVoiceService.swift y AssistantWindowPlacer.swift.

import Foundation

/// Números dichos con palabras, de 0 a 100.
enum NumeroHablado {
    static let palabras: [String: Int] = [
        "cero": 0, "un": 1, "uno": 1, "una": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7,
        "ocho": 8, "nueve": 9, "diez": 10, "once": 11, "doce": 12, "trece": 13, "catorce": 14, "quince": 15,
        "dieciseis": 16, "diecisiete": 17, "dieciocho": 18, "diecinueve": 19, "veinte": 20, "veintiun": 21,
        "veintiuno": 21, "veintiuna": 21, "veintidos": 22, "veintitres": 23, "veinticuatro": 24, "veinticinco": 25,
        "veintiseis": 26, "veintisiete": 27, "veintiocho": 28, "veintinueve": 29, "treinta": 30, "cuarenta": 40,
        "cincuenta": 50, "sesenta": 60, "setenta": 70, "ochenta": 80, "noventa": 90, "cien": 100,
    ]
    private static let decenas = "treinta|cuarenta|cincuenta|sesenta|setenta|ochenta|noventa"
    private static let unidades = "uno|una|un|dos|tres|cuatro|cinco|seis|siete|ocho|nueve"
    private static let horas = "[0-9]{1,2}|una|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce"

    /// «35», «cinco», «treinta y cinco» (ya plegado: sin tildes, en minúscula).
    static func valor(_ texto: String) -> Int? {
        let t = texto.trimmingCharacters(in: .whitespaces)
        if let n = Int(t), (0...999).contains(n) { return n }
        if let n = palabras[t] { return n }
        let partes = t.components(separatedBy: " y ")
        guard partes.count == 2, let d = palabras[partes[0]], d >= 30, d % 10 == 0,
              let u = palabras[partes[1]], (1...9).contains(u) else { return nil }
        return d + u
    }

    /// Antes de partir la frase por « y »: «treinta y cinco» → «35», «las 9 y media» → «las 9:30», «la una y cuarto» →
    /// «la 1:15», «una hora y media» → «90 minutos», «tres cuartos de hora» → «45 minutos». Lo demás queda igual.
    static func compactar(_ texto: String) -> String {
        var s = reemplazar(#"(?i)\b(\#(decenas))\s+y\s+(\#(unidades))\b"#, en: texto) { g in
            guard let d = palabras[plegar(g[1])], let u = palabras[plegar(g[2])] else { return nil }
            return String(d + u)
        }
        s = reemplazar(#"(?i)\b(las?)\s+(\#(horas))\s+y\s+(media|cuarto)\b"#, en: s) { g in
            guard let h = valor(plegar(g[2])), (0...24).contains(h) else { return nil }
            return "\(g[1]) \(h):\(plegar(g[3]) == "media" ? "30" : "15")"
        }
        // 13-12: «una hora y media», «hora y cuarto», «tres cuartos de hora» son minutos, no dos órdenes.
        s = reemplazar(#"(?i)\b(?:(\#(horas)|un)\s+)?horas?\s+y\s+(media|cuarto)\b"#, en: s) { g in
            let h = g[1].isEmpty ? 1 : valor(plegar(g[1]))
            guard let h, (1...24).contains(h) else { return nil }
            return "\(h * 60 + (plegar(g[2]) == "media" ? 30 : 15)) minutos"
        }
        s = reemplazar(#"(?i)\b(un|tres)\s+cuartos?\s+de\s+hora\b"#, en: s) { g in
            "\(plegar(g[1]) == "un" ? 15 : 45) minutos"
        }
        return s
    }

    static func plegar(_ texto: String) -> String {
        texto.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es")).lowercased()
    }

    /// Sustituye cada coincidencia por lo que diga `con`; si devuelve nil, la deja como estaba.
    static func reemplazar(_ patron: String, en texto: String, con: ([String]) -> String?) -> String {
        guard let regex = try? NSRegularExpression(pattern: patron) else { return texto }
        var resultado = texto
        for match in regex.matches(in: texto, range: NSRange(texto.startIndex..., in: texto)).reversed() {
            let grupos = (0..<match.numberOfRanges).map { i in
                Range(match.range(at: i), in: texto).map { String(texto[$0]) } ?? ""
            }
            guard let nuevo = con(grupos), let rango = Range(match.range, in: resultado) else { continue }
            resultado.replaceSubrange(rango, with: nuevo)
        }
        return resultado
    }
}

/// El nombre de una app dicha con artículo o con su nombre de siempre.
enum NombreApp {
    /// Plegado → nombre del paquete plegado (`buscarApp` lo compara con el nombre del .app).
    static let alias: [String: String] = [
        "notas": "notes", "calendario": "calendar", "calculadora": "calculator",
        "ajustes del sistema": "system settings",
    ]
    private static let ajustes: Set<String> = [
        "ajustes", "ajustes del sistema", "configuracion", "configuracion del sistema", "la configuracion del sistema",
        "preferencias", "preferencias del sistema", "ajustes del mac", "configuracion del mac",
    ]
    private static let articulo = #"(?i)^(?:el|la|los|las|mi|mis)\s+(?:(?:app|aplicaci[oó]n)\s+(?:de\s+)?)?|^(?:app|aplicaci[oó]n)\s+(?:de\s+)?"#

    /// «la calculadora» → «calculadora»; «los ajustes», «la configuración del sistema» → «Ajustes del Sistema».
    static func limpio(_ nombre: String) -> String {
        let sin = nombre.replacingOccurrences(of: articulo, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if ajustes.contains(Asistente.plegar(sin)) || ajustes.contains(Asistente.plegar(nombre)) { return "Ajustes del Sistema" }
        return sin.isEmpty ? nombre : sin
    }
}

/// «qué hora es (en Tokio)» y «qué día es hoy», contestadas en el Mac con la hora que ya tiene.
enum HoraPorVoz {
    /// Plegado → zona horaria y nombre para la respuesta. Lo que no está aquí sigue yendo a claude.
    static let ciudades: [String: (zona: String, nombre: String)] = [
        "madrid": ("Europe/Madrid", "Madrid"), "espana": ("Europe/Madrid", "España"),
        "barcelona": ("Europe/Madrid", "Barcelona"), "valencia": ("Europe/Madrid", "Valencia"),
        "sevilla": ("Europe/Madrid", "Sevilla"), "canarias": ("Atlantic/Canary", "Canarias"),
        "las palmas": ("Atlantic/Canary", "Las Palmas"), "tenerife": ("Atlantic/Canary", "Tenerife"),
        "lisboa": ("Europe/Lisbon", "Lisboa"), "portugal": ("Europe/Lisbon", "Portugal"),
        "londres": ("Europe/London", "Londres"), "paris": ("Europe/Paris", "París"), "berlin": ("Europe/Berlin", "Berlín"),
        "roma": ("Europe/Rome", "Roma"), "amsterdam": ("Europe/Amsterdam", "Ámsterdam"),
        "atenas": ("Europe/Athens", "Atenas"), "moscu": ("Europe/Moscow", "Moscú"), "estambul": ("Europe/Istanbul", "Estambul"),
        "nueva york": ("America/New_York", "Nueva York"), "miami": ("America/New_York", "Miami"),
        "chicago": ("America/Chicago", "Chicago"), "los angeles": ("America/Los_Angeles", "Los Ángeles"),
        "san francisco": ("America/Los_Angeles", "San Francisco"), "mexico": ("America/Mexico_City", "México"),
        "ciudad de mexico": ("America/Mexico_City", "Ciudad de México"), "bogota": ("America/Bogota", "Bogotá"),
        "colombia": ("America/Bogota", "Colombia"), "lima": ("America/Lima", "Lima"), "peru": ("America/Lima", "Perú"),
        "caracas": ("America/Caracas", "Caracas"), "santiago de chile": ("America/Santiago", "Santiago de Chile"),
        "chile": ("America/Santiago", "Chile"), "buenos aires": ("America/Argentina/Buenos_Aires", "Buenos Aires"),
        "argentina": ("America/Argentina/Buenos_Aires", "Argentina"), "montevideo": ("America/Montevideo", "Montevideo"),
        "sao paulo": ("America/Sao_Paulo", "São Paulo"), "tokio": ("Asia/Tokyo", "Tokio"), "japon": ("Asia/Tokyo", "Japón"),
        "seul": ("Asia/Seoul", "Seúl"), "pekin": ("Asia/Shanghai", "Pekín"), "china": ("Asia/Shanghai", "China"),
        "shanghai": ("Asia/Shanghai", "Shanghái"), "hong kong": ("Asia/Hong_Kong", "Hong Kong"),
        "singapur": ("Asia/Singapore", "Singapur"), "bangkok": ("Asia/Bangkok", "Bangkok"), "dubai": ("Asia/Dubai", "Dubái"),
        "india": ("Asia/Kolkata", "la India"), "nueva delhi": ("Asia/Kolkata", "Nueva Delhi"),
        "sidney": ("Australia/Sydney", "Sídney"), "sydney": ("Australia/Sydney", "Sídney"),
        "el cairo": ("Africa/Cairo", "El Cairo"), "marruecos": ("Africa/Casablanca", "Marruecos"),
    ]
    private static let preguntaHora =
        #"^(?:(?:dime|sabes) (?:la hora|que hora es)|que hora es|que horas son|que hora tenemos|que horas|la hora)(?: ahora)?(?: (?:en|de) (.+?))?(?: ahora)?$"#
    private static let preguntaFecha =
        #"^(?:que dia es(?: hoy)?|que dia es de hoy|a que dia estamos(?: hoy)?|en que dia estamos(?: hoy)?|a cuanto estamos(?: hoy)?|que fecha es(?: hoy)?|dime la fecha(?: de hoy)?|que dia de la semana es(?: hoy)?)$"#

    static func leer(_ parte: String) -> AccionAsistente? {
        let t = Asistente.plegar(parte)
        if t.range(of: preguntaFecha, options: .regularExpression) != nil { return .fecha }
        guard let regex = try? NSRegularExpression(pattern: preguntaHora),
              let m = regex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        guard let rango = Range(m.range(at: 1), in: t) else { return .hora(ciudad: nil) }
        let lugar = String(t[rango]).replacingOccurrences(of: #"^(?:la|el) "#, with: "", options: .regularExpression)
        guard let clave = [lugar, "el " + lugar].first(where: { ciudades[$0] != nil }) else { return nil }
        return .hora(ciudad: clave)
    }

    static func responder(_ accion: AccionAsistente, ahora: Date, zonaLocal: TimeZone = .current) -> String? {
        let formato = DateFormatter()
        formato.locale = Locale(identifier: "es_ES")
        switch accion {
        case .fecha:
            formato.timeZone = zonaLocal
            formato.dateFormat = "EEEE, d 'de' MMMM 'de' yyyy"
            return "Hoy es " + formato.string(from: ahora)
        case let .hora(ciudad):
            formato.dateFormat = "HH:mm"
            guard let ciudad else {
                formato.timeZone = zonaLocal
                return "Son las " + formato.string(from: ahora)
            }
            guard let lugar = ciudades[ciudad], let zona = TimeZone(identifier: lugar.zona) else { return nil }
            formato.timeZone = zona
            var texto = "En \(lugar.nombre) son las " + formato.string(from: ahora)
            var aqui = Calendar(identifier: .gregorian), alli = Calendar(identifier: .gregorian)
            aqui.timeZone = zonaLocal
            alli.timeZone = zona
            let diaAqui = aqui.dateComponents([.year, .month, .day], from: ahora)
            let diaAlli = alli.dateComponents([.year, .month, .day], from: ahora)
            if diaAqui != diaAlli {
                formato.dateFormat = "EEEE"
                texto += " del " + formato.string(from: ahora)
            }
            return texto
        default:
            return nil
        }
    }
}

/// «pon un temporizador de 5 minutos», «captura de pantalla», «vigila esta zona», «minimiza la ventana» y los sinónimos de abrir una web.
enum OrdenMas {
    private static let temporizador =
        #"^(?:(?:pon|ponme|activa|inicia|empieza|arranca|programa|crea) )?(?:un |una |el |la )?(?:temporizador|cuenta atras|timer)(?: de| para| a| por)? (.+?) (minutos|minuto|min|horas|hora)$"#
    private static let captura =
        #"^(?:(?:haz|hazme|saca|sacame|toma|tomame|echa) (?:una )?captura(?: de(?: la)? pantalla)?|captura(?: la)? pantalla|captura de pantalla|(?:haz|hazme|saca) un pantallazo|pantallazo)$"#
    private static let papelera = #"^(?:vacia|vaciar|vaciame|limpia) (?:la )?papelera$"#

    static func leer(_ parte: String) -> AccionAsistente? {
        let t = OrdenSistema.normalizar(parte)
        if let minutos = minutosDeTemporizador(t) { return .temporizador(minutos: minutos) }
        // 13-12: «vigila esta zona hasta que diga Done»: la plantilla de Observar, y Alex elige la zona.
        if let plantilla = NotchWatchPreset.leer(t) { return .vigilar(plantilla) }
        if t.range(of: captura, options: .regularExpression) != nil { return .captura }
        if t.range(of: papelera, options: .regularExpression) != nil { return .ajuste(.vaciarPapelera) }
        return HoraPorVoz.leer(parte)
    }

    static func minutosDeTemporizador(_ t: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: temporizador),
              let m = regex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
              let cantidad = Range(m.range(at: 1), in: t).map({ String(t[$0]) }),
              let unidad = Range(m.range(at: 2), in: t).map({ String(t[$0]) }) else { return nil }
        let valor: Int
        if cantidad == "media", unidad == "hora" { valor = 30 } else {
            guard let n = NumeroHablado.valor(cantidad), n > 0 else { return nil }
            valor = unidad.hasPrefix("hora") ? n * 60 : n
        }
        return valor
    }

    /// «pon YouTube», «ve a YouTube», «llévame a marca.es»: solo webs de la lista o dominios.
    static func web(_ parte: String) -> String? {
        guard let r = parte.range(of: #"(?i)^(?:pon|ponme|ve a|vete a|ll[eé]vame a|entra en|entra a)\s+(?:la\s+web\s+de\s+)?"#,
                                  options: .regularExpression) else { return nil }
        return AccionAsistente.web(String(parte[r.upperBound...]))
    }
}
