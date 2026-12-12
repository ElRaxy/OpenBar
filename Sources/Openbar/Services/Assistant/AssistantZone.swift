// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy
//
// «Mira esto» con zona (B9, auditoría 09-12): la `[zona x y ancho alto]` de la respuesta se recuadra en la pantalla
// que se capturó. El recuadro no se activa nunca: no roba el foco ni cambia de escritorio.

import AppKit
import SwiftUI

/// Dónde cae en la pantalla una zona de la captura.
enum ZonaEnPantalla {
    /// Una captura de pantalla: su tamaño en píxeles y el marco de esa pantalla en puntos globales de AppKit
    /// (origen abajo a la izquierda, el de `NSScreen.frame`).
    struct Captura: Equatable, Sendable {
        let pixeles: CGSize
        let marco: CGRect
    }

    /// Fracciones de 0 a 1 desde la esquina superior izquierda de la captura (lo que pide `MiraEsto`) → rect en puntos
    /// globales. Inválida, fuera de la captura o vacía: nil.
    static func rect(fraccion: CGRect, captura: Captura) -> CGRect? {
        let p = captura.pixeles
        // origin y size, no minX ni width: esos normalizan un ancho negativo y lo darían por bueno.
        return rect(pixeles: CGRect(x: fraccion.origin.x * p.width, y: fraccion.origin.y * p.height,
                                    width: fraccion.size.width * p.width, height: fraccion.size.height * p.height),
                    captura: captura)
    }

    /// Un rect en píxeles de la captura, desde su esquina superior izquierda → rect en puntos globales.
    static func rect(pixeles zona: CGRect, captura: Captura) -> CGRect? {
        let p = captura.pixeles, m = captura.marco
        let numeros = [zona.minX, zona.minY, zona.width, zona.height, p.width, p.height, m.minX, m.minY, m.width, m.height]
        // Holgura de redondeo: 0,7 + 0,3 de la captura puede dar una milésima de píxel de más.
        let holgura: CGFloat = 0.001
        guard numeros.allSatisfy(\.isFinite), p.width > 0, p.height > 0, m.width > 0, m.height > 0,
              zona.size.width > 0, zona.size.height > 0, zona.minX >= -holgura, zona.minY >= -holgura,
              zona.maxX <= p.width + holgura, zona.maxY <= p.height + holgura else { return nil }
        // Píxeles de la captura por punto de pantalla: 2 en Retina a resolución completa, menos si se redujo.
        let escalaX = p.width / m.width
        let escalaY = p.height / m.height
        let alto = zona.height / escalaY
        return CGRect(x: m.minX + zona.minX / escalaX, y: m.maxY - zona.minY / escalaY - alto,
                      width: zona.width / escalaX, height: alto)
    }
}

/// Quien pinta el recuadro; los tests ponen uno de mentira.
@MainActor protocol PintorRecuadro: AnyObject {
    func pintar(_ rect: CGRect)
    func quitar()
}

/// Un solo recuadro a la vez: aparece con la respuesta y se quita a los 6 s, al cerrar la caja o con otro turno.
@MainActor final class RecuadroZona {
    static let shared = RecuadroZona()
    static let vida: TimeInterval = 6
    /// Programa una acción a tantos segundos y devuelve cómo cancelarla.
    typealias Programar = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void

    private let pintor: PintorRecuadro
    private let programar: Programar
    private var cancelarPlazo: (() -> Void)?
    private var ficha = 0
    private(set) var visible: CGRect?

    /// Sin pintor, el panel de verdad (creado aquí: un valor por defecto no corre en el hilo principal).
    init(pintor: PintorRecuadro? = nil, programar: @escaping Programar = RecuadroZona.programarEnCola) {
        self.pintor = pintor ?? PanelRecuadro()
        self.programar = programar
    }

    /// La salida de claude a «mira esto»: con una zona válida dentro de su captura, la recuadra; si no, nada.
    @discardableResult
    func responder(_ salida: String, captura: ZonaEnPantalla.Captura?) -> CGRect? {
        guard let captura, let zona = Senal.leer(salida).zona,
              let rect = ZonaEnPantalla.rect(fraccion: zona, captura: captura) else { return nil }
        mostrar(rect)
        return rect
    }

    func mostrar(_ rect: CGRect) {
        quitar()
        ficha &+= 1
        let esta = ficha
        visible = rect
        pintor.pintar(rect)
        cancelarPlazo = programar(Self.vida) { [weak self] in
            guard let self, self.ficha == esta else { return }
            self.quitar()
        }
    }

    func quitar() {
        cancelarPlazo?()
        cancelarPlazo = nil
        guard visible != nil else { return }
        visible = nil
        pintor.quitar()
    }

    static func programarEnCola(_ segundos: TimeInterval, _ accion: @escaping @MainActor () -> Void) -> () -> Void {
        let trabajo = DispatchWorkItem { MainActor.assumeIsolated { accion() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + segundos, execute: trabajo)
        return { trabajo.cancel() }
    }
}

/// Un panel que no puede ser ni key ni main: el recuadro no le quita el foco a la app de delante.
final class PanelRecuadroZona: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// El recuadro de verdad: un panel transparente sobre la zona, que no recibe clics ni se activa.
@MainActor final class PanelRecuadro: PintorRecuadro {
    /// Sitio alrededor de la zona para el halo.
    static let margen: CGFloat = 14
    static let fundido: TimeInterval = 0.18
    static let comportamiento: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle,
                                                              .fullScreenAuxiliary]
    private let reducirMovimiento: () -> Bool
    private(set) lazy var panel: PanelRecuadroZona = Self.crearPanel()

    init(reducirMovimiento: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.reducirMovimiento = reducirMovimiento
    }

    static func crearPanel() -> PanelRecuadroZona {
        let panel = PanelRecuadroZona(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10),
                                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.level = .statusBar
        panel.collectionBehavior = comportamiento
        panel.contentView = NSHostingView(rootView: RecuadroZonaVista())
        return panel
    }

    func pintar(_ rect: CGRect) {
        panel.setFrame(rect.insetBy(dx: -Self.margen, dy: -Self.margen), display: true)
        // orderFront sobre un panel que no se activa: se ve sin traer Openbar al frente.
        guard !reducirMovimiento() else {
            panel.alphaValue = 1
            panel.orderFront(nil)
            return
        }
        panel.alphaValue = 0
        panel.orderFront(nil)
        NSAnimationContext.runAnimationGroup { contexto in
            contexto.duration = Self.fundido
            panel.animator().alphaValue = 1
        }
    }

    func quitar() {
        panel.orderOut(nil)
    }
}

/// Borde redondeado de 3 pt con el acento de la isla (oscura, así que el de fondo oscuro) y un halo suave; sin relleno.
struct RecuadroZonaVista: View {
    static let borde: CGFloat = 3
    static let radio: CGFloat = 8
    static let acento = Color(nsColor: BrandPalette.accentDark)

    var body: some View {
        RoundedRectangle(cornerRadius: Self.radio, style: .continuous)
            .strokeBorder(Self.acento, lineWidth: Self.borde)
            .shadow(color: Self.acento.opacity(0.7), radius: 6)
            // Un contorno oscuro finísimo: el acento casi blanco se perdería sobre una página blanca.
            .shadow(color: .black.opacity(0.35), radius: 1)
            .padding(PanelRecuadro.margen)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
