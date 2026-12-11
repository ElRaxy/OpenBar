// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import CoreGraphics
import Foundation

enum AssistantHandsTests {
    static func run(_ suite: TestSuite) {
        suite.run("assistant: manosFrases") { manosFrases(suite) }
        suite.run("assistant: manosQueNoSonOrden") { manosQueNoSonOrden(suite) }
        suite.run("assistant: manosElegirDelante") { manosElegirDelante(suite) }
        suite.run("assistant: manosElegirBoton") { manosElegirBoton(suite) }
        suite.run("assistant: manosDelicados") { manosDelicados(suite) }
        suite.run("assistant: manosElegirCampo") { manosElegirCampo(suite) }
        suite.run("assistant: manosPreguntas") { manosPreguntas(suite) }
        suite.run("assistant: manosLector") { manosLector(suite) }
        suite.run("assistant: manosSiActuaUnaVez") { manosSiActuaUnaVez(suite) }
        suite.run("assistant: manosNoNoHaceNada") { manosNoNoHaceNada(suite) }
        suite.run("assistant: manosPlazo") { manosPlazo(suite) }
        suite.run("assistant: manosIslaCerrada") { manosIslaCerrada(suite) }
        suite.run("assistant: manosSustituida") { manosSustituida(suite) }
        suite.run("assistant: manosControlCambiado") { manosControlCambiado(suite) }
        suite.run("assistant: manosCompuesta") { manosCompuesta(suite) }
        suite.run("assistant: manosEscribirEntero") { manosEscribirEntero(suite) }
        suite.run("assistant: manosAtajoVuelveAPreguntar") { manosAtajoVuelveAPreguntar(suite) }
    }

    static func manosFrases(_ suite: TestSuite) {
        let frases: [(String, PeticionManos)] = [
            ("Pulsa Enviar en WhatsApp", .init(app: .app("whatsapp"), pulsar: "Enviar")),
            ("dale a Enviar", .init(app: .delante, pulsar: "Enviar")),
            ("dale al botón de enviar", .init(app: .delante, pulsar: "enviar")),
            ("haz clic en Guardar en Pages", .init(app: .app("pages"), pulsar: "Guardar")),
            ("pulsa el botón Aceptar", .init(app: .delante, pulsar: "Aceptar")),
            ("escribe hola en Notas", .init(app: .app("notas"), escribir: "hola", escribirEntero: "hola en Notas")),
            ("Escribe Hola, ¿qué tal? en esta ventana",
             .init(app: .delante, escribir: "Hola, ¿qué tal?", escribirEntero: "Hola, ¿qué tal? en esta ventana")),
            ("escribe pan, leche y huevos", .init(app: .delante, escribir: "pan, leche y huevos")),
            ("escribe hola y pulsa enviar en WhatsApp", .init(app: .app("whatsapp"), escribir: "hola", pulsar: "enviar")),
            ("escribe hola en WhatsApp y dale a Enviar", .init(app: .app("whatsapp"), escribir: "hola", pulsar: "Enviar")),
            ("teclea \"buenos días\"", .init(app: .delante, escribir: "buenos días")),
            ("pulsa F para pagar respetos", .init(app: .delante, pulsar: "F para pagar respetos"))
        ]
        for (frase, esperada) in frases {
            suite.expect(OrdenManos.leer(frase) == esperada, "lee la petición completa de «\(frase)» conservando su texto")
        }
        let partes: [(String, String, PeticionManos)] = [
            ("abre Notas y escribe hola", "abre Notas", .init(app: .delante, escribir: "hola")),
            ("abre Notas y escribe pan y leche", "abre Notas", .init(app: .delante, escribir: "pan y leche")),
            ("oye, pulsa enviar", "oye", .init(app: .delante, pulsar: "enviar")),
            ("escribe hola y pulsa enviar", "", .init(app: .delante, escribir: "hola", pulsar: "enviar"))
        ]
        for (frase, antes, esperada) in partes {
            let partida = OrdenManos.partir(frase)
            suite.expect(partida?.antes == antes && partida?.peticion == esperada,
                         "parte «\(frase)» en el límite de orden y conserva todo lo que sigue")
        }
        for frase in ["pon Chrome a la izquierda", "abre Notas"] {
            suite.expect(OrdenManos.partir(frase) == nil, "no encuentra una orden de manos dentro de «\(frase)»")
        }
        for verbo in ["pulsa", "pulse", "presiona", "aprieta", "dale a", "dale al", "haz clic en", "haz click en",
                      "haz clic sobre", "haz click sobre", "clica en", "clica", "clic en", "click en"] {
            suite.expect(OrdenManos.leer("\(verbo) Aceptar") == .init(app: .delante, pulsar: "Aceptar"),
                         "reconoce el verbo de pulsar «\(verbo)»")
        }
        for prefijo in ["el botón de", "el botón", "al botón de", "al botón", "botón de", "botón", "el", "la"] {
            suite.expect(OrdenManos.leer("pulsa \(prefijo) Aceptar") == .init(app: .delante, pulsar: "Aceptar"),
                         "quita el prefijo «\(prefijo)» de la etiqueta pedida")
        }
        for verbo in ["escribe", "escribir", "teclea"] {
            suite.expect(OrdenManos.leer("\(verbo) Buenos días") == .init(app: .delante, escribir: "Buenos días"),
                         "reconoce «\(verbo)» sin perder mayúsculas ni tildes")
        }
        for conector in ["en la app", "en la aplicación", "en la aplicacion", "en la ventana de"] {
            suite.expect(OrdenManos.leer("pulsa Enviar \(conector) WhatsApp") ==
                    .init(app: .app("whatsapp"), pulsar: "Enviar"), "reconoce el destino con «\(conector)»")
        }
        for comillas in [("\"", "\""), ("“", "”"), ("«", "»"), ("'", "'")] {
            suite.expect(OrdenManos.leer("  ¡PULSA \(comillas.0)Sí\(comillas.1)!  ") ==
                    .init(app: .delante, pulsar: "Sí"), "quita comillas y puntuación exterior sin plegar la etiqueta «Sí»")
        }
        suite.expect(OrdenManos.leer("escribe café en casa en Notas") ==
                .init(app: .app("notas"), escribir: "café en casa", escribirEntero: "café en casa en Notas"),
                     "la última aparición de «en» determina la app y conserva el texto entero")
        suite.expect(OrdenManos.leer("escribe hola en WhatsApp y pulsa enviar en WhatsApp") ==
                .init(app: .app("whatsapp"), escribir: "hola", pulsar: "enviar"),
                     "una compuesta admite la misma app en ambos trozos sin alternativa de texto entero")
        suite.expect(OrdenManos.leer("escribe hola y pulsa aceptar y pulsa enviar") ==
                .init(app: .delante, escribir: "hola y pulsa aceptar", pulsar: "enviar"),
                     "la compuesta se divide por el último conector seguido de un verbo de pulsar")
        suite.expect(Asistente.interpretar("Pulsa Enviar en WhatsApp", atajos: .init()) ==
                .acciones([.manos(.init(app: .app("whatsapp"), pulsar: "Enviar"))]),
                     "el intérprete enruta la orden de pulsar a manos")
        suite.expect(Asistente.interpretar("escribe hola y pulsa enviar en WhatsApp", atajos: .init()) ==
                .acciones([.manos(.init(app: .app("whatsapp"), escribir: "hola", pulsar: "enviar"))]),
                     "el intérprete conserva la compuesta como una sola petición")
        suite.expect(Asistente.interpretar("abre Notas y escribe hola", atajos: .init()) ==
                .acciones([.abrirApp("Notas"), .manos(.init(app: .app("Notas"), escribir: "hola"))]),
                     "la orden de escribir hereda la app recién abierta y respeta el orden de acciones")
        suite.expect(Asistente.interpretar("Oye, pulsa enviar, por favor", atajos: .init()) ==
                .acciones([.manos(.init(app: .delante, pulsar: "enviar"))]),
                     "el intérprete quita las coletillas de la orden de pulsar")
        suite.expect(Asistente.interpretar("cómo se escribe hipopótamo", atajos: .init()) == .nada,
                     "el intérprete no convierte una pregunta de ortografía en una orden")
    }

