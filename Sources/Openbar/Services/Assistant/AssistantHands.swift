// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation
import CoreGraphics

public struct PeticionManos: Codable, Equatable, Sendable {
    public var app: VentanaPedida
    public var escribir: String?
    public var pulsar: String?
    public var escribirEntero: String?

    public init(app: VentanaPedida, escribir: String? = nil, pulsar: String? = nil,
                escribirEntero: String? = nil) {
        self.app = app
        self.escribir = escribir
        self.pulsar = pulsar
        self.escribirEntero = escribirEntero
    }
}

enum OrdenManos {
    static let topeTexto = 500

    private static let verbosPulsar = [
        "pulsa", "pulse", "presiona", "aprieta", "dale a", "dale al", "haz clic en", "haz click en",
        "haz clic sobre", "haz click sobre", "clica en", "clica", "clic en", "click en",
    ]
    private static let verbosEscribir = ["escribe", "escribir", "teclea"]
    private static let prefijosBoton = [
        "el boton de", "el boton", "al boton de", "al boton", "boton de", "boton", "el", "la",
    ]
    private static let exclusiones: Set<String> = [
        "un", "una", "unos", "unas", "algo", "sobre", "me", "nos", "le", "les", "te",
    ]

    static func leer(_ texto: String) -> PeticionManos? {
        let limpio = limpiar(texto)
        if let resto = quitarInicio(limpio, entre: verbosPulsar) {
            guard let boton = leerBoton(resto) else { return nil }
            return PeticionManos(app: boton.app ?? .delante, pulsar: boton.texto)
        }
        guard let resto = quitarInicio(limpio, entre: verbosEscribir), !resto.isEmpty else { return nil }
        let palabras = resto.split(whereSeparator: \.isWhitespace)
        for palabra in palabras.reversed() where normalizar(String(palabra)) == "y" {
            let despues = String(resto[palabra.endIndex...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let pulsacion = quitarInicio(despues, entre: verbosPulsar) else { continue }
            let antes = String(resto[..<palabra.startIndex])
            let escritura = separarApp(antes)
            guard admiteTexto(escritura.texto), let boton = leerBoton(pulsacion) else { return nil }
            if let appTexto = escritura.app, let appBoton = boton.app, appTexto != appBoton { return nil }
            return PeticionManos(app: boton.app ?? escritura.app ?? .delante,
                                 escribir: escritura.texto, pulsar: boton.texto)
        }
        let escritura = separarApp(resto)
        guard admiteTexto(escritura.texto) else { return nil }
        return PeticionManos(app: escritura.app ?? .delante, escribir: escritura.texto,
                             escribirEntero: escritura.app == nil ? nil : limpiar(resto))
    }

    static func partir(_ texto: String) -> (antes: String, peticion: PeticionManos)? {
        var limites = [texto.startIndex]
        for indice in texto.indices where texto[indice] == "," {
            limites.append(texto.index(after: indice))
        }
        let palabras = texto.split(whereSeparator: \.isWhitespace)
        for palabra in palabras where normalizar(String(palabra)) == "y" {
            limites.append(palabra.endIndex)
        }
        for limite in limites.sorted() {
            guard let peticion = leer(String(texto[limite...])) else { continue }
            var antes = String(texto[..<limite]).trimmingCharacters(in: .whitespacesAndNewlines)
            if antes.last == "," {
                antes.removeLast()
            } else if limite != texto.startIndex,
                      let ultima = antes.split(whereSeparator: \.isWhitespace).last,
                      normalizar(String(ultima)) == "y" {
                antes = String(antes[..<ultima.startIndex])
            }
            return (antes.trimmingCharacters(in: .whitespacesAndNewlines), peticion)
        }
        return nil
    }

    private static func normalizar(_ texto: String) -> String {
        texto.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es"))
    }

    private static func quitarInicio(_ texto: String, entre prefijos: [String]) -> String? {
        let palabras = texto.split(whereSeparator: \.isWhitespace)
        for prefijo in prefijos {
            let cantidad = prefijo.split(separator: " ").count
            guard palabras.count >= cantidad,
                  normalizar(palabras.prefix(cantidad).joined(separator: " ")) == prefijo else { continue }
            let fin = palabras[cantidad - 1].endIndex
            return String(texto[fin...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private static func limpiar(_ texto: String) -> String {
        let sinEspacios = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        var extremos = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        // La interrogación interna pertenece al dictado «Hola, ¿qué tal?» de la tabla del contrato.
        if sinEspacios.contains("¿"), sinEspacios.first != "¿" { extremos.remove(charactersIn: "?") }
        if sinEspacios.contains("¡"), sinEspacios.first != "¡" { extremos.remove(charactersIn: "!") }
        return sinEspacios.trimmingCharacters(in: extremos)
    }

    private static func separarApp(_ texto: String) -> (texto: String, app: VentanaPedida?) {
        let limpio = limpiar(texto)
        let palabras = limpio.split(whereSeparator: \.isWhitespace)
        guard let en = palabras.last(where: { normalizar(String($0)) == "en" }),
              en.startIndex != limpio.startIndex else { return (limpio, nil) }
        let sufijo = limpiar(String(limpio[en.endIndex...]))
        let nombre = quitarInicio(sufijo, entre: ["la app", "la aplicacion", "la ventana de"]) ?? sufijo
        let directa = OrdenVentana.ventana(sufijo)
        let resuelta: VentanaPedida?
        if directa == .delante {
            resuelta = .delante
        } else {
            resuelta = OrdenVentana.ventana(nombre) ?? directa
        }
        guard let app = resuelta else { return (limpio, nil) }
        return (limpiar(String(limpio[..<en.startIndex])), app)
    }

    private static func leerBoton(_ texto: String) -> (texto: String, app: VentanaPedida?)? {
        let limpio = limpiar(texto)
        let sinPrefijo = quitarInicio(limpio, entre: prefijosBoton) ?? limpio
        let boton = separarApp(sinPrefijo)
        guard !boton.texto.isEmpty, boton.texto.split(whereSeparator: \.isWhitespace).count <= 6 else { return nil }
        return boton
    }

    private static func admiteTexto(_ texto: String) -> Bool {
        guard !texto.isEmpty else { return false }
        let primera = Asistente.plegar(texto).split(separator: " ").first.map(String.init)
        return primera.map { !exclusiones.contains($0) } ?? true
    }
}

struct ControlManos: Equatable, Sendable {
    var indice: Int
    var rol: String
    var subrol: String?
    var etiqueta: String
    var marco: CGRect?
    var habilitado: Bool
    var acciones: [String]
    var enfocado: Bool
    var valor: String?
    var valorEditable: Bool
    var seleccionEditable: Bool
    var enDialogoSeguro: Bool
}

struct LecturaManos: Equatable, Sendable {
    var app: String
    var pid: Int32
    var ventana: UInt32?
    var controles: [ControlManos]
    var incompleta: Bool
}

protocol AccesoManos {
    associatedtype Elemento
    func texto(_ elemento: Elemento, _ atributo: String) -> String?
    func hijos(_ elemento: Elemento) -> [Elemento]
    func acciones(_ elemento: Elemento) -> [String]
    func marco(_ elemento: Elemento) -> CGRect?
    func habilitado(_ elemento: Elemento) -> Bool
    func editable(_ elemento: Elemento, _ atributo: String) -> Bool
    func mismo(_ a: Elemento, _ b: Elemento) -> Bool
}

enum LectorManos {
    static let topeNodos = 4000
    static let topeProfundidad = 40
    static let rolesBoton: Set<String> = [
        "AXButton", "AXLink", "AXMenuButton", "AXPopUpButton", "AXRadioButton", "AXCheckBox",
    ]
    static let rolesTexto: Set<String> = [
        "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXSecureTextField",
    ]

    static func leer<A: AccesoManos>(_ acceso: A, ventana: A.Elemento, enfocado: A.Elemento?)
        -> (controles: [ControlManos], elementos: [A.Elemento], incompleta: Bool) {
        var controles: [ControlManos] = []
        var elementos: [A.Elemento] = []
        var contenedores: [Int] = []
        var seguros: Set<Int> = []
        var siguienteContenedor = 0
        var visitados = 0
        var incompleta = false

        func visitar(_ elemento: A.Elemento, profundidad: Int, contenedor: Int) {
            guard profundidad <= topeProfundidad, visitados < topeNodos else { return }
            visitados += 1
            let rol = acceso.texto(elemento, "AXRole") ?? ""
            var contenedor = contenedor
            if rol == "AXSheet" {
                siguienteContenedor += 1
                contenedor = siguienteContenedor
            }
            if rolesBoton.contains(rol) || rolesTexto.contains(rol) {
                let leido = control(acceso, elemento: elemento, rol: rol, indice: controles.count, enfocado: enfocado)
                controles.append(leido)
                elementos.append(elemento)
                contenedores.append(contenedor)
                if ManosPorVoz.esSeguro(leido) { seguros.insert(contenedor) }
            }
            if visitados == topeNodos {
                incompleta = true
                return
            }
            guard profundidad < topeProfundidad else { return }
            for hijo in acceso.hijos(elemento) {
                visitar(hijo, profundidad: profundidad + 1, contenedor: contenedor)
                if incompleta { break }
            }
        }

        visitar(ventana, profundidad: 0, contenedor: 0)
        if let enfocado, !elementos.contains(where: { acceso.mismo($0, enfocado) }),
           let rol = acceso.texto(enfocado, "AXRole"), rolesTexto.contains(rol) {
            let leido = control(acceso, elemento: enfocado, rol: rol, indice: controles.count, enfocado: enfocado)
            controles.append(leido)
            elementos.append(enfocado)
            contenedores.append(0)
            if ManosPorVoz.esSeguro(leido) { seguros.insert(0) }
        }
        // El campo seguro puede estar después del botón en el recorrido.
        for indice in controles.indices {
            controles[indice].enDialogoSeguro = seguros.contains(contenedores[indice])
        }
        return (controles, elementos, incompleta)
    }

    private static func control<A: AccesoManos>(_ acceso: A, elemento: A.Elemento, rol: String,
                                               indice: Int, enfocado: A.Elemento?) -> ControlManos {
        let esTexto = rolesTexto.contains(rol)
        let etiqueta = ["AXTitle", "AXDescription", "AXPlaceholderValue"].lazy
            .compactMap { acceso.texto(elemento, $0)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        var control = ControlManos(
            indice: indice, rol: rol, subrol: acceso.texto(elemento, "AXSubrole"), etiqueta: etiqueta,
            marco: acceso.marco(elemento), habilitado: acceso.habilitado(elemento), acciones: acceso.acciones(elemento),
            enfocado: enfocado.map { acceso.mismo(elemento, $0) } ?? false, valor: nil,
            valorEditable: esTexto && acceso.editable(elemento, "AXValue"),
            seleccionEditable: esTexto && acceso.editable(elemento, "AXSelectedText"), enDialogoSeguro: false
        )
        if esTexto && !ManosPorVoz.esSeguro(control) { control.valor = acceso.texto(elemento, "AXValue") }
        return control
    }
}

enum ManosPorVoz {
    static let pistasSecretas = [
        "contrasena", "clave", "password", "passcode", "pin", "codigo de verificacion", "codigo de seguridad",
        "cvv", "cvc", "numero de tarjeta", "tarjeta", "card", "token", "iban", "otp", "dos factores",
        "two factor", "2fa", "secret", "secreto",
    ]
    static let botonesDelicados = [
        "eliminar", "borrar", "suprimir", "vaciar", "vaciar papelera", "pagar", "comprar", "transferir",
        "enviar dinero", "desinstalar", "formatear", "cerrar sesion", "restablecer", "descartar", "publicar",
        "delete", "remove", "erase", "pay", "buy", "purchase", "checkout", "empty trash", "transfer",
        "uninstall", "format", "sign out", "log out", "reset", "discard", "publish",
    ]

    static func elegirDelante(delante: Int32?, recientes: [Int32], abiertas: [Int32], propio: Int32) -> Int32? {
        if let delante, delante != propio, abiertas.contains(delante) { return delante }
        return recientes.first { $0 != propio && abiertas.contains($0) }
    }

    static func esSeguro(_ control: ControlManos) -> Bool {
        if control.rol == "AXSecureTextField" || control.subrol == "AXSecureTextField" { return true }
        guard LectorManos.rolesTexto.contains(control.rol) else { return false }
        // Por palabras: «Opinión» no es un PIN.
        let etiqueta = " " + Asistente.plegar(control.etiqueta) + " "
        return pistasSecretas.contains { etiqueta.contains(" " + $0 + " ") }
    }

    static func esDelicado(_ etiqueta: String) -> Bool {
        let plegada = " " + Asistente.plegar(etiqueta) + " "
        return botonesDelicados.contains { plegada.contains(" " + $0 + " ") }
    }

    static func planificar(_ peticion: PeticionManos, lectura: LecturaManos) -> ResultadoPlan {
        guard peticion.escribir != nil || peticion.pulsar != nil else { return .fallo(MensajeManos.nadaQueHacer) }
        var plan = PlanManos(app: lectura.app, pid: lectura.pid, ventana: lectura.ventana, texto: nil,
                             campo: nil, modo: nil, huellaCampo: nil, etiquetaBoton: nil, boton: nil,
                             huellaBoton: nil, delicado: false, pregunta: "")
        if let escribir = peticion.escribir {
            let texto = escribir.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !texto.isEmpty else { return .fallo(MensajeManos.nadaQueHacer) }
            guard texto.count <= OrdenManos.topeTexto else { return .fallo(MensajeManos.demasiadoTexto) }
            let campos = lectura.controles.filter { LectorManos.rolesTexto.contains($0.rol) }
            let campo: ControlManos
            if let enfocado = campos.first(where: { $0.enfocado }) {
                guard !esSeguro(enfocado) else { return .fallo(MensajeManos.campoSeguro) }
                campo = enfocado
            } else {
                let candidatos = campos.filter { !esSeguro($0) }
                if candidatos.count > 1 { return .fallo(MensajeManos.variosCampos(lectura.app)) }
                guard let unico = candidatos.first else {
                    return .fallo(campos.contains(where: esSeguro)
                                  ? MensajeManos.campoSeguro : MensajeManos.sinCampo(lectura.app))
                }
                campo = unico
            }
            guard !campo.enDialogoSeguro else { return .fallo(MensajeManos.dialogoSeguro) }
            if campo.seleccionEditable {
                plan.modo = .insertar
            } else if campo.valorEditable {
                plan.modo = .fijarValor((campo.valor ?? "") + texto)
            } else {
                return .fallo(MensajeManos.noDejaEscribir(lectura.app))
            }
            plan.texto = texto
            plan.campo = campo.indice
            plan.huellaCampo = huella(campo)
        }
        if let pulsar = peticion.pulsar {
            let pedido = Asistente.plegar(pulsar)
            guard !pedido.isEmpty else { return .fallo(MensajeManos.nadaQueHacer) }
            let botones = lectura.controles.filter { LectorManos.rolesBoton.contains($0.rol) }
            var coincidencias = botones.filter { Asistente.plegar($0.etiqueta) == pedido }
            if coincidencias.isEmpty, pedido.filter(\.isLetter).count >= 3 {
                coincidencias = botones.filter {
                    (" " + Asistente.plegar($0.etiqueta) + " ").contains(" " + pedido + " ")
                }
            }
            if coincidencias.count > 1 {
                return .fallo(MensajeManos.ambiguo(pulsar, lectura.app, coincidencias.count))
            }
            plan.etiquetaBoton = pulsar
            plan.delicado = esDelicado(pulsar)
            if let boton = coincidencias.first {
                guard !lectura.incompleta else { return .fallo(MensajeManos.lecturaIncompleta(lectura.app)) }
                guard !boton.enDialogoSeguro else { return .fallo(MensajeManos.dialogoSeguro) }
                if !boton.habilitado {
                    guard peticion.escribir != nil else {
                        return .fallo(MensajeManos.desactivado(boton.etiqueta, lectura.app))
                    }
                } else {
                    guard boton.acciones.contains("AXPress") else {
                        return .fallo(MensajeManos.noDejaPulsar(lectura.app, boton.etiqueta))
                    }
                    plan.boton = boton.indice
                    plan.etiquetaBoton = boton.etiqueta
                    plan.huellaBoton = huella(boton)
                    plan.delicado = esDelicado(boton.etiqueta)
                }
            } else if peticion.escribir == nil {
                return .fallo(lectura.incompleta ? MensajeManos.lecturaIncompleta(lectura.app)
                              : MensajeManos.sinBoton(pulsar, lectura.app))
            }
        }
        plan.pregunta = MensajeManos.pregunta(texto: plan.texto, boton: plan.etiquetaBoton, app: plan.app)
        return .plan(plan)
    }

    private static func huella(_ control: ControlManos) -> HuellaControl {
        HuellaControl(rol: control.rol, subrol: control.subrol, etiqueta: control.etiqueta, marco: control.marco)
    }
}

enum ModoEscritura: Equatable, Sendable {
    case insertar
    case fijarValor(String)
}

struct HuellaControl: Equatable, Sendable {
    var rol: String
    var subrol: String?
    var etiqueta: String
    var marco: CGRect?
}

struct PlanManos: Equatable, Sendable {
    var app: String
    var pid: Int32
    var ventana: UInt32?
    var texto: String?
    var campo: Int?
    var modo: ModoEscritura?
    var huellaCampo: HuellaControl?
    var etiquetaBoton: String?
    var boton: Int?
    var huellaBoton: HuellaControl?
    var delicado: Bool
    var pregunta: String
}

enum ResultadoPlan: Equatable, Sendable {
    case plan(PlanManos)
    case fallo(String)
}

enum MensajeManos {
    static let sinPermiso = "Para pulsar y escribir en apps necesito el permiso de Accesibilidad: Ajustes del Sistema › Privacidad y seguridad › Accesibilidad"
    static let nadaQueHacer = "No sé qué pulsar ni qué escribir"
    static let demasiadoTexto = "Es demasiado texto para escribirlo de una vez (máximo 500 caracteres)"
    static let campoSeguro = "No escribo en campos de contraseña"
    static let dialogoSeguro = "Es un diálogo de contraseña: no toco nada"
    static let no = "Vale, no hago nada"
    static let sinRespuesta = "Sin respuesta en 15 s: no hago nada"
    static let cerrada = "Se cerró la pregunta: no hago nada"

    static func variosCampos(_ app: String) -> String {
        "Hay varios sitios donde escribir en \(app): pon el cursor en uno y vuelve a pedírmelo"
    }

    static func sinCampo(_ app: String) -> String {
        "No veo dónde escribir en \(app)"
    }

    static func noDejaEscribir(_ app: String) -> String {
        "\(app) no deja escribir ahí sin ponerla delante: no lo hago"
    }

    static func ambiguo(_ boton: String, _ app: String, _ cuantos: Int) -> String {
        "Hay \(cuantos) botones \"\(boton)\" en \(app): no pulso ninguno"
    }

    static func sinBoton(_ boton: String, _ app: String) -> String {
        "No veo ningún botón \"\(boton)\" en \(app): no hago nada"
    }

    static func lecturaIncompleta(_ app: String) -> String {
        "\(app) tiene demasiados controles para leerlos enteros: no pulso nada"
    }

    static func desactivado(_ boton: String, _ app: String) -> String {
        "El botón \"\(boton)\" está desactivado en \(app)"
    }

    static func noDejaPulsar(_ app: String, _ boton: String) -> String {
        "\(app) no deja pulsar \"\(boton)\" sin ponerla delante: no lo hago"
    }

    static func cambiado(_ app: String) -> String {
        "\(app) ha cambiado desde que pregunté: no hago nada"
    }

    static func noEscribio(_ app: String) -> String {
        "No he podido escribir en \(app)"
    }

    static func noPulso(_ boton: String, _ app: String) -> String {
        "No he podido pulsar \"\(boton)\" en \(app)"
    }

    static func vista(_ texto: String) -> String {
        texto.count <= 60 ? texto : String(texto.prefix(60)) + "…"
    }

    static func pregunta(texto: String?, boton: String?, app: String) -> String {
        switch (texto, boton) {
        case let (texto?, boton?): "¿Escribo \"\(vista(texto))\" y pulso \"\(boton)\" en \(app)?"
        case let (texto?, nil): "¿Escribo \"\(vista(texto))\" en \(app)?"
        case let (nil, boton?): "¿Pulso \"\(boton)\" en \(app)?"
        case (nil, nil): nadaQueHacer
        }
    }

    static func hecho(texto: String?, boton: String?, app: String) -> String {
        switch (texto, boton) {
        case let (texto?, boton?): "Escrito \"\(vista(texto))\" y pulsado \"\(boton)\" en \(app)"
        case let (texto?, nil): "Escrito \"\(vista(texto))\" en \(app)"
        case let (nil, boton?): "Pulsado \"\(boton)\" en \(app)"
        case (nil, nil): nadaQueHacer
        }
    }

    static func noEncuentro(_ pedido: String) -> String {
        "No hay ninguna app abierta que se llame \"\(pedido)\""
    }

    static func ambigua(_ pedido: String, _ nombres: [String]) -> String {
        let lista: String
        if nombres.count > 1, let ultimo = nombres.last {
            lista = nombres.dropLast().joined(separator: ", ") + " o " + ultimo
        } else {
            lista = nombres.first ?? ""
        }
        return "\"\(pedido)\" puede ser \(lista): no toco nada"
    }

    static func sinVentana(_ app: String) -> String {
        "\(app) no tiene ninguna ventana abierta"
    }
}

enum LeidoManos<Elemento> {
    case lectura(LecturaManos, elementos: [Elemento])
    case fallo(String)
}

protocol EfectosManos {
    associatedtype Elemento
    func leer(_ peticion: PeticionManos) -> LeidoManos<Elemento>
    func escribir(_ texto: String, modo: ModoEscritura, en elemento: Elemento) -> Bool
    func pulsar(_ elemento: Elemento) -> Bool
    func pausa()
}

struct PendienteManos: Equatable, Sendable {
    let id: Int
    let peticion: PeticionManos
    let plan: PlanManos
    let vence: Date
}

enum RespuestaManos: Equatable, Sendable {
    case ignorar
    case decir(String)
    case actuar(PendienteManos)
}

final class ManosConConfirmacion<Efectos: EfectosManos> {
    let efectos: Efectos
    let plazo: TimeInterval
    private(set) var pendiente: PendienteManos?
    private let reloj: () -> Date
    private var siguienteID = 0

    init(efectos: Efectos, plazo: TimeInterval = 15, reloj: @escaping () -> Date) {
        self.efectos = efectos
        self.plazo = plazo
        self.reloj = reloj
    }

    func preparar(_ peticion: PeticionManos) -> ResultadoPlan {
        let (efectiva, leido) = leerConReserva(peticion)
        switch leido {
        case let .lectura(lectura, _):
            return ManosPorVoz.planificar(efectiva, lectura: lectura)
        case let .fallo(mensaje):
            return .fallo(mensaje)
        }
    }

    /// «escribe nos vemos en casa»: si «casa» no es una app abierta, todo es el texto, para la app de delante. Al
    /// ejecutar se repite la misma elección, así el Sí actúa sobre lo que se preguntó.
    private func leerConReserva(_ peticion: PeticionManos) -> (PeticionManos, LeidoManos<Efectos.Elemento>) {
        let leido = efectos.leer(peticion)
        if case let .fallo(mensaje) = leido, let entero = peticion.escribirEntero, case let .app(nombre) = peticion.app,
           mensaje == MensajeManos.noEncuentro(nombre) {
            let reserva = PeticionManos(app: .delante, escribir: entero)
            return (reserva, efectos.leer(reserva))
        }
        return (peticion, leido)
    }

    func registrar(_ plan: PlanManos, peticion: PeticionManos) -> Int {
        siguienteID += 1
        pendiente = PendienteManos(id: siguienteID, peticion: peticion, plan: plan,
                                  vence: reloj().addingTimeInterval(plazo))
        return siguienteID
    }

    func responder(_ id: Int, si: Bool) -> RespuestaManos {
        guard let actual = pendiente, actual.id == id else { return .ignorar }
        pendiente = nil
        guard si else { return .decir(MensajeManos.no) }
        guard reloj() < actual.vence else { return .decir(MensajeManos.sinRespuesta) }
        return .actuar(actual)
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

    func ejecutar(_ pendiente: PendienteManos) -> String {
        let anterior = pendiente.plan
        let cambiado = MensajeManos.cambiado(anterior.app)
        let (peticion, leido) = leerConReserva(pendiente.peticion)
        guard case let .lectura(lectura, elementos) = leido,
              case let .plan(nuevo) = ManosPorVoz.planificar(peticion, lectura: lectura),
              mismaIdentidad(anterior, nuevo) else { return cambiado }
        // Se comprueban ambos índices antes de escribir para no dejar una compuesta a medias por un mapa inválido.
        if nuevo.texto != nil {
            guard let campo = nuevo.campo, nuevo.modo != nil, elementos.indices.contains(campo) else { return cambiado }
        }
        if let boton = nuevo.boton, !elementos.indices.contains(boton) { return cambiado }
        if let texto = nuevo.texto, let campo = nuevo.campo, let modo = nuevo.modo {
            guard efectos.escribir(texto, modo: modo, en: elementos[campo]) else {
                return MensajeManos.noEscribio(anterior.app)
            }
        }
        if let boton = nuevo.boton, let etiqueta = nuevo.etiquetaBoton {
            guard efectos.pulsar(elementos[boton]) else { return MensajeManos.noPulso(etiqueta, anterior.app) }
        } else if let etiqueta = nuevo.etiquetaBoton, let texto = nuevo.texto {
            efectos.pausa()
            let prefijo = MensajeManos.hecho(texto: texto, boton: nil, app: anterior.app) + " · "
            switch efectos.leer(peticion) {
            case let .fallo(mensaje):
                return prefijo + mensaje
            case let .lectura(lecturaFinal, elementosFinales):
                guard lecturaFinal.pid == nuevo.pid, lecturaFinal.ventana == nuevo.ventana else {
                    return prefijo + cambiado
                }
                let soloBoton = PeticionManos(app: peticion.app, pulsar: etiqueta)
                switch ManosPorVoz.planificar(soloBoton, lectura: lecturaFinal) {
                case let .fallo(mensaje):
                    return prefijo + mensaje
                case let .plan(final):
                    guard let boton = final.boton, let etiquetaFinal = final.etiquetaBoton,
                          elementosFinales.indices.contains(boton) else { return prefijo + cambiado }
                    guard efectos.pulsar(elementosFinales[boton]) else {
                        return prefijo + MensajeManos.noPulso(etiquetaFinal, anterior.app)
                    }
                    return MensajeManos.hecho(texto: texto, boton: etiquetaFinal, app: anterior.app)
                }
            }
        }
        return MensajeManos.hecho(texto: nuevo.texto, boton: nuevo.etiquetaBoton, app: anterior.app)
    }

    private func mismaIdentidad(_ anterior: PlanManos, _ nuevo: PlanManos) -> Bool {
        anterior.pid == nuevo.pid && anterior.ventana == nuevo.ventana && anterior.campo == nuevo.campo
            && anterior.huellaCampo == nuevo.huellaCampo && anterior.boton == nuevo.boton
            && anterior.huellaBoton == nuevo.huellaBoton && anterior.etiquetaBoton == nuevo.etiquetaBoton
            && anterior.texto == nuevo.texto
    }
}
