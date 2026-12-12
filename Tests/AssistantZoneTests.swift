// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// B9: la `[zona …]` de «mira esto» se recuadra en la pantalla capturada, sin activar nada.
enum AssistantZoneTests {
    static func run(_ suite: TestSuite) {
        suite.run("assistant: zonaConversion") { zonaConversion(suite) }
        suite.run("assistant: zonaInvalida") { zonaInvalida(suite) }
        suite.run("assistant: recuadroCiclo") { recuadroCiclo(suite) }
        suite.run("assistant: recuadroPanel") { recuadroPanel(suite) }
        suite.run("assistant: recuadroCableado") { recuadroCableado(suite) }
        suite.run("assistant: recuadroRender") { recuadroRender(suite) }
    }

    private typealias Captura = ZonaEnPantalla.Captura

    /// Pantalla integrada de 1512 × 982 pt con origen en (0, 0).
    private static let integrada = CGRect(x: 0, y: 0, width: 1512, height: 982)
    /// Segunda pantalla a la derecha, más baja: su origen AppKit tiene y negativa.
    private static let externa = CGRect(x: 1512, y: -200, width: 1920, height: 1080)

    private static func igual(_ a: CGRect?, _ b: CGRect, _ suite: TestSuite, _ nombre: String) {
        guard let a else {
            suite.expect(false, "\(nombre): devuelve nil y se esperaba \(b)")
            return
        }
        let cerca = abs(a.minX - b.minX) < 0.001 && abs(a.minY - b.minY) < 0.001
            && abs(a.width - b.width) < 0.001 && abs(a.height - b.height) < 0.001
        suite.expect(cerca, "\(nombre): \(a) en vez de \(b)")
    }

