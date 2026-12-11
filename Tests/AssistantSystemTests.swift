// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

enum AssistantSystemTests {
    static func run(_ suite: TestSuite) {
        suite.run("assistant: interpretaAjustesDelContrato") { interpretaAjustesDelContrato(suite) }
        suite.run("assistant: interpretaFicherosDelContrato") { interpretaFicherosDelContrato(suite) }
        suite.run("assistant: conservaAplicacionesGoogleYClaude") { conservaAplicacionesGoogleYClaude(suite) }
        suite.run("assistant: volumenConPasoYLimites") { volumenConPasoYLimites(suite) }
        suite.run("assistant: brilloConMinimoSeguro") { brilloConMinimoSeguro(suite) }
        suite.run("assistant: lecturasFallidasNoEscriben") { lecturasFallidasNoEscriben(suite) }
        suite.run("assistant: textosYArgumentosDeLosEfectos") { textosYArgumentosDeLosEfectos(suite) }
        suite.run("assistant: comunicaFallosDeEscritura") { comunicaFallosDeEscritura(suite) }
        suite.run("assistant: noMolestarSoloExplica") { noMolestarSoloExplica(suite) }
        suite.run("assistant: rutasDentroDeLaCasa") { rutasDentroDeLaCasa(suite) }
        suite.run("assistant: abreCarpetasConocidas") { abreCarpetasConocidas(suite) }
        suite.run("assistant: encuentraCarpetasPorNombre") { encuentraCarpetasPorNombre(suite) }
        suite.run("assistant: rechazaCarpetasInexistentesYOcultas") { rechazaCarpetasInexistentesYOcultas(suite) }
        suite.run("assistant: abreLaUltimaDescargaValida") { abreLaUltimaDescargaValida(suite) }
        suite.run("assistant: muestraDescargasParaTiposNoAbribles") { muestraDescargasParaTiposNoAbribles(suite) }
        suite.run("assistant: descargasVaciasYFallos") { descargasVaciasYFallos(suite) }
        suite.run("assistant: buscaElMasRecienteConAmbitosSeguros") { buscaElMasRecienteConAmbitosSeguros(suite) }
        suite.run("assistant: busquedasVaciasYSinResultados") { busquedasVaciasYSinResultados(suite) }
        suite.run("assistant: busquedasNoAbriblesYFallos") { busquedasNoAbriblesYFallos(suite) }
    }

    private static let casa = "/Users/x"

