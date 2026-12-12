// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import SwiftUI

/// «Olvidadas (N)» al final de Sesiones (VanguardIA fork): las que llevan más de dos horas esperando tu respuesta,
/// plegadas por defecto y, abiertas, con las filas de siempre atenuadas. `fila` pinta cada una como la lista.
struct NotchOlvidadasGroupView<Fila: View>: View {
    let sesiones: [ClaudeSession]
    let collapsed: Bool
    let text: NotchClaudeSessionStrings
    let toggle: () -> Void
    @ViewBuilder let fila: (ClaudeSession) -> Fila
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: FilaSesion.bajoCabecera) {
            NotchSessionGroupHeader(
                group: SesionesOlvidadas.grupo(sesiones, titulo: text.forgottenGroup), collapsed: collapsed,
                text: text, symbol: "moon.zzz.fill", symbolTint: .white.opacity(0.6), detail: text.forgottenDetail,
                toggle: toggle, inline: { EmptyView() }, accessory: { EmptyView() }, actions: { EmptyView() })
            if !collapsed {
                VStack(spacing: FilaSesion.entreFilas) {
                    ForEach(sesiones) { fila($0) }
                }
                .transition(reduceMotion ? .opacity
                            : .asymmetric(insertion: .opacity.combined(with: .move(edge: .top)), removal: .opacity))
            }
        }
        .clipped()
    }
}
