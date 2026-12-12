// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import AppKit
import ApplicationServices
import CoreWLAN
import EventKit

/// El lado con efectos de las órdenes delicadas (12-12). Solo se llega aquí tras el Sí de Alex en la isla
/// (`DelicadasConConfirmacion.responder` → `.actuar`). El servicio lo llama desde el hilo principal.
final class EfectosDelicadosDelMac: EfectosDelicados {
    private let almacen = EKEventStore()

    func appsAbiertas() -> [AppAbierta] {
        let propio = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != propio
        }.map { AppAbierta(pid: $0.processIdentifier, nombre: $0.localizedName ?? "") }
    }

    /// `terminate()`, nunca forzado: la app pregunta por lo que no esté guardado.
    func cerrarApp(pids: [Int32]) -> Bool {
        let apps = pids.compactMap { NSRunningApplication(processIdentifier: $0) }.filter { !$0.isTerminated }
        return !apps.isEmpty && apps.map { $0.terminate() }.contains(true)
    }

    func ventana(_ pedida: VentanaPedida) -> VentanaDelicada {
        MainActor.assumeIsolated {
            guard AXIsProcessTrusted() else { return .fallo(MensajeVentana.sinPermiso) }
            switch ColocadorVentanas.elegir(pedida) {
            case let .fallo(texto): return .fallo(texto)
            case let .ventana(v): return .ventana(nombre: v.nombre, id: v.windowID, pid: v.propietario)
            }
        }
    }

    /// El botón de cerrar de la ventana, por AX y sin traerla delante.
    func cerrarVentana(id: UInt32, pid: Int32) -> Bool {
        MainActor.assumeIsolated {
            let elegida = ColocadorVentanas.Elegida(nombre: "", windowID: id, propietario: pid)
            guard let ventana = ColocadorVentanas.ventanaAX(elegida) else { return false }
            var boton: CFTypeRef?
            guard AXUIElementCopyAttributeValue(ventana, kAXCloseButtonAttribute as CFString, &boton) == .success,
                  let boton, CFGetTypeID(boton) == AXUIElementGetTypeID() else { return false }
            return AXUIElementPerformAction(boton as! AXUIElement, kAXPressAction as CFString) == .success
        }
    }

    func appInstalada(_ app: AppMusica) -> Bool {
        let id = app == .spotify ? "com.spotify.client" : "com.apple.Music"
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
    }

    func abrir(url: String) -> Bool {
        guard let direccion = URL(string: url), NSWorkspace.shared.urlForApplication(toOpen: direccion) != nil else { return false }
        let configuracion = NSWorkspace.OpenConfiguration()
        configuracion.activates = false
        NSWorkspace.shared.open(direccion, configuration: configuracion)
        return true
    }

    func wifiEncendido() -> Bool? { CWWiFiClient.shared().interface()?.powerOn() }

    func fijarWifi(_ encendido: Bool) -> Bool {
        guard let interfaz = CWWiFiClient.shared().interface() else { return false }
        do { try interfaz.setPower(encendido) } catch { return false }
        return interfaz.powerOn() == encendido
    }

    /// Sin herramientas de terceros no hay una vía pública para el bluetooth: solo `blueutil`, si Alex lo tiene.
    private var blueutil: String? {
        ["/opt/homebrew/bin/blueutil", "/usr/local/bin/blueutil"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func bluetoothDisponible() -> Bool { blueutil != nil }

    func fijarBluetooth(_ encendido: Bool) -> Bool {
        guard let blueutil else { return false }
        let proceso = Process()
        proceso.executableURL = URL(fileURLWithPath: blueutil)
        proceso.arguments = ["--power", encendido ? "1" : "0"]
        proceso.standardOutput = FileHandle.nullDevice
        proceso.standardError = FileHandle.nullDevice
        let hecho = DispatchSemaphore(value: 0)
        proceso.terminationHandler = { _ in hecho.signal() }
        do { try proceso.run() } catch { return false }
        guard hecho.wait(timeout: .now() + 3) == .success else {
            proceso.terminate()
            return false
        }
        return proceso.terminationStatus == 0
    }

    func permisoRecordatorios() -> PermisoRecordatorios {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess, .writeOnly: .concedido
        case .notDetermined: .sinPreguntar
        default: .denegado
        }
    }

    /// La primera vez pide el permiso (el aviso del sistema); con fecha, el recordatorio lleva aviso a esa hora.
    func crearRecordatorio(titulo: String, fecha: Date?) async -> String? {
        if permisoRecordatorios() == .sinPreguntar {
            let concedido = (try? await almacen.requestFullAccessToReminders()) ?? false
            guard concedido else { return MensajeDelicada.sinRecordatorios }
        }
        guard permisoRecordatorios() == .concedido, let lista = almacen.defaultCalendarForNewReminders() else {
            return MensajeDelicada.sinRecordatorios
        }
        let recordatorio = EKReminder(eventStore: almacen)
        recordatorio.title = titulo
        recordatorio.calendar = lista
        if let fecha {
            recordatorio.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fecha)
            recordatorio.addAlarm(EKAlarm(absoluteDate: fecha))
        }
        do { try almacen.save(recordatorio, commit: true) } catch { return "No he podido crear el recordatorio" }
        return nil
    }

    func ultimaDescarga() -> String? { FicherosPorVoz.ultimaDescarga(disco: DiscoDelMac()) }

    /// Abre el selector de AirDrop del sistema con el fichero; Alex elige a quién.
    func airdrop(_ ruta: String) -> Bool {
        let url = URL(fileURLWithPath: ruta)
        guard let servicio = NSSharingService(named: .sendViaAirDrop), servicio.canPerform(withItems: [url]) else { return false }
        servicio.perform(withItems: [url])
        return true
    }
}