    private static func interpretaAjustesDelContrato(_ suite: TestSuite) {
        let casos: [(String, AjusteSistema)] = [
            ("¡SUBE el VOLUMEN!", .volumen(.subir)),
            ("súbeme el volumen", .volumen(.subir)),
            ("sube volumen", .volumen(.subir)),
            ("aumenta el volumen", .volumen(.subir)),
            ("más volumen", .volumen(.subir)),
            ("sube el sonido", .volumen(.subir)),
            ("sube un poco el volumen", .volumen(.subir)),
            ("sube el volumen un poco", .volumen(.subir)),
            ("sube más el volumen", .volumen(.subir)),
            ("baja el volumen", .volumen(.bajar)),
            ("bájame el volumen", .volumen(.bajar)),
            ("reduce el volumen", .volumen(.bajar)),
            ("menos volumen", .volumen(.bajar)),
            ("baja el sonido", .volumen(.bajar)),
            ("baja un poco el volumen", .volumen(.bajar)),
            ("baja el volumen un poco", .volumen(.bajar)),
            ("¡Pon el VOLUMEN al 30%!", .volumen(.fijar(30))),
            ("ponme el volumen a treinta", .volumen(.fijar(30))),
            ("sube el volumen al 50", .volumen(.fijar(50))),
            ("baja el volumen al 20", .volumen(.fijar(20))),
            ("deja el volumen en 40", .volumen(.fijar(40))),
            ("volumen 30", .volumen(.fijar(30))),
            ("volumen al 30 por ciento", .volumen(.fijar(30))),
            ("volumen al 30 porciento", .volumen(.fijar(30))),
            ("pon el volumen al máximo", .volumen(.fijar(100))),
            ("volumen a tope", .volumen(.fijar(100))),
            ("volumen al mínimo", .volumen(.fijar(0))),
            ("volumen al 150", .volumen(.fijar(100))),
            ("silencia", .silenciar(true)),
            ("silencia el mac", .silenciar(true)),
            ("silencio", .silenciar(true)),
            ("mutea", .silenciar(true)),
            ("quita el sonido", .silenciar(true)),
            ("pon silencio", .silenciar(true)),
            ("quita el silencio", .silenciar(false)),
            ("quítale el silencio", .silenciar(false)),
            ("desilencia", .silenciar(false)),
            ("activa el sonido", .silenciar(false)),
            ("devuelve el sonido", .silenciar(false)),
            ("unmute", .silenciar(false)),
            ("pon el sonido", .silenciar(false)),
            ("sube el brillo", .brillo(.subir)),
            ("súbeme el brillo", .brillo(.subir)),
            ("más brillo", .brillo(.subir)),
            ("sube el brillo de la pantalla", .brillo(.subir)),
            ("sube un poco el brillo", .brillo(.subir)),
            ("baja el brillo", .brillo(.bajar)),
            ("bájame el brillo", .brillo(.bajar)),
            ("menos brillo", .brillo(.bajar)),
            ("reduce el brillo", .brillo(.bajar)),
            ("baja el brillo de la pantalla", .brillo(.bajar)),
            ("pon el brillo a cincuenta", .brillo(.fijar(50))),
            ("brillo de la pantalla al 70", .brillo(.fijar(70))),
            ("brillo al máximo", .brillo(.fijar(100))),
            ("brillo al 150", .brillo(.fijar(100))),
            ("brillo al 0", .brillo(.fijar(0))),
            ("modo oscuro", .modoOscuro(true)),
            ("ponme el modo oscuro", .modoOscuro(true)),
            ("cambia a modo oscuro", .modoOscuro(true)),
            ("pon el tema oscuro", .modoOscuro(true)),
            ("modo claro", .modoOscuro(false)),
            ("quita el modo oscuro", .modoOscuro(false)),
            ("desactiva el modo oscuro", .modoOscuro(false)),
            ("tema claro", .modoOscuro(false)),
            ("bloquea la pantalla", .bloquearPantalla),
            ("bloquear la pantalla", .bloquearPantalla),
            ("bloquea el mac", .bloquearPantalla),
            ("bloquea el ordenador", .bloquearPantalla),
            ("bloquea pantalla", .bloquearPantalla),
            ("mantén el mac despierto", .despierto(minutos: nil)),
            ("mantén despierto el mac", .despierto(minutos: nil)),
            ("que no se duerma el mac", .despierto(minutos: nil)),
            ("mantén el mac despierto 30 minutos", .despierto(minutos: 30)),
            ("mantén el mac despierto durante una hora", .despierto(minutos: 60)),
            ("deja el mac despierto 2 horas", .despierto(minutos: 120)),
            ("mantén el mac despierto media hora", .despierto(minutos: 30)),
            ("deja el mac despierto 999 horas", .despierto(minutos: 1440)),
            ("no molestar", .noMolestar),
            ("activa el modo no molestar", .noMolestar),
            ("modo concentración", .noMolestar),
        ]
        for (texto, ajuste) in casos {
            suite.expect(Asistente.interpretar(texto, atajos: .init()) == .acciones([.ajuste(ajuste)]),
                         "interpreta el ajuste completo: \(texto)")
        }
        for (palabra, numero) in [
            ("cero", 0), ("cinco", 5), ("diez", 10), ("quince", 15), ("veinte", 20),
            ("veinticinco", 25), ("treinta", 30), ("cuarenta", 40), ("cincuenta", 50),
            ("sesenta", 60), ("setenta", 70), ("ochenta", 80), ("noventa", 90),
            ("cien", 100), ("ciento", 100),
        ] {
            suite.expect(Asistente.interpretar("volumen al " + palabra, atajos: .init())
                         == .acciones([.ajuste(.volumen(.fijar(numero)))]), "entiende el número hablado: \(palabra)")
        }
    }

