// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy
//
// «Mira esto»: una captura de la pantalla del ratón para claude (CapturaPantalla), traída tal cual de muster.

import AppKit
import ScreenCaptureKit

@MainActor final class CapturaPantalla {
    static let shared = CapturaPantalla()
    var avisar: (String) -> Void = { _ in }
    private let permiso: () -> Bool
    /// La imagen y el marco de su pantalla en puntos globales de AppKit (para recuadrar la zona de la respuesta).
    private let capturar: () async throws -> (imagen: CGImage, marco: CGRect)

    init(permiso: @escaping () -> Bool = { CGPreflightScreenCaptureAccess() },
         capturar: @escaping () async throws -> (imagen: CGImage, marco: CGRect) = { try await CapturaPantalla.capturarPantalla() }) {
        self.permiso = permiso
        self.capturar = capturar
    }

    func tomar() async -> (ruta: String, captura: ZonaEnPantalla.Captura)? {
        guard permiso() else {
            avisar("Falta el permiso de Grabación de pantalla")
            return nil
        }
        let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent("muster-captura-" + UUID().uuidString)
        do {
            let (original, marco) = try await capturar()
            let escala = min(1, 1600 / Double(max(original.width, original.height)))
            let ancho = max(1, Int(Double(original.width) * escala))
            let alto = max(1, Int(Double(original.height) * escala))
            guard let contexto = CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
            contexto.interpolationQuality = .high
            contexto.draw(original, in: CGRect(x: 0, y: 0, width: ancho, height: alto))
            guard let imagen = contexto.makeImage(),
                  let jpeg = NSBitmapImageRep(cgImage: imagen).representation(using: .jpeg, properties: [.compressionFactor: 0.7])
            else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let archivo = carpeta.appendingPathComponent("pantalla.jpg")
            try jpeg.write(to: archivo)
            return (archivo.path, ZonaEnPantalla.Captura(pixeles: CGSize(width: ancho, height: alto), marco: marco))
        } catch {
            try? FileManager.default.removeItem(at: carpeta)
            avisar("No se pudo capturar la pantalla")
            return nil
        }
    }

    nonisolated static func borrar(_ imagen: String?) {
        guard let imagen else { return }
        let archivo = URL(fileURLWithPath: imagen)
        try? FileManager.default.removeItem(at: archivo)
        let carpeta = archivo.deletingLastPathComponent()
        if carpeta.lastPathComponent.hasPrefix("muster-captura-"),
           (try? FileManager.default.contentsOfDirectory(atPath: carpeta.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: carpeta)
        }
    }

    private static func capturarPantalla() async throws -> (imagen: CGImage, marco: CGRect) {
        // NSEvent y NSScreen usan coordenadas AppKit; SCDisplay.frame usa otro origen vertical.
        let pantallas = NSScreen.screens.compactMap { pantalla -> (id: UInt32, marco: CGRect)? in
            guard let id = pantalla.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return nil }
            return (id, pantalla.frame)
        }
        guard let id = MiraEsto.pantalla(raton: NSEvent.mouseLocation, pantallas: pantallas),
              let marco = pantallas.first(where: { $0.id == id })?.marco else { throw CocoaError(.fileReadUnknown) }
        let contenido = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let pantalla = contenido.displays.first(where: { $0.displayID == id }) else { throw CocoaError(.fileReadUnknown) }
        let propias = contenido.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filtro = SCContentFilter(display: pantalla, excludingApplications: propias, exceptingWindows: [])
        let configuracion = SCStreamConfiguration()
        let escala = min(1, 1600 / Double(max(pantalla.width, pantalla.height)))
        configuracion.width = max(1, Int(Double(pantalla.width) * escala))
        configuracion.height = max(1, Int(Double(pantalla.height) * escala))
        configuracion.showsCursor = false
        return (try await SCScreenshotManager.captureImage(contentFilter: filtro, configuration: configuracion), marco)
    }
}