    static func manosQueNoSonOrden(_ suite: TestSuite) {
        for frase in ["cómo se escribe hipopótamo", "qué pulso para salir", "la tecla que pulso no va",
                      "escribe un poema sobre el mar", "escríbeme un correo para Juan", "escribeme un correo",
                      "pulsa", "escribe", "dale a", "", "pulsa \"\"", "escribe ''",
                      "pulsa uno dos tres cuatro cinco seis siete",
                      "escribe hola en Notas y pulsa enviar en WhatsApp"] {
            suite.expect(OrdenManos.leer(frase) == nil, "no interpreta como orden de manos «\(frase)»")
        }
        for inicio in ["un", "una", "unos", "unas", "algo", "sobre", "me", "nos", "le", "les", "te"] {
            suite.expect(OrdenManos.leer("escribe \(inicio) mensaje") == nil,
                         "deja para redactar el texto que empieza por «\(inicio)»")
        }
        for frase in ["abre Notas", "pon Chrome a la izquierda", "reescribe hola", "di que pulsa enviar"] {
            suite.expect(OrdenManos.partir(frase) == nil, "solo parte órdenes de manos al principio de una parte: «\(frase)»")
        }
    }

    static func manosElegirDelante(_ suite: TestSuite) {
        suite.expect(ManosPorVoz.elegirDelante(delante: 2, recientes: [3], abiertas: [2, 3], propio: 1) == 2,
                     "elige la app de delante cuando está abierta y no es Openbar")
        suite.expect(ManosPorVoz.elegirDelante(delante: 1, recientes: [9, 1, 3, 2], abiertas: [1, 2, 3], propio: 1) == 3,
                     "con Openbar delante salta la reciente cerrada y el propio proceso")
        suite.expect(ManosPorVoz.elegirDelante(delante: nil, recientes: [3, 2], abiertas: [2, 3], propio: 1) == 3,
                     "sin app delante elige la primera reciente abierta")
        suite.expect(ManosPorVoz.elegirDelante(delante: nil, recientes: [1, 9], abiertas: [1], propio: 1) == nil,
                     "sin candidatas nunca elige Openbar ni una app cerrada")
    }

    static func manosElegirBoton(_ suite: TestSuite) {
        let peticion = PeticionManos(app: .delante, pulsar: "enviar")
        let exacto = ManosPorVoz.planificar(peticion, lectura: lectura([
            control(0, etiqueta: "Enviar mensaje"), control(1, etiqueta: "Enviar")
        ]))
        if case let .plan(plan) = exacto {
            suite.expect(plan.boton == 1 && plan.etiquetaBoton == "Enviar", "la exacta gana y guarda la etiqueta real de la app")
            suite.expect(plan.huellaBoton == HuellaControl(rol: "AXButton", subrol: nil, etiqueta: "Enviar", marco: marco),
                         "la huella conserva rol, subrol, etiqueta y marco del botón elegido")
            suite.expect(plan.pregunta == "¿Pulso \"Enviar\" en WhatsApp?", "pregunta usando la etiqueta real de la app")
        } else { suite.expect(false, "la coincidencia exacta produce un plan") }
        for (pedido, etiqueta) in [("guardar", "Guardar…"), ("SI", "Sí")] {
            if case let .plan(plan) = ManosPorVoz.planificar(.init(app: .delante, pulsar: pedido),
                                                          lectura: lectura([control(0, etiqueta: etiqueta)])) {
                suite.expect(plan.boton == 0 && plan.etiquetaBoton == etiqueta,
                             "compara «\(pedido)» sin tildes ni puntuación y conserva «\(etiqueta)»")
            } else { suite.expect(false, "la etiqueta plegada «\(etiqueta)» produce un plan") }
        }
        if case let .plan(plan) = ManosPorVoz.planificar(peticion, lectura: lectura([control(0, etiqueta: "Enviar mensaje")])) {
            suite.expect(plan.boton == 0 && plan.etiquetaBoton == "Enviar mensaje", "sin exacta admite palabras enteras contenidas")
        } else { suite.expect(false, "una coincidencia por palabras enteras produce un plan") }
        suite.expect(ManosPorVoz.planificar(peticion, lectura: lectura([control(0), control(1)])) ==
                .fallo("Hay 2 botones \"enviar\" en WhatsApp: no pulso ninguno"), "dos botones exactos producen el fallo ambiguo literal")
        suite.expect(ManosPorVoz.planificar(peticion, lectura: lectura([control(0, etiqueta: "Reenviar")])) ==
                .fallo("No veo ningún botón \"enviar\" en WhatsApp: no hago nada"), "no confunde una subcadena con una palabra entera")
        suite.expect(ManosPorVoz.planificar(.init(app: .delante, pulsar: "ir"), lectura: lectura([control(0, etiqueta: "Ir ahora")])) ==
                .fallo("No veo ningún botón \"ir\" en WhatsApp: no hago nada"), "un pedido de dos letras exige coincidencia exacta")
        suite.expect(ManosPorVoz.planificar(peticion, lectura: lectura([control(0, habilitado: false)])) ==
                .fallo("El botón \"Enviar\" está desactivado en WhatsApp"), "rechaza el botón desactivado con su etiqueta real")
        suite.expect(ManosPorVoz.planificar(peticion, lectura: lectura([control(0, acciones: [])])) ==
                .fallo("WhatsApp no deja pulsar \"Enviar\" sin ponerla delante: no lo hago"), "rechaza un botón sin AXPress")
        suite.expect(ManosPorVoz.planificar(peticion, lectura: lectura([control(0, enDialogoSeguro: true)])) ==
                .fallo("Es un diálogo de contraseña: no toco nada"), "rechaza botones de un diálogo de contraseña")
        for controles in [[], [control(0)]] {
            suite.expect(ManosPorVoz.planificar(peticion, lectura: lectura(controles, incompleta: true)) ==
                    .fallo("WhatsApp tiene demasiados controles para leerlos enteros: no pulso nada"),
                         "una lectura incompleta impide pulsar aunque encuentre un candidato único")
        }
        suite.expect(ManosPorVoz.planificar(.init(app: .delante), lectura: lectura([])) ==
                .fallo("No sé qué pulsar ni qué escribir"), "una petición sin texto ni botón no produce plan")
        suite.expect(ManosPorVoz.planificar(.init(app: .delante, pulsar: "!?"), lectura: lectura([])) ==
                .fallo("No sé qué pulsar ni qué escribir"), "una etiqueta vacía tras plegar no produce plan")
    }