    private static func interpretaFicherosDelContrato(_ suite: TestSuite) {
        let casos: [(String, OrdenFichero)] = [
            ("enséñame lo último que descargué", .ultimaDescarga),
            ("muéstrame lo último que he descargado", .ultimaDescarga),
            ("abre lo último que descargué", .ultimaDescarga),
            ("ábreme la última descarga", .ultimaDescarga),
            ("lo último que descargué", .ultimaDescarga),
            ("última descarga", .ultimaDescarga),
            ("enséñame lo último que he bajado", .ultimaDescarga),
            ("busca el PDF de la nómina", .buscar(palabras: ["nomina"], tipo: "pdf")),
            ("búscame el archivo presupuesto cocina", .buscar(palabras: ["presupuesto", "cocina"], tipo: nil)),
            ("encuentra el documento de la hipoteca", .buscar(palabras: ["hipoteca"], tipo: nil)),
            ("¿Dónde está el PDF del CONTRATO?", .buscar(palabras: ["contrato"], tipo: "pdf")),
        ]
        for (texto, orden) in casos {
            suite.expect(Asistente.interpretar(texto, atajos: .init()) == .acciones([.fichero(orden)]),
                         "interpreta la orden de ficheros: \(texto)")
        }
        for (texto, nombre) in [
            ("abre Descargas", "descargas"), ("ábreme mis descargas", "descargas"),
            ("Ahora me descargas.", "descargas"), ("Abre me Descargas.", "descargas"),
            ("abre la carpeta de descargas", "descargas"), ("abre el escritorio", "escritorio"),
            ("enséñame documentos", "documentos"), ("abre la carpeta VanguardIA", "VanguardIA"),
        ] {
            let resultado = Asistente.interpretar(texto, atajos: .init())
            if case let .acciones(acciones) = resultado, acciones.count == 1,
               case let .fichero(.abrirCarpeta(recibido)) = acciones[0] {
                suite.expect(plegarNombre(recibido) == plegarNombre(nombre), "conserva el nombre permitido: \(texto)")
            } else {
                suite.expect(false, "reconoce una única carpeta: \(texto)")
            }
        }
        suite.expect(RutaAsistente.elegir("sube el volumen", atajos: .init(), appExiste: { _ in false })
                     == .local(.acciones([.ajuste(.volumen(.subir))])), "un ajuste va a la ruta local")
        suite.expect(RutaAsistente.elegir("busca el PDF de la nómina", atajos: .init(), appExiste: { _ in false })
                     == .local(.acciones([.fichero(.buscar(palabras: ["nomina"], tipo: "pdf"))])),
                     "la búsqueda de ficheros va a la ruta local")
    }

    private static func conservaAplicacionesGoogleYClaude(_ suite: TestSuite) {
        let pregunta = "El brillo de la pantalla me molesta, ¿qué hago?"
        let negativas = [
            pregunta, "el brillo de la pantalla me molesta", "qué hago", "cómo subo el volumen",
            "el volumen está muy alto", "baja a por el pan", "pon el volumen", "apaga el mac",
            "reinicia el mac", "cierra sesión", "suspende el mac", "mantén la calma",
        ]
        for texto in negativas {
            suite.expect(Asistente.interpretar(texto, atajos: .init()) == .nada, "no convierte una frase ajena en orden: \(texto)")
        }
        suite.expect(RutaAsistente.elegir(pregunta, atajos: .init(), appExiste: { _ in false }) == .claude,
                     "la pregunta sobre el brillo se contesta en Claude")
        for nombre in ["Música", "Notas"] {
            let resultado = Asistente.interpretar("abre " + nombre, atajos: .init())
            suite.expect(resultado == .acciones([.abrirApp(nombre)]), "conserva la apertura de la aplicación \(nombre)")
            if case let .acciones(acciones) = resultado {
                suite.expect(!acciones.contains { accion in
                    switch accion {
                    case .ajuste, .fichero: return true
                    default: return false
                    }
                }, "abrir \(nombre) no produce ajustes ni ficheros")
            }
        }
        suite.expect(Asistente.interpretar("busca recetas de pasta", atajos: .init())
                     == .acciones([.abrirWeb("https://www.google.com/search?q=recetas%20de%20pasta")]),
                     "las recetas siguen siendo una búsqueda de Google")
        suite.expect(Asistente.interpretar("busca en Google el PDF de X", atajos: .init())
                     == .acciones([.abrirWeb("https://www.google.com/search?q=el%20PDF%20de%20X")]),
                     "pedir Google explícitamente conserva la búsqueda web")
    }

    private static func volumenConPasoYLimites(_ suite: TestSuite) {
        let casos: [(CambioNivel, Double?, Int)] = [
            (.subir, 0.33, 43), (.subir, 0.336, 44), (.subir, 0.95, 100),
            (.bajar, 0.50, 40), (.bajar, 0.03, 0),
            (.fijar(150), nil, 100), (.fijar(-20), nil, 0), (.fijar(30), nil, 30),
        ]
        for (cambio, actual, esperado) in casos {
            let efectos = EfectosFingidos()
            efectos.volumenActual = actual
            suite.expect(AjustesPorVoz.aplicar(.volumen(cambio), con: efectos) == "Volumen al \(esperado) %",
                         "calcula el volumen con paso de diez y límites: \(cambio)")
            var llamadas: [String] = []
            switch cambio {
            case .subir, .bajar: llamadas.append("volumen()")
            case .fijar: break
            }
            llamadas.append("fijarVolumen(\(Double(esperado) / 100))")
            suite.expect(efectos.llamadas == llamadas, "lee solo si es relativo y escribe el volumen acotado: \(cambio)")
        }
    }

