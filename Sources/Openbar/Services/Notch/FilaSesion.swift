// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// Lo que la fila de una sesión enseña a la vez y lo que deja para el puntero (VanguardIA fork, 12-12): la isla se
/// veía amontonada, con diez piezas por fila. Cada regla quita una pieza que no cambia lo que Alex decide.
enum FilaSesion {
    /// Las herramientas cuyo resumen ya es el comando: delante, su nombre repite lo que el comando dice.
    static let consolas: Set<String> = ["Bash", "PowerShell"]

    /// El nombre que va delante del resumen de una herramienta, o nil si el resumen ya lo dice
    /// («python3 subir.py», no «Bash · python3 subir.py»).
    static func herramienta(_ nombre: String, resumen: String?) -> String? {
        guard let resumen, !resumen.isEmpty else { return nombre }
        return consolas.contains(nombre) ? nil : nombre
    }

    /// Las ramas que no distinguen una sesión de otra.
    static let ramasPorDefecto: Set<String> = ["main", "master"]

    /// La rama se enseña si es de trabajo o si la sesión va en un worktree; «main» a secas no dice nada.
    static func ramaVisible(rama: String?, worktree: String?) -> Bool {
        if worktree != nil { return true }
        guard let rama, !rama.isEmpty else { return false }
        return !ramasPorDefecto.contains(rama)
    }

    /// El aro de contexto solo cuando avisa (75 % o más); por debajo va en el tooltip de la fila.
    static func contextoVisible(_ share: Double?) -> Bool {
        guard let share else { return false }
        return ClaudeContextUse.level(share) != .ok
    }

    /// El tooltip de la fila: lo que salió de ella («Opus · high · Contexto 59 %»).
    static func lectura(modelo: String?, esfuerzo: String?, contexto: String?) -> String {
        [modelo, esfuerzo, contexto].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// El proyecto que el grupo nombra una vez en su cabecera (15-12): el de la mitad o más de sus filas, con dos o
    /// más. Las filas de ese proyecto no repiten su etiqueta; las de otro, sí. Alex trabaja casi todo en VanguardIA y
    /// la etiqueta salía igual en todas las filas.
    static func proyectoComun(_ proyectos: [String]) -> String? {
        guard proyectos.count >= 2 else { return nil }
        var cuenta: [String: Int] = [:]
        for proyecto in proyectos { cuenta[proyecto, default: 0] += 1 }
        // Empate: el primero de la lista, que es el que va más arriba.
        guard let comun = proyectos.max(by: { cuenta[$0]! < cuenta[$1]! || (cuenta[$0]! == cuenta[$1]!
                                                 && proyectos.firstIndex(of: $0)! > proyectos.firstIndex(of: $1)!) }),
              cuenta[comun]! * 2 >= proyectos.count else { return nil }
        return comun
    }

    /// El fondo de la fila en el color de su fase cuando te necesita (15-12): espera, en ámbar; parada por el
    /// límite, en coral más suave. Las demás, sin fondo: así lo que te espera se ve sin leer.
    static func lavado(_ fase: ClaudeSessionPhase) -> Double {
        if fase.isWaiting { return 0.12 }
        return fase == .limited ? 0.07 : 0
    }

    // MARK: Letra (15-12): nada por debajo de 11 pt en la fila y en las cabeceras

    static let nombre: CGFloat = 14
    static let linea: CGFloat = 11.5
    static let marca: CGFloat = 11
    static let reloj: CGFloat = 12
    static let alto: CGFloat = 52

    // MARK: Aire

    /// Entre grupos, entre filas de un grupo y entre la cabecera y su primera fila (pt). Antes 10, 6 y 4, más el
    /// espaciado por defecto del VStack entre el Mapa, los grupos y «Olvidadas», que no era el mismo.
    static let entreGrupos: CGFloat = 16
    static let entreFilas: CGFloat = 8
    static let bajoCabecera: CGFloat = 6
}