    static func manosDelicados(_ suite: TestSuite) {
        for etiqueta in ["Eliminar", "Vaciar papelera", "Pagar ahora", "Comprar", "Delete", "Cerrar sesión"] {
            suite.expect(ManosPorVoz.esDelicado(etiqueta), "«\(etiqueta)» requiere aviso fuerte")
            if case let .plan(plan) = ManosPorVoz.planificar(.init(app: .delante, pulsar: etiqueta),
                                                          lectura: lectura([control(0, etiqueta: etiqueta)])) {
                suite.expect(plan.delicado, "el plan conserva el aviso fuerte de «\(etiqueta)»")
            } else { suite.expect(false, "el botón delicado «\(etiqueta)» sigue requiriendo un plan confirmable") }
        }
        for etiqueta in ["Enviar", "Aceptar", "Guardar", "Formato"] {
            suite.expect(!ManosPorVoz.esDelicado(etiqueta), "«\(etiqueta)» no coincide con una palabra delicada entera")
            if case let .plan(plan) = ManosPorVoz.planificar(.init(app: .delante, pulsar: etiqueta),
                                                          lectura: lectura([control(0, etiqueta: etiqueta)])) {
                suite.expect(!plan.delicado, "el plan no marca «\(etiqueta)» como delicado")
            } else { suite.expect(false, "el botón normal «\(etiqueta)» produce un plan") }
        }
    }

    static func manosElegirCampo(_ suite: TestSuite) {
        let peticion = PeticionManos(app: .delante, escribir: "mundo")
        let campos = [campo(0), campo(1, enfocado: true)]
        if case let .plan(plan) = ManosPorVoz.planificar(peticion, lectura: lectura(campos)) {
            suite.expect(plan.campo == 1 && plan.modo == .insertar, "el campo enfocado gana y usa la selección editable")
            suite.expect(plan.huellaCampo == HuellaControl(rol: "AXTextField", subrol: nil, etiqueta: "Mensaje", marco: marco),
                         "el plan guarda la huella del campo elegido")
        } else { suite.expect(false, "un campo enfocado entre varios permite escribir") }
        suite.expect(ManosPorVoz.planificar(peticion, lectura: lectura([
            campo(0), campo(1, subrol: "AXSecureTextField", enfocado: true)
        ])) == .fallo("No escribo en campos de contraseña"), "el enfocado seguro impide usar otro campo normal")
        suite.expect(ManosPorVoz.esSeguro(campo(0, etiqueta: "Contraseña")), "la etiqueta Contraseña convierte el campo de texto en seguro")
        suite.expect(ManosPorVoz.esSeguro(control(0, rol: "AXSecureTextField")), "el rol AXSecureTextField es seguro sin subrol")
        suite.expect(!ManosPorVoz.esSeguro(campo(0, etiqueta: "Opinión")), "una pista secreta debe coincidir como palabra entera")
        suite.expect(ManosPorVoz.planificar(peticion, lectura: lectura([campo(0, etiqueta: "Contraseña")])) ==
                .fallo("No escribo en campos de contraseña"), "con solo un campo de contraseña no se escribe")
        if case let .plan(plan) = ManosPorVoz.planificar(peticion, lectura: lectura([campo(0)])) {
            suite.expect(plan.campo == 0 && plan.modo == .insertar, "sin foco elige el único campo no seguro")
        } else { suite.expect(false, "un único campo normal permite escribir sin foco") }
        suite.expect(ManosPorVoz.planificar(peticion, lectura: lectura([campo(0), campo(1)])) ==
                .fallo("Hay varios sitios donde escribir en WhatsApp: pon el cursor en uno y vuelve a pedírmelo"),
                     "varios campos sin foco piden colocar el cursor")
        suite.expect(ManosPorVoz.planificar(peticion, lectura: lectura([control(0)])) ==
                .fallo("No veo dónde escribir en WhatsApp"), "los botones no cuentan como campos de escritura")
        suite.expect(ManosPorVoz.planificar(peticion, lectura: lectura([campo(0, enDialogoSeguro: true)])) ==
                .fallo("Es un diálogo de contraseña: no toco nada"), "un campo normal dentro del diálogo seguro no se toca")
        if case let .plan(plan) = ManosPorVoz.planificar(peticion, lectura: lectura([
            campo(0, valor: "hola ", valorEditable: true, seleccionEditable: false)
        ])) {
            suite.expect(plan.modo == .fijarValor("hola mundo") && plan.texto == "mundo",
                         "sin selección editable concatena el valor anterior y conserva el texto pedido")
        } else { suite.expect(false, "el valor editable permite planificar la escritura completa") }
        suite.expect(ManosPorVoz.planificar(peticion, lectura: lectura([
            campo(0, valorEditable: false, seleccionEditable: false)
        ])) == .fallo("WhatsApp no deja escribir ahí sin ponerla delante: no lo hago"), "rechaza un campo sin atributos editables")
        let quinientos = String(repeating: "á", count: 500)
        if case let .plan(plan) = ManosPorVoz.planificar(.init(app: .delante, escribir: quinientos), lectura: lectura([campo(0)])) {
            suite.expect(plan.texto == quinientos, "acepta exactamente 500 caracteres de texto")
        } else { suite.expect(false, "el límite de 500 caracteres es inclusivo") }
        suite.expect(ManosPorVoz.planificar(.init(app: .delante, escribir: quinientos + "á"), lectura: lectura([])) ==
                .fallo("Es demasiado texto para escribirlo de una vez (máximo 500 caracteres)"),
                     "501 caracteres fallan antes de buscar un campo")
        suite.expect(OrdenManos.leer("escribe " + quinientos + "á") == .init(app: .delante, escribir: quinientos + "á"),
                     "el lector de frases deja que el plan rechace el texto demasiado largo")
        suite.expect(ManosPorVoz.planificar(.init(app: .delante, escribir: " \n "), lectura: lectura([])) ==
                .fallo("No sé qué pulsar ni qué escribir"), "un texto vacío después de quitar espacios no produce plan")
        if case let .plan(plan) = ManosPorVoz.planificar(.init(app: .delante, escribir: "  mundo \n"), lectura: lectura([campo(0)])) {
            suite.expect(plan.texto == "mundo", "el plan quita los espacios exteriores del texto")
        } else { suite.expect(false, "un texto no vacío con espacios exteriores permite planificar") }
    }

