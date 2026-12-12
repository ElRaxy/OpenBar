// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import CoreGraphics
import Foundation

enum AssistantWindowsTests {
    static func run(_ suite: TestSuite) {
        suite.run("assistant: ventanasFrases") { ventanasFrases(suite) }
        suite.run("assistant: ventanasQueNoSonOrden") { ventanasQueNoSonOrden(suite) }
        suite.run("assistant: ventanasNuncaPantallaCompleta") { ventanasNuncaPantallaCompleta(suite) }
        suite.run("assistant: ventanasGeometriaNotch") { ventanasGeometriaNotch(suite) }
        suite.run("assistant: ventanasGeometriaDosPantallas") { ventanasGeometriaDosPantallas(suite) }
        suite.run("assistant: ventanasElegirApp") { ventanasElegirApp(suite) }
        suite.run("assistant: ventanasElegirVentana") { ventanasElegirVentana(suite) }
        suite.run("assistant: ventanasMensajes") { ventanasMensajes(suite) }
        suite.run("assistant: ventanasSinFocoNiEscritorio") { ventanasSinFocoNiEscritorio(suite) }
    }

    static func ventanasFrases(_ suite: TestSuite) {
        suite.expect(Asistente.interpretar("Pon Chrome a la izquierda", atajos: .init()) ==
                .acciones([.colocar(.app("chrome"), .izquierda)]), "interpreta «Pon Chrome a la izquierda»")
        suite.expect(Asistente.interpretar("Ghostty a la derecha.", atajos: .init()) ==
                .acciones([.colocar(.app("ghostty"), .derecha)]), "interpreta «Ghostty a la derecha.»")
        suite.expect(Asistente.interpretar("Maximiza Chrome", atajos: .init()) ==
                .acciones([.colocar(.app("chrome"), .maximizar)]), "interpreta «Maximiza Chrome»")
        suite.expect(Asistente.interpretar("maximiza", atajos: .init()) ==
                .acciones([.colocar(.delante, .maximizar)]), "interpreta «maximiza»")
        suite.expect(Asistente.interpretar("Centra esto", atajos: .init()) ==
                .acciones([.colocar(.delante, .centrar)]), "interpreta «Centra esto»")
        suite.expect(Asistente.interpretar("centra esta ventana", atajos: .init()) ==
                .acciones([.colocar(.delante, .centrar)]), "interpreta «centra esta ventana»")
        suite.expect(Asistente.interpretar("Chrome arriba a la izquierda", atajos: .init()) ==
                .acciones([.colocar(.app("chrome"), .arribaIzquierda)]), "interpreta «Chrome arriba a la izquierda»")
        suite.expect(Asistente.interpretar("pon Safari abajo a la derecha", atajos: .init()) ==
                .acciones([.colocar(.app("safari"), .abajoDerecha)]), "interpreta «pon Safari abajo a la derecha»")
        suite.expect(Asistente.interpretar("mueve Notas en la esquina superior derecha", atajos: .init()) ==
                .acciones([.colocar(.app("notas"), .arribaDerecha)]), "interpreta «mueve Notas en la esquina superior derecha»")
        suite.expect(Asistente.interpretar("pon esto arriba", atajos: .init()) ==
                .acciones([.colocar(.delante, .arriba)]), "interpreta «pon esto arriba»")
        suite.expect(Asistente.interpretar("ponla abajo", atajos: .init()) ==
                .acciones([.colocar(.delante, .abajo)]), "interpreta «ponla abajo»")
        suite.expect(Asistente.interpretar("pon Chrome en pantalla completa", atajos: .init()) ==
                .acciones([.colocar(.app("chrome"), .maximizar)]), "interpreta «pon Chrome en pantalla completa»")
        suite.expect(Asistente.interpretar("pon la ventana de Chrome en el centro", atajos: .init()) ==
                .acciones([.colocar(.app("chrome"), .centrar)]), "interpreta «pon la ventana de Chrome en el centro»")
        suite.expect(Asistente.interpretar("Pon Chrome y Ghostty lado a lado", atajos: .init()) ==
                .acciones([.ladoALado(.app("chrome"), .app("ghostty"))]), "interpreta «Pon Chrome y Ghostty lado a lado»")
        suite.expect(Asistente.interpretar("divide la pantalla entre Chrome e iTerm", atajos: .init()) ==
                .acciones([.ladoALado(.app("chrome"), .app("iterm"))]), "interpreta «divide la pantalla entre Chrome e iTerm»")
        suite.expect(Asistente.interpretar("pon Chrome a la izquierda y Ghostty a la derecha", atajos: .init()) ==
                .acciones([.colocar(.app("chrome"), .izquierda), .colocar(.app("ghostty"), .derecha)]),
                     "interpreta «pon Chrome a la izquierda y Ghostty a la derecha» en ese orden")
        suite.expect(Asistente.interpretar("Oye, pon Chrome a la izquierda, por favor", atajos: .init()) ==
                .acciones([.colocar(.app("chrome"), .izquierda)]), "interpreta «Oye, pon Chrome a la izquierda, por favor»")
        suite.expect(Asistente.interpretar("abre Notas y pon Chrome a la derecha", atajos: .init()) ==
                .acciones([.abrirApp("Notas"), .colocar(.app("chrome"), .derecha)]),
                     "interpreta «abre Notas y pon Chrome a la derecha» en ese orden")
    }