    private static func brilloConMinimoSeguro(_ suite: TestSuite) {
        let casos: [(CambioNivel, Double?, Int)] = [
            (.subir, 0.33, 43), (.subir, 0.336, 44), (.subir, 0.95, 100),
            (.bajar, 0.50, 40), (.bajar, 0.10, 5),
            (.fijar(0), nil, 5), (.fijar(-20), nil, 5), (.fijar(150), nil, 100), (.fijar(50), nil, 50),
        ]
        for (cambio, actual, esperado) in casos {
            let efectos = EfectosFingidos()
            efectos.brilloActual = actual
            suite.expect(AjustesPorVoz.aplicar(.brillo(cambio), con: efectos) == "Brillo al \(esperado) %",
                         "calcula el brillo con paso de diez y mínimo de cinco: \(cambio)")
            var llamadas: [String] = []
            switch cambio {
            case .subir, .bajar: llamadas.append("brillo()")
            case .fijar: break
            }
            llamadas.append("fijarBrillo(\(Double(esperado) / 100))")
            suite.expect(efectos.llamadas == llamadas, "lee solo si es relativo y escribe el brillo seguro: \(cambio)")
        }
    }

    private static func lecturasFallidasNoEscriben(_ suite: TestSuite) {
        for cambio in [CambioNivel.subir, .bajar] {
            let volumen = EfectosFingidos()
            suite.expect(AjustesPorVoz.aplicar(.volumen(cambio), con: volumen) == "No puedo leer el volumen de esta salida",
                         "explica que no se puede leer el volumen: \(cambio)")
            suite.expect(volumen.llamadas == ["volumen()"], "una lectura nil del volumen no escribe")
            let brillo = EfectosFingidos()
            suite.expect(AjustesPorVoz.aplicar(.brillo(cambio), con: brillo)
                         == "El brillo necesita el control de brillo de Openbar encendido", "explica la lectura nil del brillo")
            suite.expect(brillo.llamadas == ["brillo()"], "una lectura nil del brillo no escribe")
        }
    }

    private static func textosYArgumentosDeLosEfectos(_ suite: TestSuite) {
        let casos: [(AjusteSistema, String, String)] = [
            (.silenciar(true), "Sonido silenciado", "silenciar(true)"),
            (.silenciar(false), "Sonido activado", "silenciar(false)"),
            (.modoOscuro(true), "Modo oscuro", "fijarModoOscuro(true)"),
            (.modoOscuro(false), "Modo claro", "fijarModoOscuro(false)"),
            (.bloquearPantalla, "Pantalla bloqueada", "bloquearPantalla()"),
            (.despierto(minutos: nil), "Mac despierto", "mantenerDespierto(nil)"),
            (.despierto(minutos: 120), "Mac despierto 2 h", "mantenerDespierto(120)"),
            (.despierto(minutos: 45), "Mac despierto 45 min", "mantenerDespierto(45)"),
        ]
        for (ajuste, texto, llamada) in casos {
            let efectos = EfectosFingidos()
            suite.expect(AjustesPorVoz.aplicar(ajuste, con: efectos) == texto, "texto exacto del ajuste: \(ajuste)")
            suite.expect(efectos.llamadas == [llamada], "solo aplica el efecto pedido con su argumento: \(ajuste)")
        }
    }

    private static func comunicaFallosDeEscritura(_ suite: TestSuite) {
        let casos: [(AjusteSistema, String, [String])] = [
            (.volumen(.fijar(150)), "No puedo cambiar el volumen de esta salida", ["fijarVolumen(1.0)"]),
            (.volumen(.subir), "No puedo cambiar el volumen de esta salida", ["volumen()", "fijarVolumen(0.43)"]),
            (.brillo(.fijar(0)), "El brillo necesita el control de brillo de Openbar encendido", ["fijarBrillo(0.05)"]),
            (.brillo(.bajar), "El brillo necesita el control de brillo de Openbar encendido", ["brillo()", "fijarBrillo(0.05)"]),
            (.silenciar(true), "No puedo silenciar esta salida", ["silenciar(true)"]),
            (.silenciar(false), "No puedo silenciar esta salida", ["silenciar(false)"]),
            (.modoOscuro(true), "No he podido cambiar el aspecto", ["fijarModoOscuro(true)"]),
            (.modoOscuro(false), "No he podido cambiar el aspecto", ["fijarModoOscuro(false)"]),
            (.bloquearPantalla, "No he podido bloquear la pantalla", ["bloquearPantalla()"]),
            (.despierto(minutos: nil), "Mantener despierto está apagado en Openbar", ["mantenerDespierto(nil)"]),
            (.despierto(minutos: 120), "Mantener despierto está apagado en Openbar", ["mantenerDespierto(120)"]),
        ]
        for (ajuste, texto, llamadas) in casos {
            let efectos = EfectosFingidos()
            efectos.escrituraOK = false
            efectos.volumenActual = 0.33
            efectos.brilloActual = 0.10
            suite.expect(AjustesPorVoz.aplicar(ajuste, con: efectos) == texto, "explica el fallo de escritura: \(ajuste)")
            suite.expect(efectos.llamadas == llamadas, "el fallo conserva el argumento y no aplica otros efectos: \(ajuste)")
        }
    }

