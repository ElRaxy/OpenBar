// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import SwiftUI

struct NotchMapaCardView: View {
    let tarjeta: MapaTarjeta
    let abrirOrquestador: (String) -> Void
    let abrirMapa: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            cabecera
            bloqueOrquestador
            ForEach(tarjeta.delegadas) { delegada in
                HStack(spacing: 6) {
                    Text("↳")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.4))
                        .fixedSize()
                    Text(verbatim: delegada.nombre)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                    Text(verbatim: delegada.agente)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background {
                            Capsule()
                                .fill(.white.opacity(0.08))
                        }
                        .fixedSize()
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
            if let lineaDelegadas = tarjeta.lineaDelegadas {
                Button {
                    abrirMapa("arbol")
                } label: {
                    HStack(spacing: 6) {
                        Text("↳")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.4))
                            .fixedSize()
                        Text(verbatim: lineaDelegadas)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 6)
                        SymbolImage("chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Abre el Árbol del Mapa")
            }
            if let lineaOks = tarjeta.lineaOks {
                Button {
                    abrirMapa("bandeja")
                } label: {
                    HStack(spacing: 6) {
                        SymbolImage("checkmark.seal")
                            .font(.system(size: 11))
                            .foregroundStyle(Color(nsColor: .systemOrange))
                        Text(verbatim: lineaOks)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 6)
                        SymbolImage("chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Abre la Bandeja del Mapa")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.white.opacity(0.07))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(MapaTarjeta.titulo)
    }

    private var cabecera: some View {
        HStack(spacing: 6) {
            SymbolImage("point.3.connected.trianglepath.dotted")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
            Text(verbatim: MapaTarjeta.titulo)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            Button {
                abrirMapa("arbol")
            } label: {
                HStack(spacing: 6) {
                    Text("Abrir el Mapa")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    SymbolImage("chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Abrir el Mapa de agentes")
        }
    }

    @ViewBuilder
    private var bloqueOrquestador: some View {
        if let orquestador = tarjeta.orquestador {
            Button {
                abrirOrquestador(orquestador.id)
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(colorEstado)
                        .frame(width: 7, height: 7)
                    Text("Orquestador")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                        .fixedSize()
                    Text(verbatim: orquestador.nombre)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if orquestador.enBypass {
                        // Discreto: desde la isla no se arregla, pero no debería pasar (projects/muster/CLAUDE.md).
                        SymbolImage("exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(nsColor: .systemOrange))
                            .fixedSize()
                            .help(MapaTarjeta.avisoBypass)
                    }
                    Spacer(minLength: 6)
                    Text(verbatim: orquestador.estado)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                        .fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(etiquetaOrquestador)
        }
    }

    private var colorEstado: Color {
        guard let orquestador = tarjeta.orquestador else { return .white.opacity(0.35) }
        if orquestador.trabaja {
            return Color(nsColor: .systemBlue)
        }
        if orquestador.espera {
            return Color(nsColor: .systemOrange)
        }
        if orquestador.estado == "ha fallado" {
            return Color(nsColor: .systemRed)
        }
        return .white.opacity(0.35)
    }

    private var etiquetaOrquestador: String {
        guard let orquestador = tarjeta.orquestador else { return "Orquestador" }
        var partes = ["Orquestador", orquestador.nombre, orquestador.estado]
        if orquestador.enBypass {
            partes.append(MapaTarjeta.avisoBypass)
        }
        return partes.joined(separator: ", ")
    }
}
