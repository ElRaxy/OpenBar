// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy
//
// Los monitores de ⌥ derecha (AtajoOpcionDerecha), traídos tal cual de muster.

import AppKit
import ApplicationServices

/// Los monitores locales conservan el evento para que ⌥ siga sirviendo al escribir en la propia app.
@MainActor
final class AtajoOpcionDerecha {
    static let shared = AtajoOpcionDerecha()
    var accion: (Bool) -> Void = { _ in }
    /// Al pulsar ⌥ derecha, antes de los 0,3 s: el micro puede ir arrancando para no comerse la primera palabra.
    var alPulsar: () -> Void = {}
    /// La pulsación no llegó a dictado (soltada antes de tiempo o con otra tecla): lo arrancado se tira.
    var alAnular: () -> Void = {}

    private var gesto = GestoOpcionDerecha()
    private var instalado = false
    private var generacion: UInt = 0
    private var modificadoresGlobal: Any?
    private var modificadoresLocal: Any?
    private var teclasGlobal: Any?
    private var teclasLocal: Any?

    func instalar() {
        guard !instalado else { return }
        instalado = true
        modificadoresGlobal = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] evento in
            MainActor.assumeIsolated { self?.cambioModificadores(evento) }
        }
        modificadoresLocal = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] evento in
            MainActor.assumeIsolated { self?.cambioModificadores(evento) }
            return evento
        }
        DiagnosticsLog.info("assistant", "atajo ⌥ derecha: vigilando (Accesibilidad \(AXIsProcessTrusted() ? "sí" : "no"))")
    }

    func quitar() {
        let salida = gesto.cambioModificadores(opcionDerecha: false, otros: false, ahora: Date())
        aplicar(salida)
        generacion &+= 1
        quitarMonitoresDeTeclas()
        if let modificadoresGlobal { NSEvent.removeMonitor(modificadoresGlobal) }
        if let modificadoresLocal { NSEvent.removeMonitor(modificadoresLocal) }
        modificadoresGlobal = nil
        modificadoresLocal = nil
        instalado = false
        gesto = GestoOpcionDerecha()
    }

    private func cambioModificadores(_ evento: NSEvent) {
        let raw = evento.modifierFlags.rawValue
        let opcionDerecha = raw & 0x40 != 0
        guard evento.keyCode == 61 || opcionDerecha else { return }
        let flags = evento.modifierFlags
        let otros = flags.contains(.command) || flags.contains(.control) || flags.contains(.shift)
            || raw & 0x20 != 0
        let salida = gesto.cambioModificadores(opcionDerecha: opcionDerecha, otros: otros, ahora: Date())
        if !opcionDerecha || gesto.anulada {
            generacion &+= 1
            quitarMonitoresDeTeclas()
            if case .nada = salida { alAnular() }
        }
        aplicar(salida)
    }

    private func otraTecla() {
        let estabaAnulada = gesto.anulada
        let salida = gesto.otraTecla()
        if !estabaAnulada && gesto.anulada {
            DiagnosticsLog.info("assistant", "atajo ⌥ derecha: anulado (otra tecla)")
            generacion &+= 1
            quitarMonitoresDeTeclas()
            alAnular()
        }
        aplicar(salida)
    }

    private func aplicar(_ salida: GestoOpcionDerecha.Salida) {
        switch salida {
        case .nada:
            break
        case .armarEspera:
            alPulsar()
            generacion &+= 1
            let actual = generacion
            instalarMonitoresDeTeclas()
            // Una espera de la pulsación anterior no debe activar la siguiente.
            DispatchQueue.main.asyncAfter(deadline: .now() + GestoOpcionDerecha.espera) { [weak self] in
                guard let self, self.generacion == actual else { return }
                let salida = self.gesto.venceEspera(ahora: Date())
                self.aplicar(salida)
            }
        case .empezar:
            quitarMonitoresDeTeclas()
            DiagnosticsLog.info("assistant", "atajo ⌥ derecha: empezar")
            accion(true)
        case .terminar:
            DiagnosticsLog.info("assistant", "atajo ⌥ derecha: terminar")
            accion(false)
        }
    }

    private func instalarMonitoresDeTeclas() {
        guard teclasGlobal == nil, teclasLocal == nil else { return }
        // Solo interesa que hubo una tecla durante la espera, nunca su contenido.
        teclasGlobal = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            MainActor.assumeIsolated { self?.otraTecla() }
        }
        teclasLocal = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] evento in
            MainActor.assumeIsolated { self?.otraTecla() }
            return evento
        }
    }

    private func quitarMonitoresDeTeclas() {
        if let teclasGlobal { NSEvent.removeMonitor(teclasGlobal) }
        if let teclasLocal { NSEvent.removeMonitor(teclasLocal) }
        teclasGlobal = nil
        teclasLocal = nil
    }
}