    private static func noMolestarSoloExplica(_ suite: TestSuite) {
        for escrituraOK in [true, false] {
            let efectos = EfectosFingidos()
            efectos.escrituraOK = escrituraOK
            suite.expect(AjustesPorVoz.aplicar(.noMolestar, con: efectos)
                         == "No molestar no tiene una vía fiable sin tocar la pantalla: actívalo en el Centro de control",
                         "no molestar devuelve la explicación literal")
            suite.expect(efectos.llamadas.isEmpty, "no molestar no lee ni escribe ningún efecto")
        }
    }

    private static func rutasDentroDeLaCasa(_ suite: TestSuite) {
        for ruta in [casa, casa + "/Documents/nomina.pdf", casa + "/Downloads/foto.jpg"] {
            suite.expect(FicherosPorVoz.rutaSegura(ruta, casa: casa) == ruta, "admite la ruta absoluta visible: \(ruta)")
        }
        suite.expect(FicherosPorVoz.rutaSegura(casa + "/Documents//nomina.pdf", casa: casa)
                     == casa + "/Documents/nomina.pdf", "devuelve la ruta estandarizada")
        for ruta in [
            "Documents/nomina.pdf", "~/Documents/nomina.pdf", "/Users/y/nomina.pdf", "/Users/xy/nomina.pdf",
            casa + "/../y/nomina.pdf", casa + "/Documents/../Documents/nomina.pdf",
            casa + "/.oculta/nomina.pdf", casa + "/Documents/.nomina.pdf",
            casa + "/Library/nomina.pdf", "~/Library/nomina.pdf", casa + "/library/nomina.pdf",
        ] {
            suite.expect(FicherosPorVoz.rutaSegura(ruta, casa: casa) == nil, "rechaza la ruta insegura: \(ruta)")
        }
    }

    private static func abreCarpetasConocidas(_ suite: TestSuite) {
        for (nombre, subcarpeta, etiqueta) in [
            ("DESCARGAS", "Downloads", "Descargas"), ("documentos", "Documents", "Documentos"),
            ("escritorio", "Desktop", "Escritorio"), ("imágenes", "Pictures", "Imágenes"),
            ("música", "Music", "Música"), ("películas", "Movies", "Películas"),
            ("videos", "Movies", "Películas"), ("inicio", "", "tu carpeta personal"),
        ] {
            let disco = DiscoFingido()
            let ruta = subcarpeta.isEmpty ? casa : casa + "/" + subcarpeta
            disco.directorios = [casa, ruta]
            suite.expect(FicherosPorVoz.ejecutar(.abrirCarpeta(nombre), disco: disco) == "Abro " + etiqueta,
                         "abre la carpeta conocida con su nombre para la caja: \(nombre)")
            suite.expect(disco.abiertos == [ruta], "abre la ruta conocida bajo la casa fingida: \(nombre)")
            comprobarAperturasSeguras(disco, suite)
        }
        let disco = DiscoFingido()
        disco.directorios = [casa + "/Downloads"]
        disco.abrirOK = false
        suite.expect(FicherosPorVoz.ejecutar(.abrirCarpeta("descargas"), disco: disco) == "No he podido abrir Descargas",
                     "comunica el fallo al abrir una carpeta conocida")
        suite.expect(disco.abiertos == [casa + "/Downloads"], "intenta abrir únicamente Descargas")
        comprobarAperturasSeguras(disco, suite)
    }

    private static func encuentraCarpetasPorNombre(_ suite: TestSuite) {
        for base in [casa, casa + "/Desktop", casa + "/Documents", casa + "/Downloads"] {
            let disco = DiscoFingido()
            let ruta = base + "/VánguardIA"
            disco.entradas[base] = ["VánguardIA"]
            disco.directorios = [casa, casa + "/Desktop", casa + "/Documents", casa + "/Downloads", ruta]
            suite.expect(FicherosPorVoz.ejecutar(.abrirCarpeta("vanguard ia"), disco: disco) == "Abro VánguardIA",
                         "encuentra por nombre plegado y sin espacios en \(base)")
            suite.expect(disco.abiertos == [ruta], "abre la carpeta encontrada y conserva su nombre en disco")
            comprobarAperturasSeguras(disco, suite)
        }
    }

