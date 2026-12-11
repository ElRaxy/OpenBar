// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import AppKit
import CoreServices

/// Los ajustes de verdad, con las piezas que Openbar ya tiene.
final class EfectosDelMac: EfectosSistema {
    func volumen() -> Double? { AppVolumeMixer.systemOutputVolumeNow() }
    func fijarVolumen(_ nivel: Double) -> Bool { AppVolumeMixer.setSystemOutputVolume(nivel) }
    func silenciar(_ silencio: Bool) -> Bool { AppVolumeMixer.setSystemOutputMuted(silencio) }

    private func pantalla() -> BrightnessDisplay? {
        let pantallas = BrightnessService.shared.displays
        return pantallas.first { $0.id == CGMainDisplayID() && $0.isActive && $0.method != nil }
            ?? pantallas.first { $0.isBuiltIn && $0.isActive && $0.method != nil }
    }

    func brillo() -> Double? { pantalla()?.brightness }

    func fijarBrillo(_ nivel: Double) -> Bool {
        guard let pantalla = pantalla() else { return false }
        BrightnessService.shared.setBrightness(nivel, for: pantalla.id, announces: false)
        return true
    }

    func fijarModoOscuro(_ oscuro: Bool) -> Bool { QuickTogglesService.shared.setDarkMode(oscuro) }
    func bloquearPantalla() -> Bool { QuickTogglesService.shared.lockScreenNow() }

    func mantenerDespierto(minutos: Int?) -> Bool {
        let gestor = KeepAwakeManager.shared
        if let minutos {
            if Defaults.allowedDurations.contains(minutos) {
                gestor.activate(minutes: minutos)
            } else {
                gestor.activate(until: Date().addingTimeInterval(TimeInterval(minutos) * 60))
            }
        } else {
            gestor.startLastPick()
        }
        return gestor.isActive
    }
}

/// El disco y el Finder de verdad. Sendable: la búsqueda corre fuera del hilo principal.
struct DiscoDelMac: DiscoFicheros, Sendable {
    var casa: String { FileManager.default.homeDirectoryForCurrentUser.path }

    func nombres(en directorio: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directorio)) ?? []
    }

    func esDirectorio(_ ruta: String) -> Bool {
        var directorio: ObjCBool = false
        return FileManager.default.fileExists(atPath: ruta, isDirectory: &directorio) && directorio.boolValue
    }

    func esPaquete(_ ruta: String) -> Bool {
        (try? URL(fileURLWithPath: ruta).resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
    }

    func fecha(_ ruta: String) -> Date? {
        let valores = try? URL(fileURLWithPath: ruta).resourceValues(
            forKeys: [.addedToDirectoryDateKey, .contentModificationDateKey])
        return valores?.addedToDirectoryDate ?? valores?.contentModificationDate
    }

    func buscar(expresion: String, en ambitos: [String]) -> [String] {
        guard !ambitos.isEmpty,
              let consulta = MDQueryCreate(kCFAllocatorDefault, expresion as CFString, nil, nil)
        else { return [] }
        MDQuerySetMaxCount(consulta, CFIndex(CommandBarFileSearchSupport.candidateLimit))
        MDQuerySetSearchScope(consulta, ambitos as CFArray, 0)
        guard MDQueryExecute(consulta, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        let cantidad = MDQueryGetResultCount(consulta)
        var rutas: [String] = []
        rutas.reserveCapacity(min(cantidad, CommandBarFileSearchSupport.candidateLimit))
        for indice in 0..<cantidad {
            guard let raw = MDQueryGetResultAtIndex(consulta, indice) else { continue }
            let elemento = unsafeBitCast(raw, to: MDItem.self)
            guard let ruta = MDItemCopyAttribute(elemento, kMDItemPath) as? String else { continue }
            rutas.append(ruta)
        }
        return rutas
    }

    func abrir(_ ruta: String) -> Bool {
        let url = URL(fileURLWithPath: ruta)
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return false }
        let configuracion = NSWorkspace.OpenConfiguration()
        configuracion.activates = false
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuracion)
        return true
    }
}