    static func manosPreguntas(_ suite: TestSuite) {
        suite.expect(MensajeManos.pregunta(texto: "hola", boton: nil, app: "WhatsApp") == "¿Escribo \"hola\" en WhatsApp?",
                     "la pregunta de solo escritura conserva el texto literal")
        suite.expect(MensajeManos.pregunta(texto: nil, boton: "Enviar", app: "WhatsApp") == "¿Pulso \"Enviar\" en WhatsApp?",
                     "la pregunta de solo pulsación conserva el texto literal")
        suite.expect(MensajeManos.pregunta(texto: "hola", boton: "Enviar", app: "WhatsApp") ==
                "¿Escribo \"hola\" y pulso \"Enviar\" en WhatsApp?", "la pregunta compuesta conserva el texto literal")
        suite.expect(MensajeManos.hecho(texto: "hola", boton: nil, app: "WhatsApp") == "Escrito \"hola\" en WhatsApp",
                     "el resultado de escritura conserva el texto literal")
        suite.expect(MensajeManos.hecho(texto: nil, boton: "Enviar", app: "WhatsApp") == "Pulsado \"Enviar\" en WhatsApp",
                     "el resultado de pulsación conserva el texto literal")
        suite.expect(MensajeManos.hecho(texto: "hola", boton: "Enviar", app: "WhatsApp") ==
                "Escrito \"hola\" y pulsado \"Enviar\" en WhatsApp", "el resultado compuesto conserva el texto literal")
        let sesenta = String(repeating: "ñ", count: 60)
        suite.expect(MensajeManos.vista(sesenta) == sesenta, "la vista de 60 caracteres no añade puntos suspensivos")
        suite.expect(MensajeManos.vista(sesenta + "á") == sesenta + "…", "la vista de 61 caracteres muestra los primeros 60 y una elipsis")
        suite.expect(MensajeManos.sinPermiso ==
                "Para pulsar y escribir en apps necesito el permiso de Accesibilidad: Ajustes del Sistema › Privacidad y seguridad › Accesibilidad",
                     "el mensaje de permiso mantiene la ruta literal de los ajustes")
        suite.expect(MensajeManos.noEncuentro("casa") == "No hay ninguna app abierta que se llame \"casa\"",
                     "la app ausente se cita con comillas rectas")
        suite.expect(MensajeManos.ambigua("editor", ["A", "B", "C"]) == "\"editor\" puede ser A, B o C: no toco nada",
                     "la ambigüedad enumera tres apps con coma y conjunción final")
        suite.expect(MensajeManos.ambigua("editor", ["A", "B"]) == "\"editor\" puede ser A o B: no toco nada",
                     "la ambigüedad de dos apps usa la conjunción sin coma")
        suite.expect(MensajeManos.sinVentana("WhatsApp") == "WhatsApp no tiene ninguna ventana abierta",
                     "la ausencia de ventana usa el texto literal del contrato")
    }

    static func manosLector(_ suite: TestSuite) {
        var acceso = AccesoManosFalso()
        acceso.descendientes = [0: [1, 2, 5], 2: [3, 4]]
        acceso.atributos = [
            0: ["AXRole": "AXWindow"],
            1: ["AXRole": "AXButton", "AXTitle": "  Enviar \n", "AXValue": "no es texto"],
            2: ["AXRole": "AXSheet"],
            3: ["AXRole": "AXTextField", "AXSubrole": "AXSecureTextField", "AXTitle": "Clave", "AXValue": "secreto"],
            4: ["AXRole": "AXButton", "AXTitle": "  ", "AXDescription": " Aceptar "],
            5: ["AXRole": "AXTextArea", "AXDescription": " ", "AXPlaceholderValue": " Mensaje ", "AXValue": "hola"],
            6: ["AXRole": "AXSearchField", "AXValue": "buscar"]
        ]
        acceso.accionesPorElemento = [1: ["AXPress"], 4: ["AXPress"]]
        acceso.marcos = [1: marco]
        acceso.habilitados = [1: false]
        acceso.editables = [1: ["AXValue": true, "AXSelectedText": true],
                            5: ["AXValue": true, "AXSelectedText": true]]
        let leida = LectorManos.leer(acceso, ventana: 0, enfocado: 5)
        suite.expect(leida.elementos == [1, 3, 4, 5], "el lector recorre en profundidad y conserva botones y campos en orden")
        suite.expect(leida.controles.map(\.indice) == [0, 1, 2, 3], "cada índice apunta al mismo elemento de la lectura")
        suite.expect(leida.controles.map(\.etiqueta) == ["Enviar", "Clave", "Aceptar", "Mensaje"],
                     "las etiquetas usan título, descripción y marcador recortados por prioridad")
        suite.expect(leida.controles.map(\.enDialogoSeguro) == [false, true, true, false],
                     "un seguro dentro de una hoja marca solo los controles de esa hoja")
        suite.expect(leida.controles.map(\.enfocado) == [false, false, false, true], "el foco se compara con el elemento del árbol")
        suite.expect(leida.controles.map(\.valor) == [nil, nil, nil, "hola"], "solo se leen valores de campos de texto no seguros")
        suite.expect(!leida.incompleta, "un árbol pequeño se lee entero")
        if let boton = leida.controles.first, let texto = leida.controles.last {
            suite.expect(boton.marco == marco && !boton.habilitado && boton.acciones == ["AXPress"],
                         "el lector conserva marco, habilitación y acciones del acceso")
            suite.expect(!boton.valorEditable && !boton.seleccionEditable && texto.valorEditable && texto.seleccionEditable,
                         "los atributos editables solo se consultan para roles de texto")
        } else { suite.expect(false, "la lectura conserva el botón y el campo exterior") }
        let conFocoExterior = LectorManos.leer(acceso, ventana: 0, enfocado: 6)
        suite.expect(conFocoExterior.elementos == [1, 3, 4, 5, 6], "el campo enfocado fuera del árbol se añade al final")
        suite.expect(conFocoExterior.controles.last?.indice == 4 && conFocoExterior.controles.last?.enfocado == true &&
                     conFocoExterior.controles.last?.enDialogoSeguro == false, "el foco añadido conserva índice y seguridad de la ventana")
        suite.expect(LectorManos.leer(acceso, ventana: 0, enfocado: 5).elementos == [1, 3, 4, 5],
                     "un foco ya recorrido no se añade por duplicado")
        acceso.descendientes[0] = [1, 2, 5, 7, 8]
        acceso.descendientes[8] = [9]
        acceso.atributos[7] = ["AXRole": "AXSecureTextField", "AXValue": "secreto exterior"]
        acceso.atributos[8] = ["AXRole": "AXSheet"]
        acceso.atributos[9] = ["AXRole": "AXButton"]
        let ventanaSegura = LectorManos.leer(acceso, ventana: 0, enfocado: 6)
        suite.expect(ventanaSegura.elementos == [1, 3, 4, 5, 7, 9, 6], "el árbol con dos hojas conserva el orden y añade el foco exterior")
        suite.expect(ventanaSegura.controles.map(\.enDialogoSeguro) == [true, true, true, true, true, false, true],
                     "el seguro exterior marca la ventana y el foco añadido, pero respeta la hoja sin seguro")
        var muchos = AccesoManosFalso()
        muchos.descendientes[0] = Array(1...LectorManos.topeNodos)
        for indice in 1...LectorManos.topeNodos { muchos.atributos[indice] = ["AXRole": "AXButton"] }
        let limitada = LectorManos.leer(muchos, ventana: 0, enfocado: nil)
        suite.expect(limitada.incompleta, "alcanzar el tope de nodos marca la lectura como incompleta")
        suite.expect(limitada.elementos == Array(1..<LectorManos.topeNodos), "el nodo raíz también cuenta para el tope de lectura")
        var profundo = AccesoManosFalso()
        for indice in 0...(LectorManos.topeProfundidad + 1) {
            profundo.descendientes[indice] = [indice + 1]
            profundo.atributos[indice] = ["AXRole": "AXButton"]
        }
        let profundidad = LectorManos.leer(profundo, ventana: 0, enfocado: nil)
        suite.expect(profundidad.elementos.first == 0, "el recorrido incluye el propio nodo raíz si es un control")
        suite.expect(!profundidad.elementos.contains(LectorManos.topeProfundidad + 1), "el lector no baja más allá del tope de profundidad")
    }

