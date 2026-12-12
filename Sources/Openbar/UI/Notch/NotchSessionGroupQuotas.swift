// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import SwiftUI

/// Las cuotas de un agente en la cabecera de su grupo (VanguardIA fork): aros de 5 h y semana con el % que queda y
/// cuándo se renuevan, y los reinicios guardados de Codex.
struct NotchSessionGroupQuotas: View {
    let quota: NotchSessionLimitsSupport.GroupQuota
    let now: Date
    @Environment(\.locale) private var locale

    var body: some View {
        // Los reinicios delante y cada dato en su hueco fijo: los aros de Claude y Codex caen en la misma columna.
        HStack(spacing: 10) {
            if let reinicios = quota.resets {
                capsulaReinicios(reinicios)
            }
            if let ventana = quota.session {
                aro(ventana, etiqueta: "5 h", hueco: "00:00")
            }
            if let ventana = quota.weekly {
                aro(ventana, etiqueta: "sem.", hueco: "mié, 10:00")
            }
        }
        .fixedSize()
        .help(Self.lectura(quota, now: now, locale: locale))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.lectura(quota, now: now, locale: locale))
    }

    /// Para VoiceOver y el `detail` de la cabecera: «5 h: 62 % libre, se renueva a las 19:40; semana: 29 % libre,
    /// se renueva mar 9:00; 2 reinicios».
    static func lectura(_ quota: NotchSessionLimitsSupport.GroupQuota, now: Date, locale: Locale) -> String {
        var partes: [String] = []
        if let ventana = quota.session {
            partes.append(lecturaVentana(ventana, etiqueta: "5 h", now: now, locale: locale))
        }
        if let ventana = quota.weekly {
            partes.append(lecturaVentana(ventana, etiqueta: "semana", now: now, locale: locale))
        }
        if let reinicios = quota.resets {
            partes.append(textoReinicios(reinicios))
        }
        return partes.joined(separator: "; ")
    }

    /// `hueco`: el texto más ancho que suele tener la hora de reinicio; reserva su ancho.
    private func aro(_ ventana: AgentLimitWindow, etiqueta: String, hueco: String) -> some View {
        HStack(spacing: 5) {
            Text(verbatim: etiqueta)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
            NotchAgentRing(value: ventana.remainingFraction,
                           tint: agentLimitTint(quota.provider, usedFraction: ventana.usedFraction), lineWidth: 2.2)
                .frame(width: 13, height: 13)
            ZStack(alignment: .leading) {
                Text(verbatim: AgentFormat.percent(1, locale: locale)).hidden()
                Text(verbatim: AgentFormat.percent(ventana.remainingFraction, locale: locale))
            }
            .font(.system(size: 10.5, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.9))
            HStack(spacing: 2) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 8, weight: .semibold))
                ZStack(alignment: .leading) {
                    Text(verbatim: hueco).hidden()
                    if let fecha = AgentLimitSupport.displayedReset(ventana, now: now) {
                        Text(verbatim: NotchSessionLimitsSupport.resetText(fecha, now: now, locale: locale))
                    }
                }
                .monospacedDigit()
            }
            .font(.system(size: 10))
            .foregroundStyle(.white.opacity(0.55))
            .opacity(AgentLimitSupport.displayedReset(ventana, now: now) == nil ? 0 : 1)
        }
        .fixedSize()
    }

    private func capsulaReinicios(_ reinicios: Int) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 8, weight: .bold))
            Text(verbatim: Self.textoReinicios(reinicios))
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(AgentProvider.codex.tint.opacity(0.95))
        .lineLimit(1)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(AgentProvider.codex.tint.opacity(0.16), in: Capsule(style: .continuous))
        .fixedSize()
    }

    private static func lecturaVentana(_ ventana: AgentLimitWindow, etiqueta: String,
                                       now: Date, locale: Locale) -> String {
        var texto = "\(etiqueta): \(AgentFormat.percent(ventana.remainingFraction, locale: locale)) libre"
        if let fecha = AgentLimitSupport.displayedReset(ventana, now: now) {
            texto += ", se renueva \(NotchSessionLimitsSupport.resetText(fecha, now: now, locale: locale))"
        }
        return texto
    }

    private static func textoReinicios(_ reinicios: Int) -> String {
        reinicios == 1 ? "1 reinicio" : "\(reinicios) reinicios"
    }
}
