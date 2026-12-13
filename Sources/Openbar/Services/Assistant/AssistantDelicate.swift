// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy
//
// 12-12 (diagnóstico de la voz, propuesta 5): órdenes que Alex ha pedido y que pueden tener consecuencias (cerrar una
// app o una ventana, cortar el wifi o el bluetooth, abrir la música, crear un recordatorio, abrir AirDrop). Ninguna se
// hace sin un Sí en la isla, como las manos: aquí se leen las frases, se resuelve qué se haría, se pregunta y solo
// `ejecutar` toca algo, a través de `EfectosDelicados` (inyectados; en las pruebas, un doble). Vaciar la papelera sigue
// fuera (AssistantSystemRoutes.swift solo lo explica).

import Foundation

public enum AppMusica: String, Codable, Sendable {
    case spotify, appleMusic

    var nombre: String { self == .spotify ? "Spotify" : "Música" }

    /// Lo más simple que funciona sin AppleScript: abrir la búsqueda en la app; no reproduce sola.
    func busqueda(_ consulta: String) -> String? {
        var permitidos = CharacterSet.urlQueryAllowed
        permitidos.remove(charactersIn: "&+=?#:")
        guard let q = consulta.addingPercentEncoding(withAllowedCharacters: permitidos), !q.isEmpty else { return nil }
        return self == .spotify ? "spotify:search:" + q : "music://music.apple.com/search?term=" + q
    }
}

/// Cuándo, tal como se dijo; se resuelve a una fecha cada vez (un atajo guardado no se queda con la fecha del día que
/// se enseñó).
public struct CuandoHablado: Codable, Equatable, Sendable {
    public enum Dia: Codable, Equatable, Sendable {
        case hoy, manana, pasadoManana
        /// Día de la semana de `Calendar` (1 = domingo … 7 = sábado): el próximo, nunca hoy.
        case semana(Int)
    }
    public enum Franja: String, Codable, Sendable { case manana, tarde, noche }

    public var dia: Dia?
    public var hora: Int?
    public var minuto: Int?
    public var franja: Franja?
    public var enMinutos: Int?

    public init(dia: Dia? = nil, hora: Int? = nil, minuto: Int? = nil, franja: Franja? = nil, enMinutos: Int? = nil) {
        self.dia = dia; self.hora = hora; self.minuto = minuto; self.franja = franja; self.enMinutos = enMinutos
    }

    var vacio: Bool { self == CuandoHablado() }
    var tieneHora: Bool { hora != nil || enMinutos != nil || franja != nil }

    /// La fecha a la que se refiere, o nil si no dice ni día ni hora. Sin día, la próxima vez que llegue esa hora; con
    /// día y sin hora, a las 9:00 (17:00 por la tarde, 21:00 por la noche). «a las 8» a secas (sin día ni franja) son
    /// las 20:00 de hoy si ya han pasado las 8:00 y aún no las 20:00; si no, las próximas 8:00.
    func fecha(ahora: Date, calendario: Calendar) -> Date? {
        if let enMinutos { return ahora.addingTimeInterval(TimeInterval(enMinutos * 60)) }
        guard dia != nil || hora != nil || franja != nil else { return nil }
        var h = hora ?? [Franja.tarde: 17, .noche: 21][franja ?? .manana] ?? 9
        if let franja, franja != .manana, h < 12 { h += 12 }
        let m = minuto ?? 0
        let hoy = calendario.startOfDay(for: ahora)
        let desplazamiento: Int
        switch dia {
        case nil, .hoy: desplazamiento = 0
        case .manana: desplazamiento = 1
        case .pasadoManana: desplazamiento = 2
        case let .semana(objetivo):
            let actual = calendario.component(.weekday, from: ahora)
            desplazamiento = (objetivo - actual + 7) % 7 == 0 ? 7 : (objetivo - actual + 7) % 7
        }
        guard let base = calendario.date(byAdding: .day, value: desplazamiento, to: hoy),
              var fecha = calendario.date(bySettingHour: h, minute: m, second: 0, of: base) else { return nil }
        // 13-12: lo dicho entre las 8:00 y las 20:00 sin «de la mañana» es lo que viene, las 20:00.
        if dia == nil, franja == nil, let hora, (1...11).contains(hora), fecha < ahora,
           let tarde = calendario.date(bySettingHour: hora + 12, minute: m, second: 0, of: base), ahora < tarde {
            fecha = tarde
        }
        if dia == nil, fecha <= ahora, let siguiente = calendario.date(byAdding: .day, value: 1, to: fecha) { fecha = siguiente }
        return fecha
    }