    static func manosSiActuaUnaVez(_ suite: TestSuite) {
        let peticion = PeticionManos(app: .delante, pulsar: "enviar")
        let efectos = EfectosManosFalsos([.lectura(lectura([control(0)]), elementos: [81]),
                                         .lectura(lectura([control(0)]), elementos: [91])])
        let caja = RelojManos()
        let manos = ManosConConfirmacion(efectos: efectos, reloj: { caja.ahora })
        guard let id = registrar(peticion, en: manos, suite: suite) else { return }
        suite.expect(id == 1 && manos.plazo == 15, "la primera pregunta usa id uno y plazo predeterminado de 15 segundos")
        suite.expect(manos.pendiente?.vence == Date(timeIntervalSince1970: 15), "la fecha de vencimiento parte del reloj inyectado")
        suite.expect(efectos.leidas == [peticion] && efectos.escritos.isEmpty && efectos.pulsados.isEmpty && efectos.pausas == 0,
                     "preparar y registrar solo leen sin escribir ni pulsar")
        guard case let .actuar(pendiente) = manos.responder(id, si: true) else {
            suite.expect(false, "Sí a tiempo devuelve la pregunta consumida para actuar"); return
        }
        suite.expect(manos.pendiente == nil, "responder Sí consume la pregunta antes de actuar")
        suite.expect(manos.ejecutar(pendiente) == "Pulsado \"Enviar\" en WhatsApp", "la ejecución confirmada devuelve el resultado literal")
        suite.expect(efectos.pulsados.count == 1 && efectos.pulsados == [91] && efectos.escritos.isEmpty && efectos.pausas == 0,
                     "Sí a tiempo pulsa una sola vez el botón de la lectura recién hecha")
        suite.expect(manos.responder(id, si: true) == .ignorar, "un segundo Sí con el mismo id se ignora")
        suite.expect(efectos.leidas.count == 2 && efectos.pulsados.count == 1 && efectos.escritos.isEmpty && efectos.pausas == 0,
                     "el segundo Sí no relee ni añade ningún efecto")
    }

    static func manosNoNoHaceNada(_ suite: TestSuite) {
        let efectos = EfectosManosFalsos([.lectura(lectura([control(0)]), elementos: [81])])
        let caja = RelojManos()
        let manos = ManosConConfirmacion(efectos: efectos, reloj: { caja.ahora })
        guard let id = registrar(.init(app: .delante, pulsar: "enviar"), en: manos, suite: suite) else { return }
        suite.expect(manos.responder(id, si: false) == .decir("Vale, no hago nada"), "No devuelve el rechazo literal")
        suite.expect(manos.pendiente == nil && manos.responder(id, si: true) == .ignorar, "No consume la pregunta e impide un Sí posterior")
        suite.expect(efectos.leidas.count == 1 && efectos.pulsados.isEmpty && efectos.escritos.isEmpty && efectos.pausas == 0,
                     "No no relee, no escribe, no pulsa y no pausa")
    }

    static func manosPlazo(_ suite: TestSuite) {
        let efectos = EfectosManosFalsos([.lectura(lectura([control(0)]), elementos: [81])])
        let caja = RelojManos()
        let manos = ManosConConfirmacion(efectos: efectos, reloj: { caja.ahora })
        let peticion = PeticionManos(app: .delante, pulsar: "enviar")
        guard let id = registrar(peticion, en: manos, suite: suite) else { return }
        caja.ahora = Date(timeIntervalSince1970: 14.9)
        suite.expect(manos.vencer() == nil && manos.pendiente?.id == id, "a los 14,9 segundos la pregunta sigue vigente")
        caja.ahora = Date(timeIntervalSince1970: 15)
        suite.expect(manos.vencer() == "Sin respuesta en 15 s: no hago nada", "a los 15 segundos exactos vence con el texto literal")
        suite.expect(manos.pendiente == nil && manos.responder(id, si: true) == .ignorar && manos.vencer() == nil,
                     "la pregunta vencida se consume una vez e ignora el Sí posterior")
        guard let otro = registrar(peticion, en: manos, suite: suite) else { return }
        caja.ahora = Date(timeIntervalSince1970: 30)
        suite.expect(manos.responder(otro, si: true) == .decir("Sin respuesta en 15 s: no hago nada"),
                     "responder Sí justo al vencimiento también consume sin actuar")
        suite.expect(manos.pendiente == nil && manos.responder(otro, si: true) == .ignorar, "el Sí caducado no puede reutilizarse")
        suite.expect(efectos.leidas.count == 2 && efectos.pulsados.isEmpty && efectos.escritos.isEmpty && efectos.pausas == 0,
                     "vencer y responder fuera de plazo producen cero efectos y ninguna lectura adicional")
    }