    private static func rechazaCarpetasInexistentesYOcultas(_ suite: TestSuite) {
        let disco = DiscoFingido()
        disco.entradas[casa] = [".Secreta", "Proyecto.app", "Notas", "Library"]
        disco.directorios = [casa, casa + "/.Secreta", casa + "/Proyecto.app", casa + "/Library"]
        disco.paquetes = [casa + "/Proyecto.app"]
        for nombre in ["Inexistente", ".Secreta", "Proyecto.app", "Notas", "Library"] {
            suite.expect(FicherosPorVoz.ejecutar(.abrirCarpeta(nombre), disco: disco) == "No encuentro la carpeta " + nombre,
                         "no ofrece carpetas inexistentes, ocultas, paquetes ni Library: \(nombre)")
            suite.expect(disco.abiertos.isEmpty, "una carpeta no válida no se abre: \(nombre)")
        }
        comprobarAperturasSeguras(disco, suite)
    }

    private static func abreLaUltimaDescargaValida(_ suite: TestSuite) {
        let disco = DiscoFingido()
        let descargas = casa + "/Downloads"
        disco.directorios = [descargas]
        disco.entradas[descargas] = ["viejo.pdf", "sin-fecha.pdf", "recibo.PDF", "nuevo.crdownload", ".oculto.pdf", "nuevo.download", "nuevo.part"]
        disco.fechas = [
            descargas + "/viejo.pdf": Date(timeIntervalSince1970: 10),
            descargas + "/recibo.PDF": Date(timeIntervalSince1970: 20),
            descargas + "/nuevo.crdownload": Date(timeIntervalSince1970: 60),
            descargas + "/.oculto.pdf": Date(timeIntervalSince1970: 70),
            descargas + "/nuevo.download": Date(timeIntervalSince1970: 80),
            descargas + "/nuevo.part": Date(timeIntervalSince1970: 90),
        ]
        suite.expect(FicherosPorVoz.ejecutar(.ultimaDescarga, disco: disco) == "Abro recibo.PDF, lo último de Descargas",
                     "ignora descargas parciales y ocultas aunque sean más recientes; nil queda detrás")
        suite.expect(disco.abiertos == [descargas + "/recibo.PDF"], "abre el fichero abrible con extensión en mayúsculas")
        comprobarAperturasSeguras(disco, suite)
    }

    private static func muestraDescargasParaTiposNoAbribles(_ suite: TestSuite) {
        for nombre in ["instalador.dmg", "carpeta.pdf", "paquete.pdf"] {
            let disco = DiscoFingido()
            let descargas = casa + "/Downloads"
            let ruta = descargas + "/" + nombre
            disco.entradas[descargas] = [nombre]
            disco.directorios = [descargas]
            if nombre == "carpeta.pdf" { disco.directorios.insert(ruta) }
            if nombre == "paquete.pdf" { disco.paquetes.insert(ruta) }
            suite.expect(FicherosPorVoz.ejecutar(.ultimaDescarga, disco: disco) == "Lo último es \(nombre): abro Descargas",
                         "muestra la carpeta cuando lo último no es un fichero abrible: \(nombre)")
            suite.expect(disco.abiertos == [descargas], "no abre directamente instaladores, directorios ni paquetes")
            comprobarAperturasSeguras(disco, suite)
        }
    }

    private static func descargasVaciasYFallos(_ suite: TestSuite) {
        let casosVacios: [[String]] = [[], [".oculto.pdf", "a.crdownload", "b.download", "c.part"]]
        for nombres in casosVacios {
            let disco = DiscoFingido()
            disco.entradas[casa + "/Downloads"] = nombres
            suite.expect(FicherosPorVoz.ejecutar(.ultimaDescarga, disco: disco) == "Descargas está vacía",
                         "sin descargas elegibles devuelve el texto de carpeta vacía")
            suite.expect(disco.abiertos.isEmpty, "sin descargas elegibles no abre nada")
            comprobarAperturasSeguras(disco, suite)
        }
        for nombre in ["recibo.pdf", "instalador.dmg"] {
            let disco = DiscoFingido()
            let descargas = casa + "/Downloads"
            disco.entradas[descargas] = [nombre]
            disco.directorios = [descargas]
            disco.abrirOK = false
            suite.expect(FicherosPorVoz.ejecutar(.ultimaDescarga, disco: disco) == "No he podido abrir " + nombre,
                         "el fallo de apertura nombra la última descarga: \(nombre)")
            suite.expect(disco.abiertos == [nombre == "recibo.pdf" ? descargas + "/" + nombre : descargas],
                         "el fallo intenta únicamente el destino permitido")
            comprobarAperturasSeguras(disco, suite)
        }
    }

