// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// B4: cuántas vistas vigilan el Mapa y qué bucle las sirve. Arranca con la primera vista; la última que se va lo
/// para. Un bucle que acaba tarde no pisa al siguiente.
struct VistasDelMapa: Equatable {
    private(set) var vistas = 0
    /// La marca del bucle en marcha, o nil si no hay ninguno.
    private(set) var bucle: UInt?
    private var generacion: UInt = 0

    /// Entra una vista: la marca de un bucle nuevo si hay que arrancarlo, o nil si ya hay uno.
    mutating func entrar() -> UInt? {
        vistas += 1
        guard bucle == nil else { return nil }
        generacion &+= 1
        bucle = generacion
        return generacion
    }

    /// Sale una vista: true si era la última con un bucle en marcha, que hay que parar.
    mutating func salir() -> Bool {
        vistas = max(0, vistas - 1)
        guard vistas == 0, bucle != nil else { return false }
        bucle = nil
        return true
    }

    /// El bucle `marca` acabó por su cuenta: true si sigue siendo el vigente y hay que limpiar.
    mutating func acabo(_ marca: UInt) -> Bool {
        guard bucle == marca else { return false }
        bucle = nil
        return true
    }
}

/// Un solo bucle para varias vistas (la lista en la isla y en el panel): lo arranca la primera que llama a `vigilar`
/// y solo la última que se va lo cancela y llama a `alParar`. Si `cuerpo` acaba solo, también se llama a `alParar`
/// y las vistas vuelven.
@MainActor
final class BucleCompartido {
    private let espera: Duration
    private let cuerpo: @MainActor () async -> Void
    private let alParar: @MainActor () -> Void
    private var vistas = VistasDelMapa()
    private var tarea: Task<Void, Never>?

    init(espera: Duration, cuerpo: @escaping @MainActor () async -> Void, alParar: @escaping @MainActor () -> Void) {
        self.espera = espera
        self.cuerpo = cuerpo
        self.alParar = alParar
    }

    var enMarcha: Bool { vistas.bucle != nil }

    /// Vuelve cuando se cancela la tarea que llama o cuando el bucle acaba solo.
    func vigilar() async {
        if let marca = vistas.entrar() { arrancar(marca) }
        defer {
            if vistas.salir() { parar() }
        }
        while !Task.isCancelled && enMarcha {
            do {
                try await Task.sleep(for: espera)
            } catch {
                break
            }
        }
    }

    private func arrancar(_ marca: UInt) {
        tarea = Task { [weak self] in
            await self?.cuerpo()
            guard let self, self.vistas.acabo(marca) else { return }
            self.parar()
        }
    }

    private func parar() {
        tarea?.cancel()
        tarea = nil
        alParar()
    }
}