    static func manosIslaCerrada(_ suite: TestSuite) {
        let efectos = EfectosManosFalsos([.lectura(lectura([control(0)]), elementos: [81])])
        let caja = RelojManos()
        let manos = ManosConConfirmacion(efectos: efectos, reloj: { caja.ahora })
        guard let id = registrar(.init(app: .delante, pulsar: "enviar"), en: manos, suite: suite) else { return }
        suite.expect(manos.cerrar(id + 1) == nil && manos.pendiente?.id == id, "cerrar otro id conserva la pregunta vigente")
        suite.expect(manos.cerrar(id) == "Se cerró la pregunta: no hago nada", "cerrar la isla consume la pregunta con el texto literal")
        suite.expect(manos.pendiente == nil && manos.responder(id, si: true) == .ignorar && manos.cerrar(id) == nil,
                     "la isla cerrada ignora respuestas y cierres repetidos")
        suite.expect(efectos.leidas.count == 1 && efectos.pulsados.isEmpty && efectos.escritos.isEmpty && efectos.pausas == 0,
                     "cerrar la isla no relee ni ejecuta efectos")
    }

    static func manosSustituida(_ suite: TestSuite) {
        let efectos = EfectosManosFalsos([.lectura(lectura([control(0), control(1, etiqueta: "Guardar")]), elementos: [81, 82])])
        let caja = RelojManos()
        let manos = ManosConConfirmacion(efectos: efectos, reloj: { caja.ahora })
        guard let primero = registrar(.init(app: .delante, pulsar: "enviar"), en: manos, suite: suite),
              let segundo = registrar(.init(app: .delante, pulsar: "guardar"), en: manos, suite: suite) else { return }
        suite.expect(primero == 1 && segundo == 2 && manos.pendiente?.id == segundo, "registrar otra pregunta asigna un id creciente y sustituye la anterior")
        suite.expect(manos.responder(primero, si: true) == .ignorar, "un Sí de la pregunta sustituida se ignora")
        suite.expect(manos.responder(primero, si: false) == .ignorar && manos.cerrar(primero) == nil && manos.pendiente?.id == segundo,
                     "responder o cerrar la pregunta vieja no consume la nueva")
        suite.expect(efectos.leidas.count == 2 && efectos.pulsados.isEmpty && efectos.escritos.isEmpty && efectos.pausas == 0,
                     "la sustitución y las respuestas antiguas producen cero efectos")
    }

    static func manosControlCambiado(_ suite: TestSuite) {
        let boton = control(0)
        var movido = boton
        movido.marco = CGRect(x: 200, y: 200, width: 80, height: 24)
        var segura = campo(0)
        segura.subrol = "AXSecureTextField"
        let pulsar = PeticionManos(app: .delante, pulsar: "enviar")
        let escribir = PeticionManos(app: .delante, escribir: "hola")
        let variantes: [(String, PeticionManos, LecturaManos, LeidoManos<Int>)] = [
            ("botón desaparecido", pulsar, lectura([boton]), .lectura(lectura([]), elementos: [])),
            ("botón movido", pulsar, lectura([boton]), .lectura(lectura([movido]), elementos: [91])),
            ("otra ventana", pulsar, lectura([boton]), .lectura(lectura([boton], ventana: 8), elementos: [91])),
            ("otro pid", pulsar, lectura([boton]), .lectura(lectura([boton], pid: 99), elementos: [91])),
            ("campo convertido en seguro", escribir, lectura([campo(0)]), .lectura(lectura([segura]), elementos: [91])),
            ("lectura que falla", pulsar, lectura([boton]), .fallo("WhatsApp no tiene ninguna ventana abierta"))
        ]
        for (nombre, peticion, inicial, siguiente) in variantes {
            let efectos = EfectosManosFalsos([.lectura(inicial, elementos: [81]), siguiente])
            let caja = RelojManos()
            let manos = ManosConConfirmacion(efectos: efectos, reloj: { caja.ahora })
            guard let id = registrar(peticion, en: manos, suite: suite) else { continue }
            guard case let .actuar(pendiente) = manos.responder(id, si: true) else {
                suite.expect(false, "Sí permite revalidar la variante «\(nombre)»"); continue
            }
            suite.expect(manos.ejecutar(pendiente) == "WhatsApp ha cambiado desde que pregunté: no hago nada",
                         "«\(nombre)» se rechaza al revalidar con el mensaje literal")
            suite.expect(efectos.leidas.count == 2 && efectos.pulsados.isEmpty && efectos.escritos.isEmpty && efectos.pausas == 0,
                         "«\(nombre)» hace dos lecturas y cero escrituras, pulsaciones o pausas")
            suite.expect(manos.pendiente == nil && manos.responder(id, si: true) == .ignorar,
                         "«\(nombre)» no deja reutilizar la confirmación consumida")
        }
    }

