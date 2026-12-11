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
                    if let de = delegada.de {
                        Text(verbatim: "de " + de)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            // Un nombre largo no se come quién la lanzó: «de» y unas letras siguen a la vista.
                            .frame(minWidth: 96, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
            if let lineaMas = tarjeta.lineaMas {
                Text(verbatim: lineaMas)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, 14)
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
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(colorEstado)
                            .frame(width: 7, height: 7)
                        Text("Orquestador")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(verbatim: orquestador.nombre)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(1))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 6)
                        Text(verbatim: orquestador.estado)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .fixedSize()
                    }
                    if let haciendo = orquestador.haciendo {
                        Text(verbatim: haciendo)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.leading, 13)
                    }
                    if orquestador.enBypass {
                        HStack(spacing: 4) {
                            SymbolImage("exclamationmark.triangle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(Color(nsColor: .systemOrange))
                            Text(verbatim: MapaTarjeta.avisoBypass)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color(nsColor: .systemOrange))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .padding(.leading, 13)
                    }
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
        if let haciendo = orquestador.haciendo {
            partes.append(haciendo)
        }
        if orquestador.enBypass {
            partes.append(MapaTarjeta.avisoBypass)
        }
        return partes.joined(separator: ", ")
    }
}