    private static func zonaConversion(_ suite: TestSuite) {
        let fraccion = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        // 1x: un píxel por punto. y AppKit = alto - (0,2 + 0,4) · alto.
        let esperado = CGRect(x: 151.2, y: 392.8, width: 453.6, height: 392.8)
        igual(ZonaEnPantalla.rect(fraccion: fraccion, captura: Captura(pixeles: CGSize(width: 1512, height: 982), marco: integrada)),
              esperado, suite, "1x: fracciones a puntos con el origen abajo")
        // 2x: la misma zona en una captura Retina a resolución completa cae en los mismos puntos.
        let retina = Captura(pixeles: CGSize(width: 3024, height: 1964), marco: integrada)
        igual(ZonaEnPantalla.rect(fraccion: fraccion, captura: retina), esperado, suite,
              "2x: la escala Retina no mueve la zona en puntos")
        igual(ZonaEnPantalla.rect(pixeles: CGRect(x: 200, y: 100, width: 400, height: 300), captura: retina),
              CGRect(x: 100, y: 782, width: 200, height: 150), suite, "2x: píxeles a puntos dividiendo por 2")

        // Dos pantallas: la externa, capturada reducida a 1600 × 900 (0,833 px por punto).
        let reducida = Captura(pixeles: CGSize(width: 1600, height: 900), marco: externa)
        igual(ZonaEnPantalla.rect(fraccion: CGRect(x: 0.5, y: 0.5, width: 0.25, height: 0.25), captura: reducida),
              CGRect(x: 2472, y: 70, width: 480, height: 270), suite, "segunda pantalla: suma su origen global")
        let externaRetina = Captura(pixeles: CGSize(width: 3840, height: 2160), marco: externa)
        igual(ZonaEnPantalla.rect(pixeles: CGRect(x: 0, y: 0, width: 384, height: 216), captura: externaRetina),
              CGRect(x: 1512, y: 772, width: 192, height: 108), suite,
              "segunda pantalla 2x: la esquina superior izquierda en puntos globales")

        // Origen invertido: arriba en la captura es arriba (y máxima) en AppKit, abajo es la y mínima.
        let cuadrada = Captura(pixeles: CGSize(width: 1000, height: 500), marco: CGRect(x: 0, y: 0, width: 1000, height: 500))
        let arriba = ZonaEnPantalla.rect(fraccion: CGRect(x: 0, y: 0, width: 0.1, height: 0.1), captura: cuadrada)
        suite.expect(arriba?.maxY == 500, "la zona pegada arriba de la captura toca el borde superior de la pantalla")
        let abajo = ZonaEnPantalla.rect(fraccion: CGRect(x: 0, y: 0.9, width: 0.1, height: 0.1), captura: cuadrada)
        suite.expect(abajo.map { abs($0.minY) < 0.001 } == true, "la zona pegada abajo toca el borde inferior")
        // Pantalla encima de la integrada (y positiva).
        let encima = Captura(pixeles: CGSize(width: 1920, height: 1080), marco: CGRect(x: 0, y: 982, width: 1920, height: 1080))
        igual(ZonaEnPantalla.rect(fraccion: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), captura: encima),
              CGRect(x: 0, y: 1522, width: 960, height: 540), suite, "pantalla encima: arriba es su y máxima")
        suite.expect(ZonaEnPantalla.rect(fraccion: CGRect(x: 0.7, y: 0, width: 0.3, height: 1), captura: reducida) != nil,
                     "una zona que llega justo al borde no se pierde por redondeo")
    }

    private static func zonaInvalida(_ suite: TestSuite) {
        let captura = Captura(pixeles: CGSize(width: 3024, height: 1964), marco: integrada)
        let fracciones: [(String, CGRect)] = [
            ("x negativa", CGRect(x: -0.1, y: 0.1, width: 0.2, height: 0.2)),
            ("se sale por la derecha", CGRect(x: 0.8, y: 0.1, width: 0.3, height: 0.2)),
            ("se sale por abajo", CGRect(x: 0.1, y: 0.9, width: 0.2, height: 0.2)),
            ("ancho cero", CGRect(x: 0.1, y: 0.1, width: 0, height: 0.2)),
            ("alto cero", CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0)),
            ("ancho negativo", CGRect(x: 0.5, y: 0.1, width: -0.2, height: 0.2)),
            ("NaN", CGRect(x: .nan, y: 0.1, width: 0.2, height: 0.2)),
            ("infinito", CGRect(x: 0.1, y: 0.1, width: .infinity, height: 0.2))
        ]
        for (nombre, fraccion) in fracciones {
            suite.expect(ZonaEnPantalla.rect(fraccion: fraccion, captura: captura) == nil, "\(nombre) no se pinta")
        }
        suite.expect(ZonaEnPantalla.rect(pixeles: CGRect(x: 3000, y: 0, width: 100, height: 100), captura: captura) == nil,
                     "píxeles fuera de la captura no se pintan")
        let zona = CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2)
        suite.expect(ZonaEnPantalla.rect(fraccion: zona, captura: Captura(pixeles: .zero, marco: integrada)) == nil,
                     "una captura sin píxeles no pinta")
        suite.expect(ZonaEnPantalla.rect(fraccion: zona, captura: Captura(pixeles: CGSize(width: 10, height: 10), marco: .zero)) == nil,
                     "una pantalla sin marco no pinta")
    }

    @MainActor private final class PintorFalso: PintorRecuadro {
        var pintados: [CGRect] = []
        var quitados = 0
        func pintar(_ rect: CGRect) { pintados.append(rect) }
        func quitar() { quitados += 1 }
    }

    /// Reloj a mano: guarda lo programado y lo dispara cuando el test quiere, aunque esté cancelado.
    @MainActor private final class RelojFalso {
        var programados: [(segundos: TimeInterval, accion: @MainActor () -> Void)] = []
        var cancelados: Set<Int> = []
        func programar(_ segundos: TimeInterval, _ accion: @escaping @MainActor () -> Void) -> () -> Void {
            let indice = programados.count
            programados.append((segundos, accion))
            return { [weak self] in self?.cancelados.insert(indice) }
        }
        func disparar(_ indice: Int) { programados[indice].accion() }
    }

    private static func recuadroCiclo(_ suite: TestSuite) {
        MainActor.assumeIsolated {
            let pintor = PintorFalso()
            let reloj = RelojFalso()
            let recuadro = RecuadroZona(pintor: pintor, programar: reloj.programar)
            let externa2x = Captura(pixeles: CGSize(width: 3840, height: 2160), marco: externa)
            let salida = "El botón Enviar está abajo a la derecha.\n[zona 0.5 0.5 0.25 0.25]\n"
            let esperado = CGRect(x: 2472, y: 70, width: 480, height: 270)

            // AC2: sin zona, inválida, fuera o sin captura → nada.
            for (nombre, texto) in [("sin zona", "No veo nada raro."), ("zona rota", "Ahí.\n[zona 0.5 0.5 abc 0.2]"),
                                    ("zona fuera", "Ahí.\n[zona 0.9 0.5 0.3 0.2]"), ("zona vacía", "Ahí.\n[zona 0.5 0.5 0 0.2]")] {
                suite.expect(recuadro.responder(texto, captura: externa2x) == nil, "\(nombre): no devuelve rect")
            }
            suite.expect(recuadro.responder(salida, captura: nil) == nil, "sin captura no hay recuadro")
            suite.expect(pintor.pintados.isEmpty && reloj.programados.isEmpty && recuadro.visible == nil,
                         "una zona que no vale no pinta ni programa nada")

            // AC1: zona válida en la segunda pantalla 2x → el rect en puntos globales.
            let pintado = recuadro.responder(salida, captura: externa2x)
            igual(pintado, esperado, suite, "la respuesta con zona devuelve el rect global")
            suite.expect(pintor.pintados.count == 1, "la respuesta con zona pinta un recuadro")
            if let primero = pintor.pintados.first { igual(primero, esperado, suite, "el pintor recibe el rect global") }
            suite.expect(recuadro.visible == pintado, "el recuadro queda visible")
            suite.expect(reloj.programados.map(\.segundos) == [6], "se programa quitarlo a los 6 s")

            // 6 s después se quita.
            reloj.disparar(0)
            suite.expect(recuadro.visible == nil && pintor.quitados == 1, "a los 6 s se quita")

            // Cerrar la caja (o otro turno: los dos llaman a quitar) lo quita y cancela el plazo.
            recuadro.mostrar(esperado)
            recuadro.quitar()
            suite.expect(recuadro.visible == nil && pintor.quitados == 2, "cerrar quita el recuadro")
            suite.expect(reloj.cancelados.contains(1), "cerrar cancela el plazo de 6 s")
            reloj.disparar(1)
            suite.expect(pintor.quitados == 2, "un plazo viejo no vuelve a quitar nada")
            recuadro.quitar()
            suite.expect(pintor.quitados == 2, "quitar sin recuadro no llama al pintor")

            // Un solo recuadro a la vez: el segundo quita el primero, y el plazo del primero no quita el segundo.
            let otro = CGRect(x: 10, y: 10, width: 50, height: 50)
            recuadro.mostrar(esperado)
            recuadro.mostrar(otro)
            suite.expect(pintor.quitados == 3 && recuadro.visible == otro, "el segundo recuadro sustituye al primero")
            suite.expect(reloj.cancelados.contains(2), "el segundo cancela el plazo del primero")
            reloj.disparar(2)
            suite.expect(recuadro.visible == otro && pintor.quitados == 3, "el plazo del primero no quita el segundo")
            reloj.disparar(3)
            suite.expect(recuadro.visible == nil && pintor.quitados == 4, "el plazo del segundo lo quita")
        }
    }

    private static func recuadroPanel(_ suite: TestSuite) {
        MainActor.assumeIsolated {
            let panel = PanelRecuadro.crearPanel()
            suite.expect(panel.styleMask.contains(.nonactivatingPanel), "el panel no activa la app")
            suite.expect(panel.styleMask.contains(.borderless), "el panel no tiene marco")
            suite.expect(panel.ignoresMouseEvents, "el panel deja pasar los clics")
            suite.expect(!panel.canBecomeKey && !panel.canBecomeMain, "el panel no puede ser key ni main")
            suite.expect(!panel.hidesOnDeactivate && !panel.isOpaque && panel.backgroundColor == .clear,
                         "el panel es transparente y no depende de que Openbar esté activa")
            for (nombre, opcion) in [("canJoinAllSpaces", NSWindow.CollectionBehavior.canJoinAllSpaces),
                                     ("stationary", .stationary), ("ignoresCycle", .ignoresCycle),
                                     ("fullScreenAuxiliary", .fullScreenAuxiliary)] {
                suite.expect(panel.collectionBehavior.contains(opcion), "el panel lleva \(nombre)")
            }
            suite.expect(!panel.collectionBehavior.contains(.moveToActiveSpace)
                         && !panel.collectionBehavior.contains(.managed),
                         "el panel no se mueve de Space ni lo gestiona Exposé")

            // Pintar con Reducir movimiento: sin fundido, opaco al momento. Lejos de cualquier pantalla.
            let pintor = PanelRecuadro(reducirMovimiento: { true })
            let lejos = CGRect(x: -20000, y: -20000, width: 120, height: 80)
            pintor.pintar(lejos)
            suite.expect(pintor.panel.frame == lejos.insetBy(dx: -PanelRecuadro.margen, dy: -PanelRecuadro.margen),
                         "el panel envuelve la zona con el margen del halo")
            suite.expect(pintor.panel.alphaValue == 1, "con Reducir movimiento aparece sin fundido")
            suite.expect(!pintor.panel.isKeyWindow && NSApp?.keyWindow !== pintor.panel, "pintar no lo hace key")
            pintor.quitar()
            suite.expect(!pintor.panel.isVisible, "quitar lo saca de la pantalla")
        }
    }

    private static func recuadroCableado(_ suite: TestSuite) {
        let leer = { (ruta: String) in (try? String(contentsOfFile: ruta, encoding: .utf8)) ?? "" }
        let zona = leer("Sources/Openbar/Services/Assistant/AssistantZone.swift")
        suite.expect(!zona.isEmpty, "se lee el código del recuadro")
        for prohibido in ["activate(", "makeKey", "orderFrontRegardless", "becomeKey()", "bringToFront"] {
            suite.expect(!zona.contains(prohibido), "el recuadro no llama a \(prohibido)")
        }
        let servicio = leer("Sources/Openbar/Services/Assistant/AssistantVoiceService.swift")
        suite.expect(servicio.contains("RecuadroZona.shared.responder(salida, captura: llamada.captura)"),
                     "la respuesta de «mira esto» pide el recuadro con su captura")
        suite.expect(servicio.contains("preguntar(texto, imagen: tomada.ruta, captura: tomada.captura)"),
                     "la captura viaja con su pantalla hasta la respuesta")
        suite.expect(servicio.contains("cancelarClaude = nil\n        // B9: el recuadro de «mira esto» es de su turno; otro turno, la ✕ o parar lo quitan.\n        RecuadroZona.shared.quitar()"),
                     "iniciar turno (otro turno, la ✕, parar) quita el recuadro")
        suite.expect(servicio.contains("NotchService.assistantBoxLeft = { MainActor.assumeIsolated { RecuadroZona.shared.quitar() } }"),
                     "la caja que sale de la isla quita el recuadro")
        let isla = leer("Sources/Openbar/Services/Notch/NotchService.swift")
        suite.expect(isla.contains("if notice?.assistant != nil, incoming?.assistant == nil { Self.assistantBoxLeft() }"),
                     "la isla avisa cuando la caja del asistente se va")
        let captura = leer("Sources/Openbar/Services/Assistant/AssistantScreenCapture.swift")
        suite.expect(captura.contains("ZonaEnPantalla.Captura(pixeles: CGSize(width: ancho, height: alto), marco: marco)"),
                     "la captura guarda sus píxeles y el marco de su pantalla")
    }

    /// Una pantalla de ejemplo: fondo, una ventana y un botón; la zona rodea el botón.
    private struct CapturaEjemplo: View {
        var body: some View {
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(red: 0.12, green: 0.16, blue: 0.28), Color(red: 0.05, green: 0.06, blue: 0.1)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 0) {
                    Rectangle().fill(Color(white: 0.22)).frame(height: 28)
                    Rectangle().fill(Color(white: 0.15))
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .frame(width: 520, height: 330)
                .offset(x: 140, y: 80)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(0..<5) { linea in
                        Capsule().fill(Color(white: 0.32)).frame(width: CGFloat(260 + 30 * (linea % 3)), height: 10)
                    }
                }
                .offset(x: 170, y: 140)
                Capsule().fill(Color(red: 0.2, green: 0.45, blue: 0.95))
                    .frame(width: 110, height: 34)
                    .offset(x: 520, y: 340)
            }
            .frame(width: 800, height: 500)
        }
    }

    private static func recuadroRender(_ suite: TestSuite) {
        MainActor.assumeIsolated {
            let tamano = CGSize(width: 800, height: 500)
            // La zona en vista (origen arriba a la izquierda), como la daría claude: el botón con algo de aire.
            let zona = CGRect(x: 500, y: 326, width: 150, height: 62)
            let m = PanelRecuadro.margen
            let con = ZStack(alignment: .topLeading) {
                CapturaEjemplo()
                RecuadroZonaVista()
                    .frame(width: zona.width + 2 * m, height: zona.height + 2 * m)
                    .offset(x: zona.minX - m, y: zona.minY - m)
            }
            .frame(width: tamano.width, height: tamano.height, alignment: .topLeading)
            let sin = CapturaEjemplo()
            let escala: CGFloat = 2
            let renderCon = ImageRenderer(content: con)
            renderCon.scale = escala
            let renderSin = ImageRenderer(content: sin)
            renderSin.scale = escala
            guard let imagen = renderCon.cgImage, let base = renderSin.cgImage else {
                suite.expect(false, "el recuadro se renderiza fuera de pantalla")
                return
            }
            suite.expect(imagen.width == Int(tamano.width * escala), "el render sale al doble de escala")
            // Mitad del borde superior: el acento casi blanco sobre el fondo oscuro.
            let borde = pixel(imagen, x: Int((zona.midX) * escala), y: Int((zona.minY + RecuadroZonaVista.borde / 2) * escala))
            suite.expect(borde.map { $0.r > 200 && $0.g > 200 && $0.b > 200 } == true,
                         "el borde se pinta con el acento claro: \(String(describing: borde))")
            // Centro: sin relleno, igual que la captura sin recuadro.
            let centro = pixel(imagen, x: Int(zona.midX * escala), y: Int(zona.midY * escala))
            let centroBase = pixel(base, x: Int(zona.midX * escala), y: Int(zona.midY * escala))
            suite.expect(centro != nil && centro == centroBase, "el recuadro no rellena la zona")
            // Lejos del recuadro, la captura queda igual.
            suite.expect(pixel(imagen, x: 40, y: 40) == pixel(base, x: 40, y: 40), "fuera del recuadro no cambia nada")

            if let ruta = ProcessInfo.processInfo.environment["OPENBAR_RECUADRO_RENDER"] {
                let url = URL(fileURLWithPath: ruta)
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard let destino = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                    suite.expect(false, "se puede crear el PNG del recuadro")
                    return
                }
                CGImageDestinationAddImage(destino, imagen, nil)
                suite.expect(CGImageDestinationFinalize(destino), "el render del recuadro se guarda en \(ruta)")
            }
        }
    }

    private struct Pixel: Equatable { let r: UInt8, g: UInt8, b: UInt8 }

    /// El píxel (x, y) desde arriba a la izquierda.
    private static func pixel(_ imagen: CGImage, x: Int, y: Int) -> Pixel? {
        guard x >= 0, y >= 0, x < imagen.width, y < imagen.height else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        return bytes.withUnsafeMutableBytes { buffer -> Pixel? in
            guard let contexto = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            contexto.draw(imagen, in: CGRect(x: -x, y: y - imagen.height + 1, width: imagen.width, height: imagen.height))
            return Pixel(r: buffer[0], g: buffer[1], b: buffer[2])
        }
    }
}