    static func manosCompuesta(_ suite: TestSuite) {
        let peticion = PeticionManos(app: .app("whatsapp"), escribir: "hola", pulsar: "enviar")
        let presente = lectura([campo(0), control(1)])
        let ausente = lectura([campo(0)])
        let desactivado = lectura([campo(0), control(1, habilitado: false)])
        let variantes: [(String, LecturaManos, LecturaManos?, Bool, Bool, String, [String], Int, Int)] = [
            ("botón presente", presente, nil, true, true, "Escrito \"hola\" y pulsado \"Enviar\" en WhatsApp",
             ["leer", "leer", "escribir", "pulsar"], 1, 0),
            ("escritura fallida", presente, nil, false, true, "No he podido escribir en WhatsApp",
             ["leer", "leer", "escribir"], 0, 0),
            ("pulsación fallida", presente, nil, true, false, "No he podido pulsar \"Enviar\" en WhatsApp",
             ["leer", "leer", "escribir", "pulsar"], 1, 0),
            ("botón aparece tras la pausa", ausente, presente, true, true, "Escrito \"hola\" y pulsado \"Enviar\" en WhatsApp",
             ["leer", "leer", "escribir", "pausa", "leer", "pulsar"], 1, 1),
            ("botón sigue ausente", ausente, ausente, true, true,
             "Escrito \"hola\" en WhatsApp · No veo ningún botón \"enviar\" en WhatsApp: no hago nada",
             ["leer", "leer", "escribir", "pausa", "leer"], 0, 1),
            ("botón se habilita tras escribir", desactivado, presente, true, true,
             "Escrito \"hola\" y pulsado \"Enviar\" en WhatsApp",
             ["leer", "leer", "escribir", "pausa", "leer", "pulsar"], 1, 1),
            ("escritura fallida sin botón previo", ausente, presente, false, true, "No he podido escribir en WhatsApp",
             ["leer", "leer", "escribir"], 0, 0)
        ]
        for (nombre, inicial, posterior, escribe, pulsa, mensaje, llamadas, pulsaciones, pausas) in variantes {
            var lecturas: [LeidoManos<Int>] = [
                .lectura(inicial, elementos: inicial.controles.map { 80 + $0.indice }),
                .lectura(inicial, elementos: inicial.controles.map { 90 + $0.indice })
            ]
            if let posterior { lecturas.append(.lectura(posterior, elementos: posterior.controles.map { 100 + $0.indice })) }
            let efectos = EfectosManosFalsos(lecturas)
            efectos.resultadoEscribir = escribe
            efectos.resultadoPulsar = pulsa
            let caja = RelojManos()
            let manos = ManosConConfirmacion(efectos: efectos, reloj: { caja.ahora })
            guard let id = registrar(peticion, en: manos, suite: suite) else { continue }
            suite.expect(efectos.escritos.isEmpty && efectos.pulsados.isEmpty && efectos.pausas == 0,
                         "«\(nombre)» no actúa antes de la confirmación")
            guard case let .actuar(pendiente) = manos.responder(id, si: true) else {
                suite.expect(false, "Sí permite ejecutar la compuesta «\(nombre)»"); continue
            }
            suite.expect(manos.ejecutar(pendiente) == mensaje, "la compuesta «\(nombre)» devuelve el resultado literal esperado")
            suite.expect(efectos.llamadas == llamadas, "«\(nombre)» escribe antes de pulsar y solo pausa si necesita buscar después")
            suite.expect(efectos.escritos.count == 1 && efectos.pulsados.count == pulsaciones && efectos.pausas == pausas,
                         "«\(nombre)» respeta los conteos exactos de escritura, pulsación y pausa")
            suite.expect(efectos.escritos.first?.texto == "hola" && efectos.escritos.first?.modo == .insertar &&
                         efectos.escritos.first?.elemento == 90, "«\(nombre)» escribe en el campo de la lectura revalidada")
            let elementosEsperados = pulsaciones == 0 ? [] : [pausas == 1 ? 101 : 91]
            suite.expect(efectos.pulsados == elementosEsperados, "«\(nombre)» pulsa solo el elemento de la lectura que resolvió el botón")
            suite.expect(manos.responder(id, si: true) == .ignorar && efectos.llamadas == llamadas,
                         "la compuesta «\(nombre)» no admite una segunda confirmación")
        }
        let efectos = EfectosManosFalsos([
            .lectura(lectura([campo(0, valor: "antes ", valorEditable: true, seleccionEditable: false)]), elementos: [80]),
            .lectura(lectura([campo(0, valor: "ahora ", valorEditable: true, seleccionEditable: false)]), elementos: [90])
        ])
        let caja = RelojManos()
        let manos = ManosConConfirmacion(efectos: efectos, reloj: { caja.ahora })
        guard let id = registrar(.init(app: .delante, escribir: "hola"), en: manos, suite: suite) else { return }
        guard case let .actuar(pendiente) = manos.responder(id, si: true) else {
            suite.expect(false, "Sí permite escribir tras un cambio del valor previo"); return
        }
        suite.expect(manos.ejecutar(pendiente) == "Escrito \"hola\" en WhatsApp", "un cambio del valor previo no cambia la identidad del campo")
        suite.expect(efectos.escritos.count == 1 && efectos.escritos.first?.modo == .fijarValor("ahora hola") &&
                     efectos.escritos.first?.elemento == 90 && efectos.pulsados.isEmpty && efectos.pausas == 0,
                     "la revalidación usa el modo actualizado sin borrar lo escrito entretanto ni pulsar botones")
    }

    static func manosEscribirEntero(_ suite: TestSuite) {
        let efectos = EfectosManosFalsos([])
        efectos.alLeer = { peticion in
            if peticion.app == .app("casa") { return .fallo("No hay ninguna app abierta que se llame \"casa\"") }
            return .lectura(lectura([campo(0)]), elementos: [81])
        }
        let caja = RelojManos()
        let manos = ManosConConfirmacion(efectos: efectos, reloj: { caja.ahora })
        let peticion = PeticionManos(app: .app("casa"), escribir: "nos vemos", escribirEntero: "nos vemos en casa")
        if case let .plan(plan) = manos.preparar(peticion) {
            suite.expect(plan.texto == "nos vemos en casa", "si casa no es una app abierta el plan escribe el texto entero")
        } else { suite.expect(false, "la alternativa de texto entero produce un plan en la app de delante") }
        suite.expect(efectos.leidas == [peticion, .init(app: .delante, escribir: "nos vemos en casa")],
                     "el reintento cambia a delante y elimina el destino interpretado como app")
        suite.expect(manos.pendiente == nil && efectos.escritos.isEmpty && efectos.pulsados.isEmpty && efectos.pausas == 0,
                     "preparar la alternativa no registra ni ejecuta efectos")
        if case let .plan(plan) = manos.preparar(peticion), case let .actuar(pendiente) = manos.responder(manos.registrar(plan, peticion: peticion), si: true) {
            _ = manos.ejecutar(pendiente)
            suite.expect(efectos.escritos.count == 1 && efectos.escritos.first?.texto == "nos vemos en casa",
                         "con el Sí se escribe el texto entero que se preguntó, no se da por cambiado")
        } else { suite.expect(false, "la alternativa de texto entero se puede confirmar") }
        for mensaje in ["\"casa\" puede ser A o B: no toco nada", "Casa no tiene ninguna ventana abierta",
                        "No hay ninguna app abierta que se llame \"otra\""] {
            let rechazo = EfectosManosFalsos([.fallo(mensaje)])
            let otraCaja = RelojManos()
            let otrasManos = ManosConConfirmacion(efectos: rechazo, reloj: { otraCaja.ahora })
            suite.expect(otrasManos.preparar(peticion) == .fallo(mensaje) && rechazo.leidas == [peticion],
                         "no reintenta texto entero cuando el fallo no es exactamente la app pedida ausente: «\(mensaje)»")
        }
    }