    static func ventanasQueNoSonOrden(_ suite: TestSuite) {
        for texto in [
            "la ventana de mi cuarto está rota", "gira a la derecha", "el baño está a la izquierda",
            "luego a la derecha", "a la izquierda", "centra el texto", "maximiza el volumen",
            "pon la ventana de mi cuarto a la izquierda", "pon Chrome y Chrome lado a lado",
            "pon esto y esto lado a lado", "pon a la izquierda el documento que te pasé ayer por la tarde"
        ] {
            suite.expect(Asistente.interpretar(texto, atajos: .init()) == .nada, "no interpreta como orden «\(texto)»")
        }
        suite.expect(RutaAsistente.elegir("la ventana de mi cuarto está rota", atajos: .init(), appExiste: { _ in true }) == .claude,
                     "envía a Claude «la ventana de mi cuarto está rota»")
    }

    static func ventanasNuncaPantallaCompleta(_ suite: TestSuite) {
        for colocacion in ColocacionVentana.allCases {
            suite.expect(colocacion.accion != .fullScreen, "\(colocacion) nunca crea una pantalla completa nativa")
        }
        suite.expect(ColocacionVentana.izquierda.accion == .leftHalf, "izquierda usa la mitad izquierda")
        suite.expect(ColocacionVentana.derecha.accion == .rightHalf, "derecha usa la mitad derecha")
        suite.expect(ColocacionVentana.arriba.accion == .topHalf, "arriba usa la mitad superior")
        suite.expect(ColocacionVentana.abajo.accion == .bottomHalf, "abajo usa la mitad inferior")
        suite.expect(ColocacionVentana.arribaIzquierda.accion == .topLeft, "arribaIzquierda usa el cuarto superior izquierdo")
        suite.expect(ColocacionVentana.arribaDerecha.accion == .topRight, "arribaDerecha usa el cuarto superior derecho")
        suite.expect(ColocacionVentana.abajoIzquierda.accion == .bottomLeft, "abajoIzquierda usa el cuarto inferior izquierdo")
        suite.expect(ColocacionVentana.abajoDerecha.accion == .bottomRight, "abajoDerecha usa el cuarto inferior derecho")
        suite.expect(ColocacionVentana.maximizar.accion == .maximize, "maximizar rellena la pantalla visible")
        suite.expect(ColocacionVentana.centrar.accion == .center, "centrar conserva el tamaño y centra")
    }

