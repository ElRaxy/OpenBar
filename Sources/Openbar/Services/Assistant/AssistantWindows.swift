// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import CoreGraphics
import Foundation

public enum ColocacionVentana: String, Codable, CaseIterable, Sendable {
    case izquierda, derecha, arriba, abajo
    case arribaIzquierda, arribaDerecha, abajoIzquierda, abajoDerecha
    case maximizar, centrar

    var accion: WindowLayoutAction {
        switch self {
        case .izquierda: .leftHalf
        case .derecha: .rightHalf
        case .arriba: .topHalf
        case .abajo: .bottomHalf
        case .arribaIzquierda: .topLeft
        case .arribaDerecha: .topRight
        case .abajoIzquierda: .bottomLeft
        case .abajoDerecha: .bottomRight
        case .maximizar: .maximize
        case .centrar: .center
        }
    }

    var hecho: String {
        switch self {
        case .izquierda: "a la izquierda"
        case .derecha: "a la derecha"
        case .arriba: "arriba"
        case .abajo: "abajo"
        case .arribaIzquierda: "arriba a la izquierda"
        case .arribaDerecha: "arriba a la derecha"
        case .abajoIzquierda: "abajo a la izquierda"
        case .abajoDerecha: "abajo a la derecha"
        case .maximizar: "en grande"
        case .centrar: "en el centro"
        }
    }
}

public enum VentanaPedida: Codable, Equatable, Sendable {
    case delante
    case app(String)
}

enum OrdenVentana {
    static func leer(_ texto: String) -> AccionAsistente? {
        let plegado = Asistente.plegar(texto)
        let palabras = plegado.split(separator: " ")
        guard let primera = palabras.first else { return nil }
        let verbo = String(primera)
        let resto = palabras.dropFirst().joined(separator: " ")
        if verbosColocar.contains(verbo) {
            guard let (trozo, colocacion) = posicion(resto),
                  let pedida = trozo.isEmpty ? VentanaPedida.delante : ventana(trozo) else { return nil }
            return .colocar(pedida, colocacion)
        }
        // 12-12: «minimiza la ventana»; se recupera desde el Dock, así que no pregunta.
        if verbosMinimizar.contains(verbo) {
            guard let pedida = resto.isEmpty ? VentanaPedida.delante : ventana(resto) else { return nil }
            return .minimizar(pedida)
        }
        if verbosMaximizar.contains(verbo) || verbosCentrar.contains(verbo) {
            guard let pedida = resto.isEmpty ? VentanaPedida.delante : ventana(resto) else { return nil }
            return .colocar(pedida, verbosMaximizar.contains(verbo) ? .maximizar : .centrar)
        }
        guard !parada.contains(verbo), let (trozo, colocacion) = posicion(plegado),
              (1...2).contains(trozo.split(separator: " ").count),
              let pedida = ventana(trozo) else { return nil }
        return .colocar(pedida, colocacion)
    }

    static func ladoALado(_ texto: String) -> AccionAsistente? {
        let plegado = Asistente.plegar(texto)
        let resto: String
        if let prefijo = ["divide", "reparte", "parte"].map({ $0 + " la pantalla entre " })
            .first(where: { plegado.hasPrefix($0) }) {
            resto = String(plegado.dropFirst(prefijo.count))
        } else {
            guard let final = finalesPareja.first(where: { antes(plegado, de: $0) != nil }),
                  let sinFinal = antes(plegado, de: final) else { return nil }
            let palabras = sinFinal.split(separator: " ")
            if let primera = palabras.first, verbosColocar.contains(String(primera)) {
                resto = palabras.dropFirst().joined(separator: " ")
            } else {
                resto = sinFinal
            }
        }
        let palabras = resto.split(separator: " ")
        guard let separador = palabras.firstIndex(where: { $0 == "y" || $0 == "e" }),
              let a = ventana(palabras[..<separador].joined(separator: " ")),
              let b = ventana(palabras[(separador + 1)...].joined(separator: " ")),
              a != b else { return nil }
        return .ladoALado(a, b)
    }