    /// «hoy a las 21:00», «mañana a las 9:00», «el lunes 14 a las 9:00».
    static func describir(_ fecha: Date, ahora: Date, calendario: Calendar) -> String {
        let formato = DateFormatter()
        formato.locale = Locale(identifier: "es_ES")
        formato.timeZone = calendario.timeZone
        formato.dateFormat = "H:mm"
        let hora = "a las " + formato.string(from: fecha)
        let dias = calendario.dateComponents([.day], from: calendario.startOfDay(for: ahora),
                                             to: calendario.startOfDay(for: fecha)).day ?? 0
        switch dias {
        case 0: return "hoy " + hora
        case 1: return "mañana " + hora
        default:
            formato.dateFormat = "EEEE d"
            return "el " + formato.string(from: fecha) + " " + hora
        }
    }
}

public enum AccionDelicada: Codable, Equatable, Sendable {
    case cerrarApp(String)
    case cerrarVentana(VentanaPedida)
    case musica(consulta: String, app: AppMusica)
    case wifi(Bool)
    case bluetooth(Bool)
    case recordatorio(titulo: String, cuando: CuandoHablado)
    case alarma(CuandoHablado)
    /// Lo último que llegó a Descargas, por AirDrop.
    case airdrop
}

enum OrdenDelicada {
    private static let noApps: Set<String> = [
        "sesion", "la sesion", "el mac", "el ordenador", "el portatil", "la tapa", "todo", "todas las apps",
        "todas las aplicaciones", "el programa", "la boca",
    ]
    private static let ventanaDelante: Set<String> = [
        "la ventana", "esta ventana", "esa ventana", "la ventana de delante", "la ventana actual", "esto", "eso",
    ]

    /// Una parte de la frase (ya partida por « y » y comas).
    static func leer(_ parte: String) -> AccionAsistente? {
        if let cerrar = Asistente.capturas(#"(?i)^(?:cierra|ci[eé]rrame|cerrar|sal\s+de|s[aá]lte\s+de)\s+(.+)$"#, en: parte)?.first {
            let plegado = Asistente.plegar(cerrar)
            if noApps.contains(plegado) { return nil }
            if ventanaDelante.contains(plegado) { return .delicada(.cerrarVentana(.delante)) }
            if plegado.hasPrefix("la ventana de ") || plegado.hasPrefix("la ventana del ") {
                return OrdenVentana.ventana(plegado).map { .delicada(.cerrarVentana($0)) }
            }
            let nombre = NombreApp.limpio(cerrar)
            guard (1...3).contains(Asistente.plegar(nombre).split(separator: " ").count) else { return nil }
            return .delicada(.cerrarApp(nombre))
        }
        if let partes = Asistente.capturas(
            #"(?i)^(?:pon(?:me)?|reproduce|reprod[uú]ceme|toca|escucha|busca(?:me)?)\s+(.+?)\s+en\s+(spotify|apple\s+music|m[uú]sica|itunes)$"#,
            en: parte), partes.count == 2 {
            let app: AppMusica = Asistente.plegar(partes[1]) == "spotify" ? .spotify : .appleMusic
            return .delicada(.musica(consulta: partes[0], app: app))
        }
        let t = Asistente.plegar(parte)
        if let partes = Asistente.capturas(
            #"^(apaga|desactiva|quita|desconecta|enciende|activa|conecta|pon)(?: el| la)? (wifi|wi fi|bluetooth|blutu|bluetu)$"#,
            en: t), partes.count == 2 {
            let encender = ["enciende", "activa", "conecta", "pon"].contains(partes[0])
            return .delicada(partes[1].hasPrefix("blu") ? .bluetooth(encender) : .wifi(encender))
        }
        let airdrop = #"^(?:mandale|manda|mandalo|mandala|mandame|envia|enviale|envialo|comparte|compartelo|pasa|pasale|pasalo)\b.*\b(?:por|con|via|usando) (?:el )?(?:airdrop|air drop)$"#
        if t.range(of: airdrop, options: .regularExpression) != nil { return .delicada(.airdrop) }
        return nil
    }

