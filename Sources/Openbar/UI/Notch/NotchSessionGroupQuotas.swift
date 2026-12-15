// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import SwiftUI

/// Las cuotas de un agente en la cabecera de su grupo (VanguardIA fork): aros de 5 h y semana con el % que queda, y
/// los reinicios guardados de Codex. Cuándo se renuevan va en el tooltip (12-12: la cabecera se veía amontonada).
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
                aro(ventana, etiqueta: "5 h")
            }
            if let ventana = quota.weekly {
                aro(ventana, etiqueta: "sem.")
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

    private func aro(_ ventana: AgentLimitWindow, etiqueta: String) -> some View {
        HStack(spacing: 5) {
            Text(verbatim: etiqueta)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
            NotchAgentRing(value: ventana.remainingFraction,
                           tint: agentLimitTint(quota.provider, usedFraction: ventana.usedFraction), lineWidth: 2.2,
                           mark: AgentLimitSupport.pace(for: ventana, now: now).map { 1 - $0.elapsed })
                .frame(width: 13, height: 13)
            ZStack(alignment: .leading) {
                Text(verbatim: AgentFormat.percent(1, locale: locale)).hidden()
                Text(verbatim: AgentFormat.percent(ventana.remainingFraction, locale: locale))
            }
            .font(.system(size: 10.5, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(NotchSessionLimitsSupport.seAcaba(ventana, now: now) == nil ? Color.white.opacity(0.9) : Self.ambar)
        }
        .fixedSize()
    }

    static let ambar = Color(red: 1.0, green: 0.78, blue: 0.28)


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
        if let ritmo = NotchSessionLimitsSupport.textoRitmo(ventana, now: now, locale: locale) {
            texto += ", " + ritmo
        }
        if let fecha = AgentLimitSupport.displayedReset(ventana, now: now) {
            texto += ", se renueva \(NotchSessionLimitsSupport.resetText(fecha, now: now, locale: locale))"
        }
        return texto
    }

    private static func textoReinicios(_ reinicios: Int) -> String {
        reinicios == 1 ? "1 reinicio" : "\(reinicios) reinicios"
    }
}