    static func ventana(_ trozo: String) -> VentanaPedida? {
        var nombre = Asistente.plegar(trozo)
        if delante.contains(nombre) { return .delante }
        if let prefijo = prefijos.first(where: { nombre.hasPrefix($0) }) {
            nombre = String(nombre.dropFirst(prefijo.count))
        }
        let palabras = nombre.split(separator: " ")
        guard let primera = palabras.first, palabras.count <= 3,
              !parada.contains(String(primera)) else { return nil }
        return .app(nombre)
    }

    private static let verbosColocar: Set<String> = [
        "pon", "ponme", "ponla", "ponlo", "mueve", "mueveme", "muevela", "muevelo",
        "coloca", "colocame", "colocala", "colocalo", "lleva", "llevame", "llevala", "llevalo",
        "manda", "mandame", "mandala", "mandalo", "pasa", "pasame", "pasala", "pasalo",
        "deja", "dejame", "dejala", "dejalo",
    ]
    private static let verbosMaximizar: Set<String> = [
        "maximiza", "maximizame", "maximizala", "maximizalo", "maximizar",
        "agranda", "agrandame", "agrandala", "agrandalo", "amplia", "ampliame", "ampliala", "amplialo",
    ]
    private static let verbosCentrar: Set<String> = ["centra", "centrame", "centrala", "centralo", "centrar"]
    private static let verbosMinimizar: Set<String> = ["minimiza", "minimizame", "minimizala", "minimizalo", "minimizar"]
    private static let delante: Set<String> = [
        "esto", "esta", "este", "eso", "esa", "ese", "lo", "la", "esta ventana", "esa ventana",
        "la ventana", "esta app", "la app", "la de delante", "lo de delante", "la ventana de delante",
        "la que tengo delante", "la que tengo abierta", "la actual", "la ventana actual", "aqui",
    ]
    private static let prefijos = [
        "la ventana de ", "la ventana del ", "las ventanas de ", "la app de ", "la app ",
        "la aplicacion de ", "la aplicacion ",
    ]
    private static let parada: Set<String> = [
        "el", "la", "los", "las", "un", "una", "unos", "unas", "mi", "mis", "tu", "tus", "su", "sus",
        "nuestro", "nuestra", "este", "esta", "ese", "esa", "aquel", "aquella", "lo", "todo", "toda",
        "que", "de", "del", "al", "a", "en", "y", "o", "gira", "gire", "tuerce", "dobla", "sigue",
        "ve", "vete", "mira", "hay", "estoy", "voy", "vamos", "me", "te", "se", "le", "les", "no", "si",
        "luego", "despues", "ahora", "recto", "entonces", "mas", "muy", "mejor", "ya",
    ]
    private static let finalesPareja = [
        "lado a lado", "uno al lado del otro", "una al lado de la otra", "juntas", "juntos", "en dos mitades",
    ]

    private static let posiciones: [(sufijo: String, colocacion: ColocacionVentana)] = {
        var tabla: [(sufijo: String, colocacion: ColocacionVentana)] = []
        let lados: [(String, ColocacionVentana)] = [("izquierda", .izquierda), ("derecha", .derecha)]
        for (lado, colocacion) in lados {
            for sufijo in ["a la \(lado)", "en la \(lado)", "a la mitad \(lado)",
                           "en la mitad \(lado)", "en la parte \(lado)"] {
                tabla.append((sufijo, colocacion))
            }
        }
        let alturas: [(String, String, ColocacionVentana)] = [
            ("arriba", "superior", .arriba), ("abajo", "inferior", .abajo),
        ]
        for (altura, adjetivo, colocacion) in alturas {
            for sufijo in [altura, "en la mitad de \(altura)", "a la mitad de \(altura)",
                           "en la mitad \(adjetivo)", "en la parte de \(altura)"] {
                tabla.append((sufijo, colocacion))
            }
            for (lado, _) in lados {
                let cuarto: ColocacionVentana
                if colocacion == .arriba {
                    cuarto = lado == "izquierda" ? .arribaIzquierda : .arribaDerecha
                } else {
                    cuarto = lado == "izquierda" ? .abajoIzquierda : .abajoDerecha
                }
                for sufijo in ["\(altura) a la \(lado)", "\(altura) \(lado)", "\(altura) en la \(lado)",
                               "a la \(lado) \(altura)", "en la esquina de \(altura) a la \(lado)",
                               "en la esquina \(adjetivo) \(lado)", "en el cuarto de \(altura) a la \(lado)"] {
                    tabla.append((sufijo, cuarto))
                }
            }
        }
        for sufijo in ["en grande", "a pantalla completa", "en pantalla completa", "en toda la pantalla",
                       "a toda pantalla", "maximizada", "maximizado"] {
            tabla.append((sufijo, .maximizar))
        }
        for sufijo in ["en el centro", "al centro", "centrada", "centrado", "en medio"] {
            tabla.append((sufijo, .centrar))
        }
        // Los cuartos deben ganar a las mitades que comparten su final.
        return tabla.sorted {
            if $0.sufijo.count != $1.sufijo.count { return $0.sufijo.count > $1.sufijo.count }
            return $0.sufijo < $1.sufijo
        }
    }()