    static func ventanasGeometriaNotch(_ suite: TestSuite) {
        let pantalla = PantallaVoz(marco: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                   visible: CGRect(x: 0, y: 0, width: 1512, height: 944), escala: 2)
        let ventana = CGRect(x: 100, y: 100, width: 800, height: 600)
        suite.expect(VentanaPorVoz.destino(.izquierda, ventana: ventana, visible: pantalla.visible) ==
                CGRect(x: 0, y: 0, width: 756, height: 944), "la mitad izquierda respeta el notch")
        suite.expect(VentanaPorVoz.destino(.derecha, ventana: ventana, visible: pantalla.visible) ==
                CGRect(x: 756, y: 0, width: 756, height: 944), "la mitad derecha respeta el notch")
        suite.expect(VentanaPorVoz.destino(.arriba, ventana: ventana, visible: pantalla.visible) ==
                CGRect(x: 0, y: 472, width: 1512, height: 472), "la mitad superior respeta el notch")
        suite.expect(VentanaPorVoz.destino(.abajo, ventana: ventana, visible: pantalla.visible) ==
                CGRect(x: 0, y: 0, width: 1512, height: 472), "la mitad inferior usa la altura visible")
        suite.expect(VentanaPorVoz.destino(.arribaIzquierda, ventana: ventana, visible: pantalla.visible) ==
                CGRect(x: 0, y: 472, width: 756, height: 472), "el cuarto superior izquierdo respeta el notch")
        suite.expect(VentanaPorVoz.destino(.abajoDerecha, ventana: ventana, visible: pantalla.visible) ==
                CGRect(x: 756, y: 0, width: 756, height: 472), "el cuarto inferior derecho usa el área visible")
        let maximizada = VentanaPorVoz.destino(.maximizar, ventana: ventana, visible: pantalla.visible)
        suite.expect(maximizada == CGRect(x: 0, y: 0, width: 1512, height: 944), "maximizar rellena solo el área visible")
        suite.expect(maximizada.maxY == 944 && maximizada.maxY < pantalla.marco.maxY,
                     "maximizar termina en 944, por debajo de los 982 del marco completo")
        suite.expect(VentanaPorVoz.destino(.centrar, ventana: ventana, visible: pantalla.visible) ==
                CGRect(x: 356, y: 172, width: 800, height: 600), "centrar conserva 800 por 600 dentro del área visible")
    }

    static func ventanasGeometriaDosPantallas(_ suite: TestSuite) {
        let notch = PantallaVoz(marco: CGRect(x: 0, y: 0, width: 1512, height: 982),
                               visible: CGRect(x: 0, y: 0, width: 1512, height: 944), escala: 2)
        let externa = PantallaVoz(marco: CGRect(x: -2560, y: 0, width: 2560, height: 1440),
                                 visible: CGRect(x: -2560, y: 0, width: 2560, height: 1415), escala: 1)
        let pantallas = [notch, externa]
        let ventana = CGRect(x: -2000, y: 200, width: 1000, height: 700)
        suite.expect(VentanaPorVoz.pantalla(de: ventana, en: pantallas) == externa, "elige la pantalla externa a la izquierda")
        suite.expect(VentanaPorVoz.pantalla(de: ventana, en: pantallas)?.escala == 1, "la pantalla externa elegida tiene escala 1")
        suite.expect(VentanaPorVoz.destino(.izquierda, ventana: ventana, visible: externa.visible) ==
                CGRect(x: -2560, y: 0, width: 1280, height: 1415), "la mitad izquierda externa conserva las coordenadas negativas")
        suite.expect(VentanaPorVoz.destino(.derecha, ventana: ventana, visible: externa.visible) ==
                CGRect(x: -1280, y: 0, width: 1280, height: 1415), "la mitad derecha externa conserva las coordenadas negativas")
        suite.expect(VentanaPorVoz.destino(.maximizar, ventana: ventana, visible: externa.visible) ==
                CGRect(x: -2560, y: 0, width: 2560, height: 1415), "maximizar en la externa respeta su área visible")
        suite.expect(VentanaPorVoz.pantalla(de: CGRect(x: -300, y: 100, width: 1000, height: 500), en: pantallas) == notch,
                     "la ventana a caballo elige el notch por sus 700 puntos de intersección frente a 300")
        suite.expect(VentanaPorVoz.pantalla(de: CGRect(x: 4000, y: 2000, width: 1000, height: 700), en: pantallas) == notch,
                     "sin intersección elige la primera pantalla")
        suite.expect(VentanaPorVoz.pantalla(de: ventana, en: []) == nil, "sin pantallas no elige ninguna")
        let izquierda = VentanaPorVoz.destino(.izquierda, ventana: ventana, visible: notch.visible, huecoVentanas: 16)
        let derecha = VentanaPorVoz.destino(.derecha, ventana: ventana, visible: notch.visible, huecoVentanas: 16)
        suite.expect(derecha.minX - izquierda.maxX == 16, "las mitades del notch dejan exactamente 16 puntos entre ellas")
    }

