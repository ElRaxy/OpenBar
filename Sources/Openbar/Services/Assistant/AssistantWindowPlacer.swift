// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import AppKit

/// El lado con efectos de las órdenes de ventana (11-12). Lee las ventanas con WindowEnumerator, decide con
/// AssistantWindows.swift y coloca con WindowLayoutService, sin activar ni subir nada: si la ventana no está en este
/// escritorio, lo dice y no la trae.
@MainActor enum ColocadorVentanas {
    struct Elegida {
        let nombre: String
        let windowID: CGWindowID
        let propietario: pid_t
    }

    enum Eleccion {
        case ventana(Elegida)
        case fallo(String)
    }

    static func ejecutar(_ accion: AccionAsistente) -> String? {
        switch accion {
        case let .colocar(pedida, colocacion):
            guard AXIsProcessTrusted() else { return MensajeVentana.sinPermiso }
            let eleccion = elegir(pedida)
            guard case let .ventana(v) = eleccion else { return texto(eleccion) }
            return mover(v, colocacion.accion) != nil
                ? MensajeVentana.hecho(v.nombre, colocacion) : MensajeVentana.noSeMueve(v.nombre)
        case let .ladoALado(a, b):
            guard AXIsProcessTrusted() else { return MensajeVentana.sinPermiso }
            // Las dos se eligen antes de mover nada: si una falla, no se mueve ninguna.
            let primera = elegir(a), segunda = elegir(b)
            guard case let .ventana(izquierda) = primera else { return texto(primera) }
            guard case let .ventana(derecha) = segunda else { return texto(segunda) }
            guard izquierda.windowID != derecha.windowID else { return "Es la misma ventana dos veces: no muevo nada" }
            guard let pantalla = mover(izquierda, ColocacionVentana.izquierda.accion) else {
                return MensajeVentana.noSeMueve(izquierda.nombre)
            }
            // La segunda va a la pantalla de la primera, para que queden juntas.
            guard mover(derecha, ColocacionVentana.derecha.accion, en: pantalla) != nil else {
                return MensajeVentana.hecho(izquierda.nombre, .izquierda) + " · " + MensajeVentana.noSeMueve(derecha.nombre)
            }
            return MensajeVentana.ladoALado(izquierda.nombre, derecha.nombre)
        case let .minimizar(pedida):
            // 12-12: como mover, sin activar nada; vuelve desde el Dock.
            guard AXIsProcessTrusted() else { return MensajeVentana.sinPermiso }
            let eleccion = elegir(pedida)
            guard case let .ventana(v) = eleccion else { return texto(eleccion) }
            guard let ventana = ventanaAX(v),
                  AXUIElementSetAttributeValue(ventana, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success
            else { return "No puedo minimizar la ventana de \(v.nombre)" }
            return "\(v.nombre) minimizada"
        default:
            return nil
        }
    }

    /// El elemento AX de la ventana elegida: la enfocada, la principal o cualquiera de la app con ese id.
    static func ventanaAX(_ v: Elegida) -> AXUIElement? {
        let app = AXUIElementCreateApplication(v.propietario)
        AXUIElementSetMessagingTimeout(app, 0.35)
        var candidatas: [AXUIElement] = []
        for atributo in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var valor: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, atributo as CFString, &valor) == .success, let valor,
               CFGetTypeID(valor) == AXUIElementGetTypeID() {
                candidatas.append(valor as! AXUIElement)
            }
        }
        var lista: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &lista) == .success,
           let ventanas = lista as? [AXUIElement] {
            candidatas += ventanas
        }
        return candidatas.first { AXWindowResolver.windowID(for: $0) == v.windowID }
    }

    private static func texto(_ eleccion: Eleccion) -> String {
        if case let .fallo(texto) = eleccion { return texto }
        return ""
    }

    private static func mover(_ v: Elegida, _ accion: WindowLayoutAction, en pantalla: CGRect? = nil) -> CGRect? {
        WindowLayoutService.shared.placeForAssistant(accion, windowID: v.windowID, ownerPID: v.propietario,
                                                     visibleFrame: pantalla)
    }

    static func elegir(_ pedida: VentanaPedida) -> Eleccion {
        let propio = ProcessInfo.processInfo.processIdentifier
        let regulares = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != propio
        }
        let nombre: String
        let pids: [pid_t]
        switch pedida {
        case .delante:
            // Mientras Alex habla, delante sigue su app; si fuese Openbar, la última que usó.
            let delante = NSWorkspace.shared.frontmostApplication.map { [$0.processIdentifier] } ?? []
            guard let pid = (delante + WindowUseTracker.shared.apps).first(where: { pid in
                regulares.contains { $0.processIdentifier == pid }
            }), let app = regulares.first(where: { $0.processIdentifier == pid }) else {
                return .fallo(MensajeVentana.sinDelante)
            }
            nombre = app.localizedName ?? "La app de delante"
            pids = [pid]
        case let .app(pedido):
            let abiertas = regulares.map { AppAbierta(pid: $0.processIdentifier, nombre: $0.localizedName ?? "") }
            switch VentanaPorVoz.elegirApp(pedido, entre: abiertas) {
            case .ninguna: return .fallo(MensajeVentana.noEncuentro(pedido))
            case let .ambigua(nombres): return .fallo(MensajeVentana.ambigua(pedido, nombres))
            case let .app(elegido, todos):
                nombre = elegido
                pids = todos
            }
        }
        let ventanas = pids.flatMap { WindowEnumerator.listWindows(for: $0, marksHiddenSpaces: true) }
            .filter { $0.windowID != nil }
        let hechos = ventanas.map {
            HechosVentana(proceso: $0.pid, enPantalla: $0.isOnScreen, minimizada: $0.isMinimized,
                          appOculta: $0.isAppHidden, pantallaCompleta: $0.isFullscreen,
                          otroEscritorio: $0.isOnHiddenSpace)
        }
        let eleccion = VentanaPorVoz.elegirVentana(hechos)
        guard case let .ventana(indice) = eleccion, let id = ventanas[indice].windowID else {
            return .fallo(MensajeVentana.fallo(nombre, eleccion))
        }
        return .ventana(Elegida(nombre: nombre, windowID: id, propietario: ventanas[indice].windowOwnerPID))
    }
}
