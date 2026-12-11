// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import AppKit
import ApplicationServices

/// El lado con efectos de las manos del asistente (11-12): lee la ventana de una app por Accesibilidad y pulsa o
/// escribe con acciones AX sobre el control. Nunca activa ni sube la app, ni manda eventos de ratón o teclado: si el
/// control no se deja accionar así, el plan ya lo ha dicho y aquí no se llega.
final class EfectosManosDelMac: EfectosManos {
    typealias Elemento = AXUIElement

    /// Lo más que tarda una lectura: con más, se da por incompleta y no se pulsa nada.
    private static let tiempoLectura: TimeInterval = 2.5

    func leer(_ peticion: PeticionManos) -> LeidoManos<AXUIElement> {
        guard AXIsProcessTrusted() else { return .fallo(MensajeManos.sinPermiso) }
        let propio = ProcessInfo.processInfo.processIdentifier
        let regulares = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != propio
        }
        let recientes = WindowUseTracker.shared.apps
        let pid: pid_t
        switch peticion.app {
        case .delante:
            // Mientras Alex habla, delante sigue su app; si fuese Openbar, la última que usó.
            guard let elegido = ManosPorVoz.elegirDelante(delante: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                                          recientes: recientes,
                                                          abiertas: regulares.map(\.processIdentifier), propio: propio)
            else { return .fallo(MensajeVentana.sinDelante) }
            pid = elegido
        case let .app(pedido):
            let abiertas = regulares.map { AppAbierta(pid: $0.processIdentifier, nombre: $0.localizedName ?? "") }
            switch VentanaPorVoz.elegirApp(pedido, entre: abiertas) {
            case .ninguna: return .fallo(MensajeManos.noEncuentro(pedido))
            case let .ambigua(nombres): return .fallo(MensajeManos.ambigua(pedido, nombres))
            case let .app(_, pids):
                // Varias instancias de la misma app: la que se usó la última.
                guard let primero = pids.first else { return .fallo(MensajeManos.noEncuentro(pedido)) }
                pid = recientes.first(where: pids.contains) ?? primero
            }
        }
        let nombre = regulares.first { $0.processIdentifier == pid }?.localizedName ?? "La app de delante"
        let acceso = AccesoManosAX(plazo: Self.tiempoLectura)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let ventana = acceso.elemento(app, kAXFocusedWindowAttribute) ?? acceso.elemento(app, kAXMainWindowAttribute)
        else { return .fallo(MensajeManos.sinVentana(nombre)) }
        // Solo cuenta el foco si está en esa ventana: escribir en otra ventana de la app sería escribir a ciegas.
        let enfocado = acceso.elemento(app, kAXFocusedUIElementAttribute).flatMap { foco in
            acceso.elemento(foco, kAXWindowAttribute).map { CFEqual($0, ventana) } == true ? foco : nil
        }
        let leido = LectorManos.leer(acceso, ventana: ventana, enfocado: enfocado)
        let lectura = LecturaManos(app: nombre, pid: pid, ventana: AXWindowResolver.windowID(for: ventana),
                                   controles: leido.controles, incompleta: leido.incompleta || acceso.vencido)
        return .lectura(lectura, elementos: leido.elementos)
    }

    func escribir(_ texto: String, modo: ModoEscritura, en elemento: AXUIElement) -> Bool {
        let resultado: AXError
        let esperado: String
        switch modo {
        case .insertar:
            resultado = AXUIElementSetAttributeValue(elemento, kAXSelectedTextAttribute as CFString, texto as CFString)
            esperado = texto
        case let .fijarValor(valor):
            resultado = AXUIElementSetAttributeValue(elemento, kAXValueAttribute as CFString, valor as CFString)
            esperado = valor
        }
        guard resultado == .success else { return false }
        // Se lee de vuelta: un .success que no dejó el texto no cuenta como escrito.
        var leido: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elemento, kAXValueAttribute as CFString, &leido) == .success,
              let valor = leido as? String else { return true }
        return valor.contains(esperado)
    }

    func pulsar(_ elemento: AXUIElement) -> Bool {
        AXUIElementPerformAction(elemento, kAXPressAction as CFString) == .success
    }

    func pausa() {
        Thread.sleep(forTimeInterval: 0.35)
    }
}

/// Las preguntas de LectorManos hechas por AX, con un plazo total: una app colgada no deja la isla esperando.
final class AccesoManosAX: AccesoManos {
    typealias Elemento = AXUIElement

    private let limite: TimeInterval
    private(set) var vencido = false

    init(plazo: TimeInterval) {
        limite = ProcessInfo.processInfo.systemUptime + plazo
    }

    func elemento(_ elemento: AXUIElement, _ atributo: String) -> AXUIElement? {
        guard let valor = valor(elemento, atributo), CFGetTypeID(valor) == AXUIElementGetTypeID() else { return nil }
        let hallado = valor as! AXUIElement
        AXUIElementSetMessagingTimeout(hallado, 0.25)
        return hallado
    }

    func texto(_ elemento: AXUIElement, _ atributo: String) -> String? {
        valor(elemento, atributo) as? String
    }

    func hijos(_ elemento: AXUIElement) -> [AXUIElement] {
        guard ProcessInfo.processInfo.systemUptime < limite else {
            vencido = true
            return []
        }
        let hijos = (valor(elemento, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        // El plazo de AX vale solo para el elemento que lo recibe.
        hijos.forEach { AXUIElementSetMessagingTimeout($0, 0.25) }
        return hijos
    }

    func acciones(_ elemento: AXUIElement) -> [String] {
        var nombres: CFArray?
        guard AXUIElementCopyActionNames(elemento, &nombres) == .success else { return [] }
        return (nombres as? [String]) ?? []
    }

    func marco(_ elemento: AXUIElement) -> CGRect? {
        var origen = CGPoint.zero, tamano = CGSize.zero
        guard let posicion = valor(elemento, kAXPositionAttribute), CFGetTypeID(posicion) == AXValueGetTypeID(),
              let medida = valor(elemento, kAXSizeAttribute), CFGetTypeID(medida) == AXValueGetTypeID(),
              AXValueGetValue(posicion as! AXValue, .cgPoint, &origen),
              AXValueGetValue(medida as! AXValue, .cgSize, &tamano) else { return nil }
        return CGRect(origin: origen, size: tamano)
    }

    func habilitado(_ elemento: AXUIElement) -> Bool {
        (valor(elemento, kAXEnabledAttribute) as? Bool) ?? true
    }

    func editable(_ elemento: AXUIElement, _ atributo: String) -> Bool {
        var puede: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(elemento, atributo as CFString, &puede) == .success && puede.boolValue
    }

    func mismo(_ a: AXUIElement, _ b: AXUIElement) -> Bool {
        CFEqual(a, b)
    }

    private func valor(_ elemento: AXUIElement, _ atributo: String) -> CFTypeRef? {
        var valor: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elemento, atributo as CFString, &valor) == .success else { return nil }
        return valor
    }
}
