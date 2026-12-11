// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import AppKit
import SwiftUI

/// La caja del asistente de voz bajo la cámara (fork VanguardIA, port de la de muster): fase, lo oído y la respuesta.
struct NotchAssistantBoxView: View {
    let caja: CajaAsistente
    @ObservedObject var nivel: NivelVozEnVivo
    let cerrar: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: CajaAsistenteLayout.espacio) {
            HStack(spacing: 8) {
                if caja.fase == .escuchando {
                    OndasAsistente(niveles: nivel.niveles, reduceMotion: reduceMotion)
                } else {
                    SymbolImage(caja.simbolo)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tinte)
                        .symbolEffect(.pulse, options: .repeating, isActive: caja.trabajando && !reduceMotion)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                }
                Text(verbatim: caja.rotulo)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button {
                    cerrar()
                } label: {
                    SymbolImage("xmark")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: CajaAsistenteLayout.cerrar, height: CajaAsistenteLayout.cerrar)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Cerrar")
                .accessibilityLabel("Cerrar el asistente")
            }
            .frame(height: CajaAsistenteLayout.cabecera)
            ForEach(CajaAsistenteLayout.bloques(caja)) { bloque in
                let opacidad: Double = switch bloque.tipo {
                case .dicho: 1
                case .pista: 0.55
                case .texto: 0.85
                }
                Text(verbatim: bloque.texto)
                    .font(Font(bloque.fuente as CTFont))
                    .foregroundStyle(.white.opacity(opacidad))
                    .lineLimit(bloque.lineas)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .onAppear {
            AccessibilityNotification.Announcement(caja.anuncio).post()
        }
        .onChange(of: caja.anuncio) { _, anuncio in
            AccessibilityNotification.Announcement(anuncio).post()
        }
    }

    private var tinte: Color {
        switch caja.fase {
        case .hecho: Color(nsColor: .systemGreen)
        case .error: .orange
        default: .white
        }
    }
}

private struct OndasAsistente: View {
    let niveles: [Float]
    let reduceMotion: Bool

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<NivelVoz.barras, id: \.self) { indice in
                let nivel = indice < niveles.count ? niveles[indice] : 0
                Capsule()
                    .frame(width: 2.5, height: reduceMotion ? 6 : 3 + 15 * CGFloat(nivel))
            }
        }
        .frame(height: 18)
        .foregroundStyle(.white)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: niveles)
        .accessibilityHidden(true)
    }
}