    static func ventanasElegirApp(_ suite: TestSuite) {
        let apps = [app(1, "Google Chrome"), app(2, "Ghostty"), app(3, "Notas"), app(4, "Google Chrome")]
        suite.expect(VentanaPorVoz.elegirApp("chrome", entre: apps) == .app(nombre: "Google Chrome", pids: [1, 4]),
                     "«chrome» reúne las dos instancias en orden de entrada")
        suite.expect(VentanaPorVoz.elegirApp("crome", entre: apps) == .app(nombre: "Google Chrome", pids: [1, 4]),
                     "«crome» reconoce Google Chrome por distancia")
        suite.expect(VentanaPorVoz.elegirApp("Ghostty", entre: apps) == .app(nombre: "Ghostty", pids: [2]), "«Ghostty» elige Ghostty")
        suite.expect(VentanaPorVoz.elegirApp("ghosty", entre: apps) == .app(nombre: "Ghostty", pids: [2]), "«ghosty» reconoce Ghostty por distancia")
        suite.expect(VentanaPorVoz.elegirApp("notas", entre: apps) == .app(nombre: "Notas", pids: [3]), "«notas» elige Notas")
        suite.expect(VentanaPorVoz.elegirApp("spotify", entre: apps) == .ninguna, "«spotify» no encuentra una app abierta")
        suite.expect(VentanaPorVoz.elegirApp("", entre: apps) == .ninguna, "«» no elige una app")
        let navegadores = [app(1, "Google Chrome"), app(5, "Google Chrome Canary")]
        suite.expect(VentanaPorVoz.elegirApp("chrome", entre: navegadores) == .ambigua(["Google Chrome", "Google Chrome Canary"]),
                     "«chrome» es ambiguo entre Chrome y Canary")
        suite.expect(VentanaPorVoz.elegirApp("google chrome", entre: navegadores) == .app(nombre: "Google Chrome", pids: [1]),
                     "«google chrome» gana por coincidencia exacta")
        let correoYMapas = [app(6, "Mail"), app(7, "Maps")]
        suite.expect(VentanaPorVoz.elegirApp("mails", entre: correoYMapas) == .app(nombre: "Mail", pids: [6]),
                     "«mails» admite distancia 1 a Mail y descarta distancia 2 a Maps")
        suite.expect(VentanaPorVoz.elegirApp("map", entre: correoYMapas) == .ninguna,
                     "«map» no admite prefijos ni distancia con tres letras")
    }