    private static func posicion(_ texto: String) -> (String, ColocacionVentana)? {
        for (sufijo, colocacion) in posiciones {
            if let trozo = antes(texto, de: sufijo) { return (trozo, colocacion) }
        }
        return nil
    }

    private static func antes(_ texto: String, de sufijo: String) -> String? {
        if texto == sufijo { return "" }
        guard texto.hasSuffix(" " + sufijo) else { return nil }
        return String(texto.dropLast(sufijo.count + 1))
    }
}

struct AppAbierta: Equatable, Sendable {
    let pid: Int32
    let nombre: String
}

enum EleccionApp: Equatable, Sendable {
    case app(nombre: String, pids: [Int32])
    case ambigua([String])
    case ninguna
}

struct HechosVentana: Equatable, Sendable {
    var proceso: Int32
    var enPantalla: Bool
    var minimizada: Bool
    var appOculta: Bool
    var pantallaCompleta: Bool
    var otroEscritorio: Bool
}

enum EleccionVentana: Equatable, Sendable {
    case ventana(Int)
    case variosProcesos
    case oculta, pantallaCompleta, otroEscritorio, minimizada, sinVentanas
}

struct PantallaVoz: Equatable, Sendable {
    var marco: CGRect
    var visible: CGRect
    var escala: CGFloat
}

enum VentanaPorVoz {
    static func elegirApp(_ pedido: String, entre apps: [AppAbierta]) -> EleccionApp {
        let plegado = Asistente.plegar(pedido)
        guard !plegado.isEmpty else { return .ninguna }
        let compacto = plegado.replacingOccurrences(of: " ", with: "")
        let candidatas = apps.map { app in
            let nombre = Asistente.plegar(app.nombre)
            return (app: app, nombre: nombre, compacto: nombre.replacingOccurrences(of: " ", with: ""))
        }
        let exactas = candidatas.filter { $0.nombre == plegado || $0.compacto == compacto }
        if let eleccion = resolver(exactas.map { $0.app }) { return eleccion }
        let palabras = candidatas.filter {
            (" " + $0.nombre + " ").contains(" " + plegado + " ")
                || (compacto.count >= 4 && $0.compacto.hasPrefix(compacto))
        }
        if let eleccion = resolver(palabras.map { $0.app }) { return eleccion }
        guard compacto.count >= 4 else { return .ninguna }
        let tope = compacto.count <= 5 ? 1 : 2
        let aproximadas = candidatas.filter { candidata in
            if distancia(compacto, candidata.compacto) <= tope { return true }
            return candidata.nombre.split(separator: " ").contains {
                $0.count >= 4 && distancia(compacto, String($0)) <= tope
            }
        }
        return resolver(aproximadas.map { $0.app }) ?? .ninguna
    }