    static func manosAtajoVuelveAPreguntar(_ suite: TestSuite) {
        let peticion = PeticionManos(app: .app("whatsapp"), escribir: "hola", pulsar: "Enviar")
        var atajos = AtajosAprendidos()
        atajos.ensenar("saludo", acciones: [.manos(peticion)])
        do {
            let datos = try JSONEncoder().encode(atajos)
            let recuperados = try JSONDecoder().decode(AtajosAprendidos.self, from: datos)
            suite.expect(recuperados == atajos, "codificar y decodificar conserva el atajo de manos completo")
            suite.expect(Asistente.interpretar("saludo", atajos: recuperados) == .acciones([.manos(peticion)]),
                         "el atajo recuperado devuelve exactamente la petición original sin confirmación guardada")
            let efectos = EfectosManosFalsos([.lectura(lectura([campo(0), control(1)]), elementos: [81, 82])])
            let caja = RelojManos()
            let manos = ManosConConfirmacion(efectos: efectos, reloj: { caja.ahora })
            for repeticion in 1...2 {
                guard case let .acciones(acciones) = Asistente.interpretar("saludo", atajos: recuperados),
                      acciones.count == 1, case let .manos(repetida) = acciones[0] else {
                    suite.expect(false, "cada repetición del atajo produce una petición de manos"); return
                }
                suite.expect(repetida == peticion && manos.pendiente == nil, "la repetición \(repeticion) comienza sin permiso pendiente ni recordado")
                guard case let .plan(plan) = manos.preparar(repetida) else {
                    suite.expect(false, "cada repetición del atajo prepara una nueva pregunta"); return
                }
                suite.expect(manos.pendiente == nil && plan.pregunta == "¿Escribo \"hola\" y pulso \"Enviar\" en WhatsApp?",
                             "preparar el atajo devuelve una pregunta y aún no registra consentimiento")
                let id = manos.registrar(plan, peticion: repetida)
                suite.expect(id == repeticion && manos.pendiente?.peticion == peticion, "cada repetición registra una pregunta nueva con id propio")
                suite.expect(manos.responder(id, si: false) == .decir("Vale, no hago nada"), "rechazar la repetición consume su pregunta")
            }
            suite.expect(efectos.leidas.count == 2 && efectos.escritos.isEmpty && efectos.pulsados.isEmpty && efectos.pausas == 0,
                         "repetir el atajo sin Sí explícito no ejecuta ninguna escritura ni pulsación")
        } catch { suite.expect(false, "el atajo de manos se codifica y decodifica sin error: \(error)") }
    }

    private static var marco: CGRect { CGRect(x: 10, y: 20, width: 80, height: 24) }

    private static func control(_ indice: Int, rol: String = "AXButton", subrol: String? = nil,
                                etiqueta: String = "Enviar", habilitado: Bool = true,
                                acciones: [String] = ["AXPress"], enfocado: Bool = false,
                                valor: String? = nil, valorEditable: Bool = false,
                                seleccionEditable: Bool = false, enDialogoSeguro: Bool = false) -> ControlManos {
        ControlManos(indice: indice, rol: rol, subrol: subrol, etiqueta: etiqueta, marco: marco,
                     habilitado: habilitado, acciones: acciones, enfocado: enfocado, valor: valor,
                     valorEditable: valorEditable, seleccionEditable: seleccionEditable, enDialogoSeguro: enDialogoSeguro)
    }

    private static func campo(_ indice: Int, subrol: String? = nil, etiqueta: String = "Mensaje",
                              enfocado: Bool = false, valor: String? = nil, valorEditable: Bool = false,
                              seleccionEditable: Bool = true, enDialogoSeguro: Bool = false) -> ControlManos {
        control(indice, rol: "AXTextField", subrol: subrol, etiqueta: etiqueta, acciones: [], enfocado: enfocado,
                valor: valor, valorEditable: valorEditable, seleccionEditable: seleccionEditable, enDialogoSeguro: enDialogoSeguro)
    }

    private static func lectura(_ controles: [ControlManos], pid: Int32 = 42, ventana: UInt32? = 7,
                                incompleta: Bool = false) -> LecturaManos {
        LecturaManos(app: "WhatsApp", pid: pid, ventana: ventana, controles: controles, incompleta: incompleta)
    }

    private static func registrar(_ peticion: PeticionManos, en manos: ManosConConfirmacion<EfectosManosFalsos>,
                                  suite: TestSuite) -> Int? {
        guard case let .plan(plan) = manos.preparar(peticion) else {
            suite.expect(false, "la lectura falsa permite preparar la pregunta antes de registrarla"); return nil
        }
        return manos.registrar(plan, peticion: peticion)
    }
}

private struct AccesoManosFalso: AccesoManos {
    typealias Elemento = Int
    var descendientes: [Int: [Int]] = [:]
    var atributos: [Int: [String: String]] = [:]
    var accionesPorElemento: [Int: [String]] = [:]
    var marcos: [Int: CGRect] = [:]
    var habilitados: [Int: Bool] = [:]
    var editables: [Int: [String: Bool]] = [:]

    func texto(_ elemento: Int, _ atributo: String) -> String? { atributos[elemento]?[atributo] }
    func hijos(_ elemento: Int) -> [Int] { descendientes[elemento] ?? [] }
    func acciones(_ elemento: Int) -> [String] { accionesPorElemento[elemento] ?? [] }
    func marco(_ elemento: Int) -> CGRect? { marcos[elemento] }
    func habilitado(_ elemento: Int) -> Bool { habilitados[elemento] ?? true }
    func editable(_ elemento: Int, _ atributo: String) -> Bool { editables[elemento]?[atributo] ?? false }
    func mismo(_ a: Int, _ b: Int) -> Bool { a == b }
}

private final class EfectosManosFalsos: EfectosManos {
    typealias Elemento = Int
    var lecturas: [LeidoManos<Int>]
    var alLeer: ((PeticionManos) -> LeidoManos<Int>)?
    var resultadoEscribir = true
    var resultadoPulsar = true
    private(set) var leidas: [PeticionManos] = []
    private(set) var escritos: [(texto: String, modo: ModoEscritura, elemento: Int)] = []
    private(set) var pulsados: [Int] = []
    private(set) var pausas = 0
    private(set) var llamadas: [String] = []

    init(_ lecturas: [LeidoManos<Int>]) { self.lecturas = lecturas }

    func leer(_ peticion: PeticionManos) -> LeidoManos<Int> {
        leidas.append(peticion)
        llamadas.append("leer")
        if let alLeer { return alLeer(peticion) }
        if lecturas.count > 1 { return lecturas.removeFirst() }
        return lecturas.first ?? .fallo("WhatsApp no tiene ninguna ventana abierta")
    }

    func escribir(_ texto: String, modo: ModoEscritura, en elemento: Int) -> Bool {
        escritos.append((texto: texto, modo: modo, elemento: elemento))
        llamadas.append("escribir")
        return resultadoEscribir
    }

    func pulsar(_ elemento: Int) -> Bool {
        pulsados.append(elemento)
        llamadas.append("pulsar")
        return resultadoPulsar
    }

    func pausa() {
        pausas += 1
        llamadas.append("pausa")
    }
}

private final class RelojManos {
    var ahora = Date(timeIntervalSince1970: 0)
}