    /// La frase entera, antes de partirla: lo que se apunta lleva « y » y comas («recuérdame comprar pan y leche»).
    static func leerEntera(_ texto: String) -> AccionAsistente? {
        let limpio = texto.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if let resto = Asistente.capturas(
            #"(?i)^(?:recu[eé]rdame|recordarme|(?:pon|crea|a[nñ]ade)(?:me)?\s+un\s+recordatorio)(?:\s+(?:para|de|que))?\s+(.+)$"#,
            en: limpio)?.first {
            let (cuando, titulo) = leerCuando(resto)
            guard !titulo.isEmpty else { return nil }
            return .delicada(.recordatorio(titulo: titulo, cuando: cuando))
        }
        let alarma = Asistente.capturas(
            #"(?i)^(?:(?:pon(?:me)?|crea(?:me)?|programa(?:me)?|activa(?:me)?)\s+)?(?:una\s+)?alarma\s+(.+)$"#, en: limpio)?.first
            ?? Asistente.capturas(#"(?i)^despi[eé]rtame\s+(.+)$"#, en: limpio)?.first
        if let alarma {
            let (cuando, resto) = leerCuando(alarma)
            guard cuando.tieneHora, resto.isEmpty else { return nil }
            return .delicada(.alarma(cuando))
        }
        return nil
    }

    private static let semana = ["domingo": 1, "lunes": 2, "martes": 3, "miercoles": 4, "jueves": 5, "viernes": 6, "sabado": 7]
    private static let franjas: [String: CuandoHablado.Franja] = [
        "manana": .manana, "madrugada": .manana, "tarde": .tarde, "noche": .noche,
    ]

    /// Separa el cuándo («mañana a las 9», «el lunes por la tarde», «en 10 minutos») de lo demás, que se devuelve con
    /// las palabras tal como se dijeron.
    static func leerCuando(_ texto: String) -> (CuandoHablado, String) {
        let originales = texto.split(whereSeparator: \.isWhitespace).map {
            $0.trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: ":")))
        }.filter { !$0.isEmpty }
        let p = originales.map { NumeroHablado.plegar($0) }
        var cuando = CuandoHablado()
        var usado = Array(repeating: false, count: p.count)
        func es(_ i: Int, _ palabras: String...) -> Bool {
            palabras.enumerated().allSatisfy { i + $0.offset < p.count && !usado[i + $0.offset] && p[i + $0.offset] == $0.element }
        }
        func marcar(_ i: Int, _ n: Int) { for j in i..<min(p.count, i + n) { usado[j] = true } }
        func hora(_ palabra: String) -> (Int, Int?)? {
            let trozos = palabra.split(separator: ":").map(String.init)
            guard let h = NumeroHablado.valor(trozos[0]), (0...24).contains(h) else { return nil }
            if trozos.count == 2 { return Int(trozos[1]).flatMap { (0...59).contains($0) ? (h, $0) : nil } }
            return (h, nil)
        }
        var i = 0
        while i < p.count {
            defer { i += 1 }
            if usado[i] { continue }
            if es(i, "pasado", "manana") { cuando.dia = .pasadoManana; marcar(i, 2); continue }
            for (franja, valor) in franjas {
                for previa in ["de la", "por la", "esta"] {
                    let palabras = previa.split(separator: " ").map(String.init) + [franja]
                    guard palabras.enumerated().allSatisfy({ i + $0.offset < p.count && !usado[i + $0.offset] && p[i + $0.offset] == $0.element })
                    else { continue }
                    cuando.franja = valor
                    if previa == "esta" { cuando.dia = cuando.dia ?? .hoy }
                    marcar(i, palabras.count)
                }
            }
            if usado[i] { continue }
            if es(i, "manana") { cuando.dia = .manana; marcar(i, 1); continue }
            if es(i, "hoy") { cuando.dia = .hoy; marcar(i, 1); continue }
            let conArticulo = ["el", "este"].contains(p[i]) && i + 1 < p.count && semana[p[i + 1]] != nil
            if let dia = semana[conArticulo ? p[i + 1] : p[i]] {
                cuando.dia = .semana(dia); marcar(i, conArticulo ? 2 : 1); continue
            }
            if ["a", "para", "sobre", "hacia"].contains(p[i]), i + 1 < p.count {
                if ["mediodia", "medianoche"].contains(p[i + 1]) {
                    cuando.hora = p[i + 1] == "mediodia" ? 12 : 0; cuando.minuto = 0; marcar(i, 2); continue
                }
                if ["la", "las"].contains(p[i + 1]), i + 2 < p.count, let (h, m) = hora(p[i + 2]) {
                    cuando.hora = h; cuando.minuto = m; marcar(i, 3)
                    var j = i + 3
                    if es(j, "y", "media") { cuando.minuto = 30; marcar(j, 2); j += 2 }
                    else if es(j, "y", "cuarto") { cuando.minuto = 15; marcar(j, 2); j += 2 }
                    else if es(j, "menos", "cuarto") { cuando.hora = (h + 23) % 24; cuando.minuto = 45; marcar(j, 2); j += 2 }
                    if es(j, "en", "punto") { marcar(j, 2) }
                    continue
                }
            }
            let enInicio = es(i, "dentro", "de") ? i + 2 : (es(i, "en") ? i + 1 : nil)
            if let k = enInicio, k + 1 < p.count {
                let unidad = p[k + 1]
                let cantidad = p[k] == "media" && unidad == "hora" ? 30 : NumeroHablado.valor(p[k]).map {
                    unidad.hasPrefix("hora") ? $0 * 60 : $0
                }
                if let cantidad, cantidad > 0, ["minuto", "minutos", "min", "hora", "horas"].contains(unidad) {
                    cuando.enMinutos = cantidad; marcar(i, k + 2 - i); continue
                }
            }
        }
        var resto = originales.indices.filter { !usado[$0] }.map { originales[$0] }
        if let primera = resto.first.map(NumeroHablado.plegar), ["que", "de", "para"].contains(primera) { resto.removeFirst() }
        return (cuando, resto.joined(separator: " "))
    }
}

