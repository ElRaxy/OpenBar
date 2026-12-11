// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// Lee el Mapa mientras la lista de Sesiones está a la vista y publica la tarjeta. Sin Mapa, sin token o con la
/// preferencia apagada no hay tarjeta, y nada más se ve.
@MainActor
final class MapaService: ObservableObject {
    static let shared = MapaService()
    @Published private(set) var tarjeta: MapaTarjeta?
    static let intervalo: Duration = .seconds(3)

    private let sesion: URLSession
    private var conexion = MapaConexion()

    private init() {
        let ajustes = URLSessionConfiguration.ephemeral
        ajustes.connectionProxyDictionary = [:]
        ajustes.httpCookieStorage = nil
        ajustes.httpShouldSetCookies = false
        ajustes.urlCache = nil
        ajustes.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        ajustes.waitsForConnectivity = false
        sesion = URLSession(configuration: ajustes)
    }

    /// La llama un `.task` de SwiftUI: vuelve cuando la tarea se cancela (la lista se cierra) o la preferencia
    /// `DefaultsKey.notchMapaAgentes` está apagada; al volver deja `tarjeta = nil` y una `MapaConexion()` nueva.
    /// Bucle: lectura → `tarjeta = MapaTarjeta.componer(conexion.registrar(lectura))` → `Task.sleep(for: intervalo)`.
    func vigilar() async {
        defer {
            tarjeta = nil
            conexion = MapaConexion()
        }

        while !Task.isCancelled && UserDefaults.standard.bool(forKey: DefaultsKey.notchMapaAgentes) {
            let lectura = await leer()
            guard !Task.isCancelled else { break }
            let nueva = MapaTarjeta.componer(conexion.registrar(lectura))
            if nueva != tarjeta {
                tarjeta = nueva
            }
            do {
                try await Task.sleep(for: Self.intervalo)
            } catch {
                break
            }
        }
    }

    /// POST /api/abrir-mapa con la vista dada (el Mapa lo abre en cmux). Sin token o con vista desconocida no hace
    /// nada. El resultado no se enseña: es un clic de Alex y el Mapa ya responde por sí mismo.
    func abrirMapa(vista: String) {
        guard let token = MapaPeticion.leerToken(MapaPeticion.rutaToken),
              let peticion = MapaPeticion.abrir(vista: vista, token: token) else { return }
        let sesion = self.sesion
        Task {
            _ = try? await sesion.data(for: peticion)
        }
    }

    private func leer() async -> MapaLectura {
        guard let token = MapaPeticion.leerToken(MapaPeticion.rutaToken) else { return .sinToken }
        do {
            let (datos, respuesta) = try await sesion.data(for: MapaPeticion.estado(token: token))
            let codigo = (respuesta as? HTTPURLResponse)?.statusCode
            return MapaLectura.de(hayToken: true, codigo: codigo, cuerpo: datos)
        } catch {
            return .sinRespuesta
        }
    }
}