    static func elegirVentana(_ ventanas: [HechosVentana]) -> EleccionVentana {
        var primera: Int?
        var proceso: Int32?
        for (indice, ventana) in ventanas.enumerated() where ventana.enPantalla && !ventana.minimizada
            && !ventana.appOculta && !ventana.pantallaCompleta && !ventana.otroEscritorio {
            if let proceso, proceso != ventana.proceso { return .variosProcesos }
            if primera == nil { primera = indice }
            proceso = ventana.proceso
        }
        if let primera { return .ventana(primera) }
        if ventanas.contains(where: { $0.appOculta }) { return .oculta }
        if ventanas.contains(where: { $0.pantallaCompleta }) { return .pantallaCompleta }
        if ventanas.contains(where: { $0.otroEscritorio || (!$0.enPantalla && !$0.minimizada) }) {
            return .otroEscritorio
        }
        if ventanas.contains(where: { $0.minimizada }) { return .minimizada }
        return .sinVentanas
    }

    static func pantalla(de ventana: CGRect, en pantallas: [PantallaVoz]) -> PantallaVoz? {
        guard var elegida = pantallas.first else { return nil }
        var mayor: CGFloat = 0
        for pantalla in pantallas {
            let interseccion = ventana.intersection(pantalla.marco)
            let area = interseccion.isNull || interseccion.isEmpty ? 0 : interseccion.width * interseccion.height
            if area > mayor {
                elegida = pantalla
                mayor = area
            }
        }
        return elegida
    }

    static func destino(_ colocacion: ColocacionVentana, ventana: CGRect, visible: CGRect,
                        huecoVentanas: CGFloat = 0, huecoPantalla: CGFloat = 0) -> CGRect {
        WindowLayoutGeometry.rect(for: colocacion.accion, current: ventana, visibleFrame: visible,
                                  windowGap: huecoVentanas, screenGap: huecoPantalla).integral
    }

    private static func resolver(_ coincidencias: [AppAbierta]) -> EleccionApp? {
        guard let primera = coincidencias.first else { return nil }
        var nombres: [String: String] = [:]
        for app in coincidencias {
            let plegado = Asistente.plegar(app.nombre)
            if nombres[plegado] == nil { nombres[plegado] = app.nombre }
        }
        if nombres.count == 1 { return .app(nombre: primera.nombre, pids: coincidencias.map(\.pid)) }
        return .ambigua(nombres.values.sorted())
    }

    private static func distancia(_ primero: String, _ segundo: String) -> Int {
        let a = Array(primero), b = Array(segundo)
        var anterior = Array(0...b.count)
        for (i, letra) in a.enumerated() {
            var actual = [i + 1]
            for (j, otra) in b.enumerated() {
                actual.append(min(anterior[j + 1] + 1, actual[j] + 1,
                                  anterior[j] + (letra == otra ? 0 : 1)))
            }
            anterior = actual
        }
        return anterior[b.count]
    }
}

enum MensajeVentana {
    static let sinPermiso: String = "Para mover ventanas necesito el permiso de Accesibilidad: Ajustes del Sistema › Privacidad y seguridad › Accesibilidad"
    static let sinDelante: String = "No sé qué ventana tienes delante"

    static func hecho(_ app: String, _ colocacion: ColocacionVentana) -> String {
        app + " " + colocacion.hecho
    }

    static func ladoALado(_ a: String, _ b: String) -> String {
        "\(a) y \(b) lado a lado"
    }

    static func noEncuentro(_ pedido: String) -> String {
        "No hay ninguna app abierta que se llame «\(pedido)»"
    }

    static func ambigua(_ pedido: String, _ nombres: [String]) -> String {
        let lista: String
        if nombres.count > 1, let ultimo = nombres.last {
            lista = nombres.dropLast().joined(separator: ", ") + " o " + ultimo
        } else {
            lista = nombres.first ?? ""
        }
        return "«\(pedido)» puede ser \(lista): no muevo nada"
    }

    static func noSeMueve(_ app: String) -> String {
        "No puedo mover la ventana de \(app)"
    }

    static func fallo(_ app: String, _ eleccion: EleccionVentana) -> String {
        switch eleccion {
        case .oculta: "\(app) está oculta"
        case .pantallaCompleta: "\(app) está en pantalla completa"
        case .otroEscritorio: "\(app) está en otro escritorio"
        case .minimizada: "\(app) tiene la ventana minimizada"
        case .sinVentanas: "\(app) no tiene ventanas abiertas"
        case .variosProcesos: "Hay más de un \(app) abierto con ventana aquí: no muevo ninguno"
        case .ventana: noSeMueve(app)
        }
    }
}
