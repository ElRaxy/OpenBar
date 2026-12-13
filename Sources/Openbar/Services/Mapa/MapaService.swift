// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// Lee el Mapa mientras la lista de Sesiones está a la vista y publica la tarjeta. Sin Mapa, sin token o con la
/// preferencia apagada no hay tarjeta, y nada más se ve.
@MainActor
final class MapaService: ObservableObject {
    static let shared = MapaService()
    @Published private(set) var tarjeta: MapaTarjeta?
    /// El pliegue del grupo en Sesiones: vive con la app, para que cerrar y abrir la isla a mitad de una espera no
    /// deshaga lo que Alex eligió en ella.
    @Published var pliegue = MapaPliegue()
    static let intervalo: Duration = .seconds(3)

    private let sesion: URLSession
    private var conexion = MapaConexion()
    /// Vive con la app, no con la lista: reabrir la isla no repite avisos de encargos.
    private var avisos = MapaAvisosEncargo()
    /// B4: la isla y el panel pueden vigilar a la vez; un solo bucle para todas las vistas.
    private lazy var vigilancia = BucleCompartido(espera: Self.intervalo,
                                                  cuerpo: { [weak self] in await self?.leerEnBucle() },
                                                  alParar: { [weak self] in
                                                      self?.tarjeta = nil
                                                      self?.conexion = MapaConexion()
                                                  })
    private var vigilando: Bool { vigilancia.enMarcha }
    private var siguiendo: Task<Void, Never>?
    private var revisando = false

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
    /// `DefaultsKey.notchMapaAgentes` está apagada. Varias vistas comparten un solo bucle (`BucleCompartido`, B4):
    /// solo la última que se va lo para y deja `tarjeta = nil` y una `MapaConexion()` nueva.
    func vigilar() async {
        await vigilancia.vigilar()
    }

    /// Bucle: lectura → `tarjeta = MapaTarjeta.componer(conexion.registrar(lectura))` → `Task.sleep(for: intervalo)`.
    private func leerEnBucle() async {
        while !Task.isCancelled && UserDefaults.standard.bool(forKey: DefaultsKey.notchMapaAgentes) {
            let lectura = await leer()
            guard !Task.isCancelled else { break }
            if case let .estado(estado) = lectura { await revisarEncargos(estado) }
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

    /// El encargo por voz: lo crea en el Mapa y, si salió con su ID, sigue su resultado.
    func encargar(_ dicho: String) async -> EncargoVoz {
        let sesion = self.sesion
        let envio = EncargoAlOrquestador { await RespuestaMapa.pedir($0, con: sesion) }
        let resultado = await envio.enviar(dicho, token: MapaPeticion.leerToken(MapaPeticion.rutaToken))
        if let id = resultado.seguir {
            avisos.seguir(id, ahora: Date())
            seguirEncargos()
        }
        return resultado
    }

    /// Con la lista cerrada, el Mapa se lee a la cadencia de `vigilar` solo mientras queda un encargo por voz abierto.
    private func seguirEncargos() {
        guard siguiendo == nil else { return }
        siguiendo = Task { [weak self] in
            while let servicio = self, servicio.avisos.sigue(ahora: Date()), !Task.isCancelled {
                if !servicio.vigilando, case let .estado(estado) = await servicio.leer() { await servicio.revisarEncargos(estado) }
                do { try await Task.sleep(for: Self.intervalo) } catch { break }
            }
            self?.siguiendo = nil
        }
    }

    /// Uno por lectura: dos seguidos se taparían. Si la isla no lo enseña ahora, sale en la próxima. Un seguido que
    /// ya no está entre los 20 últimos se pide por id, una vez por ciclo; `revisando` evita que los dos bucles lo
    /// pidan a la vez mientras se espera la respuesta.
    private func revisarEncargos(_ estado: MapaEstado) async {
        guard !revisando else { return }
        revisando = true
        defer { revisando = false }
        var encargos = estado.encargos
        let fuera = avisos.fuera(de: encargos)
        if !fuera.isEmpty, let token = MapaPeticion.leerToken(MapaPeticion.rutaToken) {
            let sesion = self.sesion
            let completo = await ConsultaEncargos { await RespuestaMapa.pedir($0, con: sesion) }
                .completar(encargos, fuera: fuera, token: token)
            encargos = completo.encargos
            completo.olvidar.forEach { avisos.olvidar($0) }
        }
        guard let encargo = avisos.revisar(encargos, ahora: Date()) else { return }
        let aviso = MapaAvisosEncargo.aviso(encargo)
        guard NotchService.shared.show(NotchNotice(event: .sessions, title: aviso.titulo, detail: aviso.detalle,
                                                   symbol: NotchClaudeSessionsSupport.symbol(.finished))) else { return }
        avisos.avisado(encargo.id)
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