/// Lo que se haría, ya resuelto contra el Mac: es lo que se pregunta y, con el Sí, lo que se ejecuta.
enum ResueltaDelicada: Equatable, Sendable {
    case cerrarApp(nombre: String, pids: [Int32])
    case cerrarVentana(nombre: String, ventana: UInt32, pid: Int32)
    case abrir(url: String, app: String, consulta: String)
    case wifi(Bool)
    case bluetooth(Bool)
    case recordatorio(titulo: String, fecha: Date?, descripcion: String?)
    case airdrop(ruta: String)
}

enum PermisoRecordatorios: Equatable, Sendable { case concedido, sinPreguntar, denegado }

/// La ventana que se cerraría, o por qué no.
enum VentanaDelicada: Equatable, Sendable {
    case ventana(nombre: String, id: UInt32, pid: Int32)
    case fallo(String)
}

protocol EfectosDelicados: AnyObject {
    func appsAbiertas() -> [AppAbierta]
    func cerrarApp(pids: [Int32]) -> Bool
    func ventana(_ pedida: VentanaPedida) -> VentanaDelicada
    func cerrarVentana(id: UInt32, pid: Int32) -> Bool
    func appInstalada(_ app: AppMusica) -> Bool
    func abrir(url: String) -> Bool
    func wifiEncendido() -> Bool?
    func fijarWifi(_ encendido: Bool) -> Bool
    func bluetoothDisponible() -> Bool
    func fijarBluetooth(_ encendido: Bool) -> Bool
    func permisoRecordatorios() -> PermisoRecordatorios
    /// nil si se creó; si no, el motivo para la caja.
    func crearRecordatorio(titulo: String, fecha: Date?) async -> String?
    func ultimaDescarga() -> String?
    func airdrop(_ ruta: String) -> Bool
}

enum MensajeDelicada {
    static let sinRecordatorios = "Sin permiso para Recordatorios: dalo en Ajustes del Sistema › Privacidad y seguridad › Recordatorios"
    static let sinBluetooth = "No puedo tocar el bluetooth: hace falta blueutil y no está instalado"
    static let sinWifi = "No encuentro la tarjeta wifi"
    static let descargasVacia = "Descargas está vacía: no hay nada que mandar"

    static func pregunta(_ r: ResueltaDelicada) -> String {
        switch r {
        case let .cerrarApp(nombre, _): "¿Cierro \(nombre)? Si tiene algo sin guardar, te lo preguntará"
        case let .cerrarVentana(nombre, _, _): "¿Cierro la ventana de \(nombre)? Si tiene algo sin guardar, te lo preguntará"
        case let .abrir(_, app, consulta): "¿Busco «\(consulta)» en \(app)? Se abrirá \(app) con los resultados"
        case .wifi(false): "¿Apago el wifi? Se cortarán Remote Control y el Telegram del Orquestador"
        case .wifi(true): "¿Enciendo el wifi?"
        case .bluetooth(false): "¿Apago el bluetooth? Se desconectarán el teclado, el ratón y los auriculares bluetooth"
        case .bluetooth(true): "¿Enciendo el bluetooth?"
        case let .recordatorio(titulo, _, descripcion?) where titulo == "Alarma":
            "¿Pongo una alarma \(descripcion)? Será un recordatorio con aviso en Recordatorios"
        case let .recordatorio(titulo, _, descripcion?): "¿Creo el recordatorio «\(titulo)» para \(descripcion)?"
        case let .recordatorio(titulo, _, nil): "¿Creo el recordatorio «\(titulo)» en Recordatorios, sin hora?"
        case let .airdrop(ruta): "¿Abro AirDrop para mandar «\((ruta as NSString).lastPathComponent)»? Es lo último de Descargas"
        }
    }
}