    private static func buscaElMasRecienteConAmbitosSeguros(_ suite: TestSuite) {
        let disco = DiscoFingido()
        disco.entradas[casa] = ["Documents", "Downloads", "Desktop", "Library", ".oculta", "Archivo.bundle", "nota.txt"]
        disco.directorios = Set([casa] + ["Documents", "Downloads", "Desktop", "Library", ".oculta", "Archivo.bundle"].map { casa + "/" + $0 })
        disco.paquetes = [casa + "/Archivo.bundle"]
        let validos = ["nomina-ago.pdf", "nomina-sep.pdf", "nomina-oct.pdf", "nomina-nov.pdf"].map { casa + "/Documents/" + $0 }
        let descartados = [
            "/Users/y/Documents/nomina.pdf", casa + "/Library/nomina.pdf",
            casa + "/Documents/../Documents/nomina.pdf", casa + "/Documents/node_modules/nomina.pdf",
            casa + "/Documents/.nomina.pdf", casa + "/Archivo.bundle/nomina.pdf", casa + "/Documents/nomina.png",
        ]
        for (indice, ruta) in validos.enumerated() {
            disco.fechas[ruta] = Date(timeIntervalSince1970: Double(indice + 1))
        }
        for ruta in descartados { disco.fechas[ruta] = Date(timeIntervalSince1970: 100) }
        disco.resultadosBusqueda = descartados + [validos[1], validos[3], validos[0], validos[2]]
        suite.expect(FicherosPorVoz.ejecutar(.buscar(palabras: ["nomina"], tipo: "pdf"), disco: disco)
                     == "Abro nomina-nov.pdf, el más reciente de 4 · también: nomina-oct.pdf, nomina-sep.pdf",
                     "abre el PDF más reciente y nombra solo los dos siguientes tras filtrar")
        suite.expect(disco.abiertos == [casa + "/Documents/nomina-nov.pdf"], "abre únicamente la nómina de noviembre")
        suite.expect(disco.ultimaExpresion == "kMDItemFSName == \"*nomina*\"cd", "usa la expresión de búsqueda del soporte compartido")
        suite.expect(Set(disco.ultimosAmbitos) == Set([casa + "/Documents", casa + "/Downloads", casa + "/Desktop"]),
                     "busca solo en los hijos visibles que son directorios y no paquetes")
        suite.expect(!disco.ultimosAmbitos.contains { ruta in
            ruta.split(separator: "/").contains { $0 == "Library" || $0.hasPrefix(".") }
        }, "los ámbitos no contienen Library ni rutas ocultas")
        suite.expect(disco.abiertos.allSatisfy { $0.hasPrefix(casa + "/") }, "ninguna apertura de búsqueda sale de /Users/x/")
        comprobarAperturasSeguras(disco, suite)
    }

    private static func busquedasVaciasYSinResultados(_ suite: TestSuite) {
        for (palabras, tipo, texto) in [
            ([String](), Optional<String>.none, "¿Qué busco?"),
            (["a"], Optional<String>.none, "No encuentro nada con «a»"),
            (["nomina"], Optional("pdf"), "No encuentro ningún PDF con «nomina»"),
            (["presupuesto", "cocina"], Optional<String>.none, "No encuentro ningún fichero con «presupuesto cocina»"),
        ] {
            let disco = DiscoFingido()
            disco.entradas[casa] = ["Documents"]
            disco.directorios = [casa + "/Documents"]
            suite.expect(FicherosPorVoz.ejecutar(.buscar(palabras: palabras, tipo: tipo), disco: disco) == texto,
                         "texto exacto al no obtener resultados: \(palabras)")
            if palabras.isEmpty || palabras == ["a"] {
                suite.expect(disco.ultimaExpresion == nil, "sin expresión válida no consulta el buscador")
            } else if palabras.count == 2 {
                suite.expect(disco.ultimaExpresion == "kMDItemFSName == \"*presupuesto*\"cd && kMDItemFSName == \"*cocina*\"cd",
                             "exige todas las palabras mediante la expresión compartida")
            }
            suite.expect(disco.abiertos.isEmpty, "sin resultados no abre nada")
            comprobarAperturasSeguras(disco, suite)
        }
        let disco = DiscoFingido()
        disco.resultadosBusqueda = ["/Users/y/nomina.pdf", casa + "/Library/nomina.pdf"]
        suite.expect(FicherosPorVoz.ejecutar(.buscar(palabras: ["nomina"], tipo: "pdf"), disco: disco)
                     == "No encuentro ningún PDF con «nomina»", "los resultados inseguros cuentan como ningún resultado")
        suite.expect(disco.abiertos.isEmpty, "nunca abre resultados ajenos a la casa o de Library")
        comprobarAperturasSeguras(disco, suite)
    }

