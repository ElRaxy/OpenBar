// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import SwiftUI

/// El Mapa de agentes como un grupo más de la lista de Sesiones (VanguardIA fork): el orquestador con su fila de
/// sesión, sus delegadas en el raíl de equipos y, en la cabecera, el bypass, los OK y el botón del Mapa.
struct NotchMapaGroupView: View {
    let tarjeta: MapaTarjeta
    let sesion: ClaudeSession?
    var nombre: String? = nil
    var cuenta: String? = nil
    var quickDecisions = true
    let collapsed: Bool
    let now: Date
    let text: NotchClaudeSessionStrings
    let toggle: () -> Void
    let abrirSesion: (String) -> Void
    let abrirMapa: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lider = resolverLider()
        let grupo = tarjeta.grupo(lider)
        let abrir = {
            if sesion != nil {
                abrirSesion(lider.id)
            } else {
                abrirMapa("arbol")
            }
        }

        VStack(spacing: FilaSesion.bajoCabecera) {
            NotchSessionGroupHeader(
                group: grupo, collapsed: collapsed, text: text,
                symbol: "point.3.connected.trianglepath.dotted",
                symbolTint: NotchClaudeProjectTag.palette[3], count: tarjeta.cuenta,
                detail: detalle, extraFaces: tarjeta.delegadasMas, toggle: toggle,
                inline: {
                    if tarjeta.orquestador?.enBypass == true {
                        HStack(spacing: 3) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 8.5))
                            Text(verbatim: MapaTarjeta.avisoBypassCorto)
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundStyle(Color(nsColor: .systemOrange))
                        .lineLimit(1)
                        .fixedSize()
                        .help(MapaTarjeta.avisoBypass)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(MapaTarjeta.avisoBypass)
                    }
                },
                accessory: { EmptyView() },
                actions: { acciones })

            if !collapsed {
                VStack(alignment: .leading, spacing: 0) {
                    if tarjeta.orquestador != nil {
                        let fila = NotchClaudeSessionRow(
                            session: tarjeta.filaDelOrquestador(lider), name: nombre ?? lider.name, now: now, text: text,
                            account: cuenta, inProject: sesion == nil,
                            quickDecisions: quickDecisions, open: abrir)
                        if sesion != nil {
                            fila.contextMenu {
                                NotchSessionQuietMenuItems(session: lider, text: text)
                            }
                        } else {
                            fila
                        }
                    }
                    NotchTeamRows(session: MapaTarjeta.conDelegadas(lider, tarjeta), text: text, open: abrir,
                                  rail: tarjeta.orquestador != nil)
                    if let lineaMas = tarjeta.lineaMas {
                        Button {
                            abrirMapa("arbol")
                        } label: {
                            HStack(spacing: 4) {
                                Text(verbatim: lineaMas)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.6))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.5))
                                    .accessibilityHidden(true)
                                Spacer()
                            }
                            .padding(.leading, 39)
                            .frame(height: 24)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(lineaMas)
                        .accessibilityHint("Abre el Árbol del Mapa")
                    }
                }
                .transition(reduceMotion ? .opacity
                            : .asymmetric(insertion: .opacity.combined(with: .move(edge: .top)), removal: .opacity))
            }
        }
        .clipped()
    }

    private var acciones: some View {
        HStack(spacing: 8) {
            if tarjeta.oks > 0 {
                Button {
                    abrirMapa("bandeja")
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(verbatim: "\(tarjeta.oks) OK")
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(ClaudeSessionPhase.waitingPermission.tint)
                    .padding(.horizontal, 6)
                    .frame(height: 16)
                    .background(ClaudeSessionPhase.waitingPermission.tint.opacity(0.16), in: Capsule())
                    .fixedSize()
                    // La cápsula se ve de 16 pt; se pulsa en 24.
                    .frame(height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tarjeta.lineaOks ?? "")
                .accessibilityLabel(tarjeta.lineaOks ?? "")
            }
            Button {
                abrirMapa("arbol")
            } label: {
                HStack(spacing: 4) {
                    Text(verbatim: "Abrir el Mapa")
                        .font(.system(size: 11, weight: .medium))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.white.opacity(0.7))
                .frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Abrir el Mapa de agentes")
        }
        .fixedSize()
    }

    private var detalle: String? {
        let partes = [tarjeta.orquestador?.enBypass == true ? MapaTarjeta.avisoBypass : nil,
                      tarjeta.lineaOks].compactMap { $0 }
        return partes.isEmpty ? nil : partes.joined(separator: ", ")
    }

    private func resolverLider() -> ClaudeSession {
        if let sesion { return sesion }
        if let orquestador = tarjeta.orquestador {
            return MapaTarjeta.filaRespaldo(orquestador, ahora: now)
        }
        // Sin orquestador, esta sesión solo da una identidad estable al raíl y a las caras del grupo plegado.
        return ClaudeSession(id: MapaTarjeta.claveGrupo, pid: 0, cwd: "", project: MapaTarjeta.titulo,
                             name: MapaTarjeta.titulo, host: .unknown, phase: .idle, phaseSince: now,
                             timeline: [], subagents: [], tokens: AgentTokens(), cost: 0, hooked: false)
    }
}