    static func ventanasElegirVentana(_ suite: TestSuite) {
        suite.expect(VentanaPorVoz.elegirVentana([]) == .sinVentanas, "sin hechos no hay ventanas")
        suite.expect(VentanaPorVoz.elegirVentana([hecho(1)]) == .ventana(0), "elige la única ventana usable")
        suite.expect(VentanaPorVoz.elegirVentana([hecho(1, minimizada: true), hecho(1)]) == .ventana(1),
                     "salta la minimizada y conserva el índice de la primera usable")
        suite.expect(VentanaPorVoz.elegirVentana([hecho(1), hecho(4)]) == .variosProcesos,
                     "no elige entre ventanas usables de dos procesos")
        suite.expect(VentanaPorVoz.elegirVentana([hecho(1, otroEscritorio: true)]) == .otroEscritorio,
                     "rechaza una ventana de otro escritorio")
        suite.expect(VentanaPorVoz.elegirVentana([hecho(1, enPantalla: false)]) == .otroEscritorio,
                     "una ventana fuera de pantalla sin minimizar pertenece a otro escritorio")
        suite.expect(VentanaPorVoz.elegirVentana([hecho(1, minimizada: true)]) == .minimizada,
                     "informa de la única ventana minimizada")
        suite.expect(VentanaPorVoz.elegirVentana([hecho(1, appOculta: true), hecho(1, minimizada: true)]) == .oculta,
                     "la app oculta tiene prioridad sobre la minimizada")
        suite.expect(VentanaPorVoz.elegirVentana([hecho(1, pantallaCompleta: true, otroEscritorio: true)]) == .pantallaCompleta,
                     "pantalla completa tiene prioridad sobre otro escritorio")
        suite.expect(VentanaPorVoz.elegirVentana([hecho(1, minimizada: true), hecho(1, otroEscritorio: true)]) == .otroEscritorio,
                     "otro escritorio tiene prioridad sobre la minimizada aunque aparezca después")
    }

    static func ventanasMensajes(_ suite: TestSuite) {
        let colocaciones: [(ColocacionVentana, String)] = [
            (.izquierda, "a la izquierda"), (.derecha, "a la derecha"), (.arriba, "arriba"), (.abajo, "abajo"),
            (.arribaIzquierda, "arriba a la izquierda"), (.arribaDerecha, "arriba a la derecha"),
            (.abajoIzquierda, "abajo a la izquierda"), (.abajoDerecha, "abajo a la derecha"),
            (.maximizar, "en grande"), (.centrar, "en el centro")
        ]
        for (colocacion, texto) in colocaciones {
            suite.expect(colocacion.hecho == texto, "\(colocacion) se expresa exactamente como «\(texto)»")
        }
        suite.expect(MensajeVentana.sinPermiso ==
                "Para mover ventanas necesito el permiso de Accesibilidad: Ajustes del Sistema › Privacidad y seguridad › Accesibilidad",
                     "el mensaje de permiso conserva el texto y la ruta exactos")
        suite.expect(MensajeVentana.sinDelante == "No sé qué ventana tienes delante", "el mensaje sin ventana delante es exacto")
        suite.expect(MensajeVentana.hecho("Google Chrome", .izquierda) == "Google Chrome a la izquierda", "el mensaje de colocación es exacto")
        suite.expect(MensajeVentana.ladoALado("Google Chrome", "Ghostty") == "Google Chrome y Ghostty lado a lado",
                     "el mensaje de dos ventanas es exacto")
        suite.expect(MensajeVentana.noEncuentro("crome") == "No hay ninguna app abierta que se llame «crome»",
                     "el mensaje de app ausente conserva el pedido entre comillas")
        suite.expect(MensajeVentana.ambigua("chrome", ["Google Chrome", "Google Chrome Canary"]) ==
                "«chrome» puede ser Google Chrome o Google Chrome Canary: no muevo nada", "la ambigüedad de dos nombres usa «o»")
        suite.expect(MensajeVentana.ambigua("chrome", ["Google Chrome", "Google Chrome Beta", "Google Chrome Canary"]) ==
                "«chrome» puede ser Google Chrome, Google Chrome Beta o Google Chrome Canary: no muevo nada",
                     "la ambigüedad de tres nombres usa la forma «A, B o C»")
        suite.expect(MensajeVentana.noSeMueve("Ghostty") == "No puedo mover la ventana de Ghostty", "el mensaje de movimiento fallido es exacto")
        suite.expect(MensajeVentana.fallo("Ghostty", .oculta) == "Ghostty está oculta", "el fallo por app oculta es exacto")
        suite.expect(MensajeVentana.fallo("Ghostty", .pantallaCompleta) == "Ghostty está en pantalla completa",
                     "el fallo por pantalla completa es exacto")
        suite.expect(MensajeVentana.fallo("Ghostty", .otroEscritorio) == "Ghostty está en otro escritorio",
                     "el fallo por otro escritorio es exacto")
        suite.expect(MensajeVentana.fallo("Ghostty", .minimizada) == "Ghostty tiene la ventana minimizada",
                     "el fallo por ventana minimizada es exacto")
        suite.expect(MensajeVentana.fallo("Ghostty", .sinVentanas) == "Ghostty no tiene ventanas abiertas",
                     "el fallo por ausencia de ventanas es exacto")
        suite.expect(MensajeVentana.fallo("Ghostty", .variosProcesos) ==
                "Hay más de un Ghostty abierto con ventana aquí: no muevo ninguno", "el fallo por varios procesos es exacto")
        suite.expect(MensajeVentana.fallo("Ghostty", .ventana(0)) == "No puedo mover la ventana de Ghostty",
                     "el fallo con índice de ventana usa el mensaje de movimiento fallido")
    }