    private static func busquedasNoAbriblesYFallos(_ suite: TestSuite) {
        for (nombre, directorio, paquete) in [
            ("instalador.dmg", false, false), ("carpeta.pdf", true, false), ("paquete.pdf", false, true),
        ] {
            let disco = DiscoFingido()
            let carpeta = casa + "/Documents"
            let ruta = carpeta + "/" + nombre
            disco.entradas[casa] = ["Documents"]
            disco.directorios = [carpeta]
            if directorio { disco.directorios.insert(ruta) }
            if paquete { disco.paquetes.insert(ruta) }
            disco.resultadosBusqueda = [ruta]
            suite.expect(FicherosPorVoz.ejecutar(.buscar(palabras: ["archivo"], tipo: nil), disco: disco)
                         == "Abro la carpeta de " + nombre, "un resultado no abrible se muestra en su carpeta: \(nombre)")
            suite.expect(disco.abiertos == [carpeta], "abre solo la carpeta del resultado no abrible")
            comprobarAperturasSeguras(disco, suite)
        }
        for nombre in ["nomina.pdf", "instalador.dmg"] {
            let disco = DiscoFingido()
            let carpeta = casa + "/Documents"
            disco.entradas[casa] = ["Documents"]
            disco.directorios = [carpeta]
            disco.resultadosBusqueda = [carpeta + "/" + nombre]
            disco.abrirOK = false
            suite.expect(FicherosPorVoz.ejecutar(.buscar(palabras: ["archivo"], tipo: nil), disco: disco)
                         == "No he podido abrir " + nombre, "comunica el fallo de apertura del resultado: \(nombre)")
            suite.expect(disco.abiertos == [nombre == "nomina.pdf" ? carpeta + "/" + nombre : carpeta],
                         "intenta solo el fichero abrible o su carpeta")
            comprobarAperturasSeguras(disco, suite)
        }
    }

    private static func plegarNombre(_ nombre: String) -> String {
        nombre.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es"))
    }

    private static func comprobarAperturasSeguras(_ disco: DiscoFingido, _ suite: TestSuite) {
        suite.expect(disco.abiertos.allSatisfy { ruta in
            (ruta == casa || ruta.hasPrefix(casa + "/"))
                && !ruta.split(separator: "/").contains { $0.hasPrefix(".") }
                && ruta != casa + "/Library" && !ruta.hasPrefix(casa + "/Library/")
        }, "todas las aperturas quedan en la casa fingida, fuera de rutas ocultas, .. y Library")
    }
}

final class EfectosFingidos: EfectosSistema {
    var llamadas: [String] = []
    var volumenActual: Double?
    var brilloActual: Double?
    var escrituraOK = true

    func volumen() -> Double? {
        llamadas.append("volumen()")
        return volumenActual
    }

    func fijarVolumen(_ nivel: Double) -> Bool {
        llamadas.append("fijarVolumen(\(nivel))")
        return escrituraOK
    }

    func silenciar(_ silencio: Bool) -> Bool {
        llamadas.append("silenciar(\(silencio))")
        return escrituraOK
    }

    func brillo() -> Double? {
        llamadas.append("brillo()")
        return brilloActual
    }

    func fijarBrillo(_ nivel: Double) -> Bool {
        llamadas.append("fijarBrillo(\(nivel))")
        return escrituraOK
    }

    func fijarModoOscuro(_ oscuro: Bool) -> Bool {
        llamadas.append("fijarModoOscuro(\(oscuro))")
        return escrituraOK
    }

    func bloquearPantalla() -> Bool {
        llamadas.append("bloquearPantalla()")
        return escrituraOK
    }

    func mantenerDespierto(minutos: Int?) -> Bool {
        llamadas.append("mantenerDespierto(\(minutos.map { String($0) } ?? "nil"))")
        return escrituraOK
    }
}

final class DiscoFingido: DiscoFicheros {
    let casa = "/Users/x"
    var entradas: [String: [String]] = [:]
    var directorios: Set<String> = []
    var paquetes: Set<String> = []
    var fechas: [String: Date] = [:]
    var resultadosBusqueda: [String] = []
    var abrirOK = true
    var llamadas: [String] = []
    var abiertos: [String] = []
    var ultimaExpresion: String?
    var ultimosAmbitos: [String] = []

    func nombres(en directorio: String) -> [String] {
        llamadas.append("nombres(en: \(directorio))")
        return entradas[directorio] ?? []
    }

    func esDirectorio(_ ruta: String) -> Bool {
        llamadas.append("esDirectorio(\(ruta))")
        return directorios.contains(ruta)
    }

    func esPaquete(_ ruta: String) -> Bool {
        llamadas.append("esPaquete(\(ruta))")
        return paquetes.contains(ruta)
    }

    func fecha(_ ruta: String) -> Date? {
        llamadas.append("fecha(\(ruta))")
        return fechas[ruta]
    }

    func buscar(expresion: String, en ambitos: [String]) -> [String] {
        llamadas.append("buscar(expresion: \(expresion), en: \(ambitos))")
        ultimaExpresion = expresion
        ultimosAmbitos = ambitos
        return resultadosBusqueda
    }

    func abrir(_ ruta: String) -> Bool {
        llamadas.append("abrir(\(ruta))")
        abiertos.append(ruta)
        return abrirOK
    }
}