enum PlanDelicado: Equatable, Sendable {
    /// `grave`: cerrar algo o cortar una conexión; la caja avisa de que puede no tener vuelta atrás.
    case preguntar(id: Int, pregunta: String, grave: Bool)
    case decir(String)
}

enum RespuestaDelicada: Equatable, Sendable {
    case ignorar
    case decir(String)
    case actuar(ResueltaDelicada)
}

/// Resolver, preguntar y, solo con un Sí a tiempo, ejecutar. Un Sí vale una vez; un No, el plazo o la isla cerrada no
/// hacen nada. Los ids empiezan en `primerID` para no cruzarse con los de las manos en la misma caja.
final class DelicadasConConfirmacion<Efectos: EfectosDelicados> {
    let efectos: Efectos
    let plazo: TimeInterval
    private(set) var pendiente: (id: Int, resuelta: ResueltaDelicada, vence: Date)?
    private let reloj: () -> Date
    private let calendario: Calendar
    private var siguienteID: Int

    init(efectos: Efectos, plazo: TimeInterval = 15, reloj: @escaping () -> Date, calendario: Calendar = .current,
         primerID: Int = 1_000_000) {
        self.efectos = efectos
        self.plazo = plazo
        self.reloj = reloj
        self.calendario = calendario
        self.siguienteID = primerID
    }

    /// Resuelve sin tocar nada y deja la pregunta pendiente; si no hay nada que preguntar, lo que dice la caja.
    func preparar(_ accion: AccionDelicada) -> PlanDelicado {
        let resuelta: ResueltaDelicada
        switch resolver(accion) {
        case let .failure(motivo): return .decir(motivo.texto)
        case let .success(r): resuelta = r
        }
        siguienteID += 1
        pendiente = (siguienteID, resuelta, reloj().addingTimeInterval(plazo))
        let grave: Bool
        switch resuelta {
        case .cerrarApp, .cerrarVentana, .wifi(false), .bluetooth(false): grave = true
        default: grave = false
        }
        return .preguntar(id: siguienteID, pregunta: MensajeDelicada.pregunta(resuelta), grave: grave)
    }

    func responder(_ id: Int, si: Bool) -> RespuestaDelicada {
        guard let actual = pendiente, actual.id == id else { return .ignorar }
        pendiente = nil
        guard si else { return .decir(MensajeManos.no) }
        guard reloj() < actual.vence else { return .decir(MensajeManos.sinRespuesta) }
        return .actuar(actual.resuelta)
    }

    func cerrar(_ id: Int) -> String? {
        guard pendiente?.id == id else { return nil }
        pendiente = nil
        return MensajeManos.cerrada
    }

    func vencer() -> String? {
        guard let actual = pendiente, reloj() >= actual.vence else { return nil }
        pendiente = nil
        return MensajeManos.sinRespuesta
    }

    struct Motivo: Error { let texto: String }