    static func ventanasSinFocoNiEscritorio(_ suite: TestSuite) {
        let rutaModelo = "Sources/Openbar/Services/Assistant/AssistantWindows.swift"
        let rutaColocador = "Sources/Openbar/Services/Assistant/AssistantWindowPlacer.swift"
        let rutaServicio = "Sources/Openbar/Services/WindowLayout/WindowLayoutService.swift"
        let modelo = (try? String(contentsOfFile: rutaModelo, encoding: .utf8)) ?? ""
        let colocador = (try? String(contentsOfFile: rutaColocador, encoding: .utf8)) ?? ""
        let servicio = (try? String(contentsOfFile: rutaServicio, encoding: .utf8)) ?? ""
        let lineas = servicio.components(separatedBy: .newlines)
        var bloqueVoz = ""
        if let inicio = lineas.firstIndex(where: { $0.contains("// MARK: - Voz del asistente") }) {
            var bloque = [lineas[inicio]]
            for linea in lineas.dropFirst(inicio + 1) {
                if linea.trimmingCharacters(in: .whitespaces).hasPrefix("// MARK:") { break }
                bloque.append(linea)
            }
            bloqueVoz = bloque.joined(separator: "\n")
        }
        let prohibidos = [
            "activate(", "AXRaise", "kAXRaiseAction", "AXFullScreen", ".fullScreen", "kAXMainAttribute",
            "kAXFrontmostAttribute", "SetFrontProcess", "CGSManagedDisplaySetCurrentSpace", "gotoSpace",
            "NSWorkspace.shared.open"
        ]
        // Sin Accesibilidad, colocar, lado a lado y minimizar lo dicen antes de leer ni mover ninguna ventana.
        suite.expect(colocador.components(separatedBy: "guard AXIsProcessTrusted() else { return MensajeVentana.sinPermiso }")
                        .count - 1 == 3, "las tres órdenes de ventana (colocar, lado a lado y minimizar, 12-12) paran sin el permiso de Accesibilidad")
        for (ruta, texto) in [(rutaModelo, modelo), (rutaColocador, colocador), (rutaServicio, bloqueVoz)] {
            suite.expect(!texto.isEmpty, "el texto de voz de \(ruta) existe y no está vacío")
            for token in prohibidos {
                suite.expect(!texto.contains(token), "el texto de voz de \(ruta) no contiene «\(token)»")
            }
        }
    }

    private static func hecho(_ p: Int32, enPantalla: Bool = true, minimizada: Bool = false,
                              appOculta: Bool = false, pantallaCompleta: Bool = false,
                              otroEscritorio: Bool = false) -> HechosVentana {
        HechosVentana(proceso: p, enPantalla: enPantalla, minimizada: minimizada, appOculta: appOculta,
                      pantallaCompleta: pantallaCompleta, otroEscritorio: otroEscritorio)
    }

    private static func app(_ p: Int32, _ nombre: String) -> AppAbierta {
        AppAbierta(pid: p, nombre: nombre)
    }
}