    private func resolver(_ accion: AccionDelicada) -> Result<ResueltaDelicada, Motivo> {
        switch accion {
        case let .cerrarApp(pedido):
            switch VentanaPorVoz.elegirApp(pedido, entre: efectos.appsAbiertas()) {
            case .ninguna: return .failure(Motivo(texto: MensajeVentana.noEncuentro(pedido)))
            case let .ambigua(nombres):
                return .failure(Motivo(texto: MensajeVentana.ambigua(pedido, nombres).replacingOccurrences(of: "no muevo nada", with: "no cierro nada")))
            case let .app(nombre, pids): return .success(.cerrarApp(nombre: nombre, pids: pids))
            }
        case let .cerrarVentana(pedida):
            switch efectos.ventana(pedida) {
            case let .fallo(texto): return .failure(Motivo(texto: texto))
            case let .ventana(nombre, id, pid): return .success(.cerrarVentana(nombre: nombre, ventana: id, pid: pid))
            }
        case let .musica(consulta, app):
            guard efectos.appInstalada(app) else { return .failure(Motivo(texto: "No tengo \(app.nombre) instalada")) }
            guard let url = app.busqueda(consulta) else { return .failure(Motivo(texto: "¿Qué busco en \(app.nombre)?")) }
            return .success(.abrir(url: url, app: app.nombre, consulta: consulta))
        case let .wifi(encender):
            guard let ahora = efectos.wifiEncendido() else { return .failure(Motivo(texto: MensajeDelicada.sinWifi)) }
            guard ahora != encender else { return .failure(Motivo(texto: encender ? "El wifi ya está encendido" : "El wifi ya está apagado")) }
            return .success(.wifi(encender))
        case let .bluetooth(encender):
            guard efectos.bluetoothDisponible() else { return .failure(Motivo(texto: MensajeDelicada.sinBluetooth)) }
            return .success(.bluetooth(encender))
        case let .recordatorio(titulo, cuando):
            guard efectos.permisoRecordatorios() != .denegado else { return .failure(Motivo(texto: MensajeDelicada.sinRecordatorios)) }
            let fecha = cuando.fecha(ahora: reloj(), calendario: calendario)
            return .success(.recordatorio(titulo: titulo, fecha: fecha,
                                          descripcion: fecha.map { CuandoHablado.describir($0, ahora: reloj(), calendario: calendario) }))
        case let .alarma(cuando):
            guard efectos.permisoRecordatorios() != .denegado else { return .failure(Motivo(texto: MensajeDelicada.sinRecordatorios)) }
            guard let fecha = cuando.fecha(ahora: reloj(), calendario: calendario) else {
                return .failure(Motivo(texto: "¿A qué hora? Di «pon una alarma a las 8»"))
            }
            return .success(.recordatorio(titulo: "Alarma", fecha: fecha,
                                          descripcion: CuandoHablado.describir(fecha, ahora: reloj(), calendario: calendario)))
        case .airdrop:
            guard let ruta = efectos.ultimaDescarga() else { return .failure(Motivo(texto: MensajeDelicada.descargasVacia)) }
            return .success(.airdrop(ruta: ruta))
        }
    }

    /// Solo después de `responder(…, si: true)` → `.actuar`. `hecho` es false si no salió.
    func ejecutar(_ resuelta: ResueltaDelicada) async -> (texto: String, hecho: Bool) {
        let texto = await hacer(resuelta)
        let fallos = ["No he podido", "ya no está abierta", "Sin permiso", "No tengo"]
        return (texto, !fallos.contains { texto.contains($0) })
    }

    private func hacer(_ resuelta: ResueltaDelicada) async -> String {
        switch resuelta {
        case let .cerrarApp(nombre, pids):
            return efectos.cerrarApp(pids: pids) ? "Cerrando \(nombre)" : "\(nombre) ya no está abierta"
        case let .cerrarVentana(nombre, id, pid):
            return efectos.cerrarVentana(id: id, pid: pid) ? "Ventana de \(nombre) cerrada" : "No he podido cerrar la ventana de \(nombre)"
        case let .abrir(url, app, consulta):
            return efectos.abrir(url: url) ? "Búsqueda de «\(consulta)» abierta en \(app): elige qué suena" : "No he podido abrir \(app)"
        case let .wifi(encender):
            return efectos.fijarWifi(encender) ? (encender ? "Wifi encendido" : "Wifi apagado")
                : "No he podido \(encender ? "encender" : "apagar") el wifi"
        case let .bluetooth(encender):
            return efectos.fijarBluetooth(encender) ? (encender ? "Bluetooth encendido" : "Bluetooth apagado")
                : "No he podido \(encender ? "encender" : "apagar") el bluetooth"
        case let .recordatorio(titulo, fecha, descripcion):
            if let fallo = await efectos.crearRecordatorio(titulo: titulo, fecha: fecha) { return fallo }
            if titulo == "Alarma", let descripcion { return "Alarma \(descripcion)" }
            return "Recordatorio «\(titulo)»" + (descripcion.map { " para \($0)" } ?? "")
        case let .airdrop(ruta):
            let nombre = (ruta as NSString).lastPathComponent
            return efectos.airdrop(ruta) ? "AirDrop abierto con «\(nombre)»: elige a quién" : "No he podido abrir AirDrop"
        }
    }
}
