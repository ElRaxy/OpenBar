// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import AppKit
import AVFoundation
import Foundation
#if canImport(IslandProtocol)
import IslandProtocol
#endif

@MainActor final class AssistantVoiceService {
    static let shared = AssistantVoiceService()

    private let microfono = Microfono()
    private var grabando = false
    /// El micro ya graba desde la pulsación, sin caja todavía (11-12: se comía el principio de la frase).
    private var precalentado = false
    private var calentando: DispatchWorkItem?
    /// B8: los 0,25 s de micro tras soltar; una pulsación nueva dentro de ellos la cierra antes de seguir.
    private var cola = ColaAlSoltar()
    private var ubicacion: (ayudante: URL, modelo: URL)?
    private var proceso: ProcesoVoz?
    private var trabajo: Task<Void, Never>?
    private var reloj: Task<Void, Never>?
    private var cancelarClaude: (() -> Void)?
    private var turno = 0
    /// Lo que enseña la isla; cada fase la vuelve a publicar.
    private var caja: CajaAsistente?
    private var medidor: Task<Void, Never>?
    /// 11-12 (manos): la pregunta Sí / No pendiente, su plazo y quien espera la respuesta.
    private let manos = ManosConConfirmacion(efectos: EfectosManosDelMac(), reloj: Date.init)
    private var esperaManos: (id: Int, seguir: CheckedContinuation<RespuestaManos, Never>)?
    private var plazoManos: Task<Void, Never>?
    /// La última orden de manos no se hizo (No, plazo, fallo): la caja no dice «Hecho».
    private var manosSinHacer = false
    /// 12-12: las órdenes delicadas (cerrar, wifi, bluetooth, música, recordatorios, AirDrop), con la misma pregunta.
    private let delicadas = DelicadasConConfirmacion(efectos: EfectosDelicadosDelMac(), reloj: Date.init)
    private var esperaDelicada: (id: Int, seguir: CheckedContinuation<RespuestaDelicada, Never>)?
    private var plazoDelicada: Task<Void, Never>?
    /// 12-12 (registro): cuándo soltó Alex ⌥ y desde cuándo, y por qué ruta, se espera la respuesta.
    private var soltado: Date?
    private var rutaDesde: (inicio: Date, ruta: String, primerTexto: Bool)?
    /// 12-12 (streaming): claude está pintando su respuesta a trozos; la actividad sigue hasta la línea `result`.
    private var respondiendo = false
    /// 12-12: fuera de App Nap desde que se pulsa hasta que se pinta la respuesta.
    private let actividad = ActividadVoz(
        empezar: { ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Asistente de voz: dictado y respuesta") },
        terminar: { ($0 as? NSObjectProtocol).map(ProcessInfo.processInfo.endActivity) },
        programar: { espera, hacer in
            // Se programa y se ejecuta en el hilo principal, donde vive el servicio.
            nonisolated(unsafe) let hacer = hacer
            DispatchQueue.main.asyncAfter(deadline: .now() + espera) { hacer() }
        })

    private let archivo = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/MusterNotch/atajos.json")
    private let archivoMemoria = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/MusterNotch/memoria.json")
    private var atajos: AtajosAprendidos
    private var memoria: MemoriaAsistente

    private init() {
        atajos = .cargar(de: archivo)
        memoria = .cargar(de: archivoMemoria)
    }

    func sync() {
        guard UserDefaults.standard.bool(forKey: DefaultsKey.notchAssistantVoice) else {
            stop()
            return
        }
        AtajoOpcionDerecha.shared.accion = { [weak self] en in
            en ? self?.empezar() : self?.terminar()
        }
        AtajoOpcionDerecha.shared.alPulsar = { [weak self] in self?.preparar() }
        AtajoOpcionDerecha.shared.alAnular = { [weak self] in self?.anular() }
        NotchService.assistantQuestionLeft = { id in MainActor.assumeIsolated { AssistantVoiceService.shared.preguntaFuera(id) } }
        NotchService.assistantBoxLeft = { MainActor.assumeIsolated { RecuadroZona.shared.quitar() } }
        AtajoOpcionDerecha.shared.instalar()
    }

    func stop() {
        // Quitar el atajo puede emitir una suelta; aquí hay que descartar ese audio.
        AtajoOpcionDerecha.shared.accion = { _ in }
        AtajoOpcionDerecha.shared.alPulsar = {}
        AtajoOpcionDerecha.shared.alAnular = {}
        AtajoOpcionDerecha.shared.quitar()
        anular()
        if grabando {
            grabando = false
            _ = microfono.parar()
        }
        ubicacion = nil
        _ = iniciarTurno()
        proceso?.parar()
        if caja != nil { mostrar(nil) }
        actividad.cerrar()
    }

    /// La ✕ de la caja: descarta lo que se esté grabando o preguntando y la quita.
    func cerrar() {
        if grabando {
            grabando = false
            _ = microfono.parar()
        }
        ubicacion = nil
        _ = iniciarTurno()
        mostrar(nil)
        actividad.cerrar()
    }

    /// El micro arranca a los 0,15 s de mantener ⌥ derecha, no al tocarla: con ella se escriben @ # [ ] y el punto
    /// naranja parpadeaba (auditoría 11-12, B1). Sigue antes de los 0,3 s del atajo, así no se come el principio.
    private func preparar() {
        calentando?.cancel()
        actividad.abrir()
        let tarea = DispatchWorkItem { [weak self] in
            self?.cerrarCola()
            guard let self, !self.grabando, !self.precalentado,
                  UserDefaults.standard.bool(forKey: DefaultsKey.notchAssistantVoice),
                  AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
            self.precalentado = (try? self.microfono.empezar()) != nil
            // 12-12 (diagnóstico, propuesta 1): el ayudante arranca mientras Alex habla, no al soltar.
            if self.precalentado, let ubicada = self.ubicar() { self.motor(para: ubicada).precalentar() }
        }
        calentando = tarea
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: tarea)
    }

    private func anular() {
        calentando?.cancel()
        calentando = nil
        // Una pulsación anulada no deja la actividad abierta, salvo que siga en marcha el turno anterior.
        if !grabando, caja?.trabajando != true, !respondiendo { actividad.cerrar() }
        guard precalentado, !grabando else { return }
        precalentado = false
        _ = microfono.parar()
    }

    private func empezar() {
        // Si no llega a grabar (sin motor, sin permiso, error), el micro precalentado se apaga.
        defer { if !grabando { anular() } }
        cerrarCola()
        guard !grabando,
              UserDefaults.standard.bool(forKey: DefaultsKey.notchAssistantVoice) else { return }
        actividad.abrir()
        guard let ubicada = ubicar() else {
            avisar("No encuentro el motor de voz de muster", nivel: .error, motivo: "sin_motor")
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            avisar("Vuelve a pulsar ⌥ derecha cuando des permiso al micrófono")
            return
        default:
            avisar("Sin permiso de micrófono: dalo en Ajustes del Sistema › Privacidad › Micrófono", nivel: .error,
                   motivo: "sin_permiso_micro")
            return
        }
        _ = iniciarTurno()
        do {
            if !precalentado { try microfono.empezar() }
            precalentado = false
            ubicacion = ubicada
            soltado = nil
            grabando = true
            mostrar(.escuchando)
            medir()
        } catch {
            avisar(error.localizedDescription, nivel: .error, motivo: "microfono_no_arranca")
        }
    }

    /// El ayudante y el modelo instalados, o nil si falta alguno.
    private func ubicar() -> (ayudante: URL, modelo: URL)? {
        let fm = FileManager.default
        let casa = fm.homeDirectoryForCurrentUser.path
        let entorno = ProcessInfo.processInfo.environment
        guard let ayudante = UbicacionVoz.ayudante(casa: casa, entorno: entorno,
                                                  existe: { fm.isExecutableFile(atPath: $0) }),
              let modelo = UbicacionVoz.modelo(casa: casa, entorno: entorno,
                                              existe: { fm.isReadableFile(atPath: $0) },
                                              listar: { (try? fm.contentsOfDirectory(atPath: $0)) ?? [] }) else { return nil }
        return (URL(fileURLWithPath: ayudante), URL(fileURLWithPath: modelo))
    }

    /// El proceso del motor para esa ubicación: el que hay o uno nuevo (precalentar y dictar usan el mismo).
    private func motor(para ubicacion: (ayudante: URL, modelo: URL)) -> ProcesoVoz {
        if let proceso, proceso.ayudante == ubicacion.ayudante, proceso.modelo == ubicacion.modelo { return proceso }
        proceso?.parar()
        let nuevo = ProcesoVoz(ayudante: ubicacion.ayudante, modelo: ubicacion.modelo)
        proceso = nuevo
        return nuevo
    }

    /// Al soltar, 0,25 s más de micro: la última sílaba suele acabar justo al soltar la tecla.
    private func terminar() {
        guard grabando, let marca = cola.abrir() else { return }
        soltado = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + ColaAlSoltar.duracion) { [weak self] in
            guard let self, self.cola.vencer(marca) else { return }
            self.terminarYa()
        }
    }

    /// Una pulsación dentro de la cola cierra ya la grabación anterior: ni se pierde la nueva ni graban dos a la vez.
    private func cerrarCola() {
        if cola.cerrarYa() { terminarYa() }
    }

    private func terminarYa() {
        guard grabando else { return }
        grabando = false
        let muestras = microfono.parar()
        guard let ubicacion else { return }
        self.ubicacion = nil
        mostrar((caja ?? .escuchando).transcribir())
        let proceso = motor(para: ubicacion)
        let este = turno
        let soltadoEn = soltado ?? Date()
        soltado = nil
        let audioMs = muestras.count * 1000 / WAV.hz
        trabajo = Task { @MainActor [weak self] in
            guard let self, self.turno == este, !Task.isCancelled else { return }
            do {
                let texto = try await TranscripcionLocal.transcribir(muestras, con: proceso)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard self.turno == este, !Task.isCancelled else { return }
                let soltarATexto = Int(Date().timeIntervalSince(soltadoEn) * 1000)
                guard !texto.isEmpty else {
                    DiagnosticsLog.info("assistant", "asistente: sin texto audio_ms=\(audioMs) soltar_a_texto_ms=\(soltarATexto)")
                    self.avisar("No te he oído")
                    return
                }
                if let medida = proceso.ultimaMedida {
                    DiagnosticsLog.info("assistant", medida.registro(soltarATextoMs: soltarATexto, audioMs: audioMs))
                }
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: DefaultsKey.notchAssistantVoiceUltimoUso)
                self.mostrar((self.caja ?? .escuchando).oido(texto))
                await self.atender(texto, turno: este)
            } catch {
                guard self.turno == este, !Task.isCancelled else { return }
                self.avisar(error.localizedDescription, nivel: .error, motivo: MotivoVoz.de(error))
            }
        }
    }

    private func atender(_ texto: String, turno este: Int) async {
        guard turno == este, !Task.isCancelled else { return }
        switch RutaAsistente.elegir(texto, atajos: atajos, appExiste: { self.buscarApp($0) != nil }) {
        case let .local(interpretacion):
            DiagnosticsLog.info("assistant", "asistente: ruta local")
            rutaDesde = (Date(), "local", false)
            await atenderLocal(interpretacion, texto: texto, turno: este)
        case .mira:
            DiagnosticsLog.info("assistant", "asistente: ruta mira")
            rutaDesde = (Date(), "mira", false)
            mostrar((caja ?? .escuchando).mirar())
            CapturaPantalla.shared.avisar = { [weak self] mensaje in
                guard let self, self.turno == este else { return }
                self.avisar(mensaje, nivel: .error, motivo: "captura")
            }
            guard let tomada = await CapturaPantalla.shared.tomar() else { return }
            guard turno == este, !Task.isCancelled else {
                CapturaPantalla.borrar(tomada.ruta)
                return
            }
            preguntar(texto, imagen: tomada.ruta, captura: tomada.captura)
        case let .orquestador(encargo):
            DiagnosticsLog.info("assistant", "asistente: ruta orquestador")
            rutaDesde = (Date(), "orquestador", false)
            mostrar((caja ?? .escuchando).pensar())
            // Tarea aparte: un turno nuevo no corta un encargo a medio mandar (quedaría «no sé si llegó»).
            let resultado = await Task { await MapaService.shared.encargar(encargo) }.value
            DiagnosticsLog.info("assistant", "asistente: encargo → \(resultado.registro)")
            guard turno == este else { return }
            switch resultado.nivel {
            case .hecho: avisar(resultado.texto, nivel: .success)
            case .aviso: avisar(resultado.texto)
            case .error: avisar(resultado.texto, nivel: .error, motivo: "orquestador")
            }
        case .claude:
            DiagnosticsLog.info("assistant", "asistente: ruta claude")
            rutaDesde = (Date(), "claude", false)
            preguntar(texto)
        }
    }

    private func atenderLocal(_ interpretacion: Interpretacion, texto: String, turno este: Int) async {
        switch interpretacion {
        case .nada:
            break
        case let .acciones(acciones):
            manosSinHacer = false
            let resumen = await ejecutar(acciones)
            guard turno == este, !Task.isCancelled else { return }
            // «qué hora es» es una respuesta, no un «Hecho».
            if acciones.allSatisfy({ if case .hora = $0 { true } else { $0 == .fecha } }) {
                mostrar((caja ?? .escuchando).responder(resumen))
                return
            }
            avisar(resumen, nivel: manosSinHacer ? .info : .success)
        case let .recordar(recuerdo):
            var nueva = memoria
            nueva.recordar(recuerdo)
            guardar(nueva, aviso: "Recordado")
        case let .olvidarRecuerdo(recuerdo):
            var nueva = memoria
            if nueva.olvidar(recuerdo) {
                guardar(nueva, aviso: "Olvidado")
            } else {
                avisar("No recuerdo nada de eso", nivel: .success)
            }
        case let .corregirRecuerdo(viejo, nuevo):
            var nueva = memoria
            nueva.olvidar(viejo)
            nueva.recordar(nuevo)
            guardar(nueva, aviso: "Corregido")
        case .listarRecuerdos:
            let resumen = memoria.recuerdos.reversed().prefix(3).map(\.texto).joined(separator: " · ")
            avisar(resumen.isEmpty ? "No recuerdo nada" : resumen, nivel: .success)
        case let .ensenar(frase, acciones):
            var nuevos = atajos
            nuevos.ensenar(frase, acciones: acciones)
            guardar(nuevos, aviso: "Aprendido: \(frase)")
        case let .olvidar(frase):
            var nuevos = atajos
            if nuevos.olvidar(frase) {
                guardar(nuevos, aviso: "Olvidado: \(frase)")
            } else {
                avisar("No conozco \(frase)", nivel: .success)
            }
        }
    }

    private func guardar(_ nueva: MemoriaAsistente, aviso: String) {
        do {
            try nueva.guardar(en: archivoMemoria)
            memoria = nueva
            avisar(aviso, nivel: .success)
        } catch {
            avisar("No he podido guardar la memoria", nivel: .error, motivo: "memoria_no_guarda")
        }
    }

    private func guardar(_ nuevos: AtajosAprendidos, aviso: String) {
        do {
            try nuevos.guardar(en: archivo)
            atajos = nuevos
            avisar(aviso, nivel: .success)
        } catch {
            avisar("No he podido guardar los atajos", nivel: .error, motivo: "atajos_no_guarda")
        }
    }

    private func ejecutar(_ acciones: [AccionAsistente]) async -> String {
        var resumen: [String] = []
        let musica = NotchMusicService.shared
        for accion in acciones {
            guard !Task.isCancelled else { break }
            switch accion {
            case let .musica(orden):
                guard let p = musica.playback else {
                    resumen.append("No suena nada")
                    continue
                }
                let command: NotchMusicService.Command?
                switch orden {
                case .siguiente: command = .next
                case .anterior: command = .previous
                case .pausar: command = p.isPlaying ? .toggle : nil
                case .reanudar: command = p.isPlaying ? nil : .toggle
                }
                if let command, musica.canPerform(command) {
                    _ = musica.send(command)
                }
                resumen.append(orden.hecho)
            case let .abrirWeb(direccion):
                if let url = URL(string: direccion), NSWorkspace.shared.open(url) {
                    resumen.append("Abierta \(url.host() ?? direccion)")
                } else {
                    resumen.append("No he podido abrir \(direccion)")
                }
            case let .ajuste(ajuste):
                resumen.append(AjustesPorVoz.aplicar(ajuste, con: EfectosDelMac()))
            case let .fichero(orden):
                // Spotlight es síncrono: fuera del hilo principal, para no congelar la isla.
                resumen.append(await Task.detached { FicherosPorVoz.ejecutar(orden, disco: DiscoDelMac()) }.value)
            case let .abrirApp(nombre):
                guard let url = buscarApp(nombre) else {
                    resumen.append("No encuentro la app \(nombre)")
                    continue
                }
                let configuracion = NSWorkspace.OpenConfiguration()
                configuracion.activates = false
                do {
                    _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuracion)
                    resumen.append("Abierta \(nombre)")
                } catch {
                    resumen.append("No he podido abrir \(nombre)")
                }
            case .colocar, .ladoALado, .minimizar:
                resumen.append(ColocadorVentanas.ejecutar(accion) ?? "")
            case .hora, .fecha:
                resumen.append(HoraPorVoz.responder(accion, ahora: Date()) ?? "No sé qué hora es allí")
            case let .temporizador(minutos):
                resumen.append(temporizador(minutos))
            case .captura:
                resumen.append(capturaDePantalla())
            case let .vigilar(plantilla):
                resumen.append(vigilar(plantilla))
            case let .manos(peticion):
                // También desde un atajo aprendido: cada vez se pregunta.
                resumen.append(await confirmarManos(peticion))
            case let .delicada(delicada):
                // Igual que las manos: nunca sin el Sí de Alex en la isla, tampoco desde un atajo.
                resumen.append(await confirmarDelicada(delicada))
            }
        }
        return resumen.joined(separator: " · ")
    }

    /// 12-12: el temporizador de la isla de Openbar (`NotchTimerService`), el mismo que se pone a mano.
    private func temporizador(_ minutos: Int) -> String {
        let servicio = NotchTimerService.shared
        guard NotchTimerSupport.isEnabled() else { return "El temporizador de la isla está apagado en Openbar" }
        guard !servicio.session.hasSession else { return "Ya hay un temporizador en la isla: no pongo otro" }
        let limitado = NotchTimerSupport.timerMinutes(minutos)
        servicio.start(mode: .timer, minutes: limitado)
        guard servicio.session.hasSession else { return "No he podido poner el temporizador" }
        return "Temporizador de \(limitado) min" + (limitado < minutos ? ", el máximo de la isla" : "")
    }

    /// 13-12: Observar de la isla con una plantilla; el selector de zona queda abierto para que Alex la marque.
    private func vigilar(_ plantilla: NotchWatchPreset) -> String {
        guard NotchWatchSupport.isEnabled() else { return "Observar está apagado en Openbar" }
        guard Permissions.shared.screenRecording else {
            NotchWatchService.shared.start(plantilla)
            return "Para vigilar una zona necesito el permiso de Grabación de pantalla"
        }
        NotchWatchService.shared.start(plantilla)
        return "Marca la zona: te aviso \(plantilla.avisoHablado)"
    }

    /// 12-12: la captura de pantalla completa de Openbar (`ScreenshotService`), con sus ajustes de siempre.
    private func capturaDePantalla() -> String {
        guard AppFeature.screenshot.isAvailable else { return "La captura de pantalla de Openbar está apagada" }
        guard Permissions.shared.screenRecording else {
            // Openbar pide el permiso en su sitio; la captura no se hace hasta tenerlo.
            ScreenshotService.shared.captureFullScreen()
            return "Para la captura necesito el permiso de Grabación de pantalla"
        }
        ScreenshotService.shared.captureFullScreen()
        return "Captura de pantalla hecha"
    }

    /// Pregunta en la isla y solo actúa con un Sí a tiempo: un No, el plazo o la isla cerrada no hacen nada.
    private func confirmarManos(_ peticion: PeticionManos) async -> String {
        let este = turno
        // Leer el árbol AX bloquea: fuera del hilo principal. Preparar y ejecutar no guardan estado.
        let plan = await Task.detached {
            ManosConConfirmacion(efectos: EfectosManosDelMac(), reloj: Date.init).preparar(peticion)
        }.value
        guard turno == este, !Task.isCancelled else { return "" }
        let elegido: PlanManos
        switch plan {
        case let .fallo(texto):
            manosSinHacer = true
            return texto
        case let .plan(p): elegido = p
        }
        let id = manos.registrar(elegido, peticion: peticion)
        mostrar((caja ?? .escuchando).preguntar(elegido.pregunta, id: id, delicado: elegido.delicado))
        plazoManos?.cancel()
        plazoManos = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(self?.manos.plazo ?? 15))
            guard !Task.isCancelled, let self, let texto = self.manos.vencer() else { return }
            self.seguirManos(id, .decir(texto))
        }
        let respuesta = await withCheckedContinuation { esperaManos = (id, $0) }
        switch respuesta {
        case .ignorar:
            manosSinHacer = true
            return ""
        case let .decir(texto):
            manosSinHacer = true
            return texto
        case let .actuar(pendiente):
            mostrar((caja ?? .escuchando).pensar())
            let hecho = await Task.detached {
                ManosConConfirmacion(efectos: EfectosManosDelMac(), reloj: Date.init).ejecutar(pendiente)
            }.value
            // «Escrito … · No veo el botón»: se escribió, pero la orden no se completó.
            if !(hecho.hasPrefix("Escrito \"") || hecho.hasPrefix("Pulsado \"")) || hecho.contains(" · ") {
                manosSinHacer = true
            }
            return hecho
        }
    }

    /// Resuelve, pregunta en la isla y solo con un Sí a tiempo lo hace; un No, el plazo o la isla cerrada no hacen nada.
    private func confirmarDelicada(_ accion: AccionDelicada) async -> String {
        let este = turno
        let plan = delicadas.preparar(accion)
        let id: Int
        switch plan {
        case let .decir(texto):
            manosSinHacer = true
            return texto
        case let .preguntar(nuevo, pregunta, grave):
            id = nuevo
            guard turno == este, !Task.isCancelled else {
                _ = delicadas.cerrar(id)
                return ""
            }
            mostrar((caja ?? .escuchando).preguntar(pregunta, id: id, delicado: grave))
        }
        plazoDelicada?.cancel()
        plazoDelicada = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(self?.delicadas.plazo ?? 15))
            guard !Task.isCancelled, let self, let texto = self.delicadas.vencer() else { return }
            self.seguirDelicada(id, .decir(texto))
        }
        let respuesta = await withCheckedContinuation { esperaDelicada = (id, $0) }
        switch respuesta {
        case .ignorar:
            manosSinHacer = true
            return ""
        case let .decir(texto):
            manosSinHacer = true
            return texto
        case let .actuar(resuelta):
            mostrar((caja ?? .escuchando).pensar())
            let resultado = await delicadas.ejecutar(resuelta)
            if !resultado.hecho { manosSinHacer = true }
            return resultado.texto
        }
    }

    private func seguirDelicada(_ id: Int, _ respuesta: RespuestaDelicada) {
        guard let espera = esperaDelicada, espera.id == id else { return }
        esperaDelicada = nil
        plazoDelicada?.cancel()
        plazoDelicada = nil
        espera.seguir.resume(returning: respuesta)
    }

    /// Los botones Sí / No de la caja.
    func responderManos(_ id: Int, si: Bool) {
        if esperaDelicada?.id == id {
            let respuesta = delicadas.responder(id, si: si)
            guard respuesta != .ignorar else { return }
            seguirDelicada(id, respuesta)
            return
        }
        let respuesta = manos.responder(id, si: si)
        guard respuesta != .ignorar else { return }
        seguirManos(id, respuesta)
    }

    /// La isla quitó la pregunta (otro aviso, la ✕, se acabó su tiempo): no se hace nada.
    func preguntaFuera(_ id: Int) {
        if esperaDelicada?.id == id {
            guard let texto = delicadas.cerrar(id) else { return }
            seguirDelicada(id, .decir(texto))
            return
        }
        guard let texto = manos.cerrar(id) else { return }
        seguirManos(id, .decir(texto))
    }

    private func seguirManos(_ id: Int, _ respuesta: RespuestaManos) {
        guard let espera = esperaManos, espera.id == id else { return }
        esperaManos = nil
        plazoManos?.cancel()
        plazoManos = nil
        espera.seguir.resume(returning: respuesta)
    }

    private func buscarApp(_ nombre: String) -> URL? {
        let fm = FileManager.default
        let directorios = [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"),
                           URL(fileURLWithPath: "/System/Applications/Utilities"),
                           fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        let alias = NombreApp.alias
        let clave = Asistente.plegar(nombre)
        for directorio in directorios {
            let apps = (try? fm.contentsOfDirectory(at: directorio, includingPropertiesForKeys: [.localizedNameKey])) ?? []
            for app in apps where app.pathExtension.lowercased() == "app" {
                let base = Asistente.plegar(app.deletingPathExtension().lastPathComponent)
                let localizado = (try? app.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? ""
                let visible = Asistente.plegar((localizado as NSString).deletingPathExtension)
                if base == clave || visible == clave || base == alias[clave] { return app }
            }
        }
        return nil
    }

    private func iniciarTurno() -> Int {
        turno &+= 1
        trabajo?.cancel()
        trabajo = nil
        reloj?.cancel()
        reloj = nil
        respondiendo = false
        cancelarClaude?()
        cancelarClaude = nil
        // B9: el recuadro de «mira esto» es de su turno; otro turno, la ✕ o parar lo quitan.
        RecuadroZona.shared.quitar()
        // Un turno nuevo, la ✕ o parar el asistente dejan sin respuesta la pregunta de manos: no se hace nada.
        if let id = esperaManos?.id { preguntaFuera(id) }
        if let id = esperaDelicada?.id { preguntaFuera(id) }
        return turno
    }

    private func preguntar(_ texto: String, imagen: String? = nil, captura: ZonaEnPantalla.Captura? = nil) {
        let este = iniciarTurno()
        let fm = FileManager.default
        guard let ruta = [fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/claude").path,
                          "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first(where: { fm.isExecutableFile(atPath: $0) }) else {
            CapturaPantalla.borrar(imagen)
            avisar("No encuentro claude", nivel: .error, motivo: "claude_no_encontrado")
            return
        }
        let temporal = fm.temporaryDirectory.appendingPathComponent(CarpetaDelAsistente.prefijo + UUID().uuidString)
        do {
            let cwd = temporal.appendingPathComponent("cwd")
            try fm.createDirectory(at: cwd, withIntermediateDirectories: true)
            var entorno = ProcessInfo.processInfo.environment
            entorno.removeValue(forKey: "CLAUDE_CODE_SESSION_ID")
            let contexto = memoria.contexto()
            let argumentos = imagen.map {
                MiraEsto.argumentos(texto, imagen: $0, memoria: contexto)
                    + ["--add-dir", URL(fileURLWithPath: $0).deletingLastPathComponent().path]
            } ?? PreguntaRapida.argumentos(texto, memoria: contexto, ahora: Date())
            let claude = Process()
            claude.executableURL = URL(fileURLWithPath: ruta)
            claude.arguments = argumentos
            claude.currentDirectoryURL = cwd
            claude.environment = entorno
            claude.standardInput = FileHandle.nullDevice
            // 12-12 (streaming): stream-json por una tubería que se vacía según llega, así una respuesta larga no la
            // bloquea; el texto se pinta a trozos y la respuesta, con la línea `result`, sin esperar a que salga.
            let tuberia = Pipe()
            claude.standardOutput = tuberia
            claude.standardError = FileHandle.nullDevice
            let lector = LectorClaude()
            let llamada = LlamadaClaude(turno: este, conImagen: imagen != nil, captura: captura)
            tuberia.fileHandleForReading.readabilityHandler = { [weak self] salida in
                let datos = salida.availableData
                let cerrada = datos.isEmpty
                if cerrada { salida.readabilityHandler = nil }
                let eventos = cerrada ? lector.cerrar() : lector.leer(datos)
                guard cerrada || !eventos.isEmpty else { return }
                // En orden: cada trozo se encola en el hilo principal antes de leer el siguiente.
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.seguirClaude(llamada, eventos, salidaCerrada: cerrada) } }
            }
            claude.terminationHandler = { [weak self] terminado in
                let codigo = terminado.terminationStatus
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        CapturaPantalla.borrar(imagen)
                        try? FileManager.default.removeItem(at: temporal)
                        self?.seguirClaude(llamada, [], codigo: codigo)
                    }
                }
            }
            try claude.run()
            cancelarClaude = {
                if claude.isRunning { claude.terminate() }
                CapturaPantalla.borrar(imagen)
                try? fm.removeItem(at: temporal)
            }
            let actual = caja ?? .escuchando
            mostrar(imagen == nil ? actual.pensar() : actual.mirar())
            reloj = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                guard let self, self.turno == este else { return }
                _ = self.iniciarTurno()
                self.avisar("Sin respuesta a tiempo", nivel: .error, motivo: "claude_plazo_30s")
            }
        } catch {
            CapturaPantalla.borrar(imagen)
            try? fm.removeItem(at: temporal)
            avisar("No se pudo obtener respuesta", nivel: .error, motivo: "claude_no_lanza")
        }
    }

    /// Lo que llega de claude (12-12): los trozos se pintan según llegan y la línea `result` da la respuesta. Sin
    /// ella, cuando la salida se cierra y el proceso sale, con lo que haya llegado y su código.
    private func seguirClaude(_ llamada: LlamadaClaude, _ eventos: [FlujoClaude.Evento], salidaCerrada: Bool = false,
                              codigo: Int32? = nil) {
        if salidaCerrada { llamada.salidaCerrada = true }
        if let codigo {
            llamada.codigo = codigo
            if turno == llamada.turno { cancelarClaude = nil }
        }
        guard turno == llamada.turno, !llamada.respondida else { return }
        for evento in eventos {
            switch evento {
            case let .parcial(texto):
                llamada.texto = texto
                // «mira esto» no se pinta a trozos: su última línea es la zona.
                guard !llamada.conImagen, let visible = PreguntaRapida.parcial(texto) else { continue }
                respondiendo = true
                mostrar((caja ?? .escuchando).responder(visible))
            case let .fin(texto, error):
                responderClaude(llamada, salida: texto, codigo: error ? 1 : 0)
                return
            }
        }
        if llamada.salidaCerrada, let codigo = llamada.codigo {
            responderClaude(llamada, salida: llamada.texto, codigo: codigo)
        }
    }

    private func responderClaude(_ llamada: LlamadaClaude, salida: String, codigo: Int32) {
        llamada.respondida = true
        reloj?.cancel()
        reloj = nil
        respondiendo = false
        let limpio = llamada.conImagen ? Senal.leer(salida).texto : salida
        if let respuesta = PreguntaRapida.respuesta(salida: limpio, codigo: codigo) {
            mostrar((caja ?? .escuchando).responder(respuesta))
            RecuadroZona.shared.responder(salida, captura: llamada.captura)
        } else {
            avisar("No se pudo obtener respuesta", nivel: .error,
                   motivo: codigo == 0 ? "claude_sin_texto" : "claude_rc=\(codigo)")
        }
    }

    /// Las ondas de «escuchando»: el nivel del micrófono unas 15 veces por segundo mientras se graba.
    private func medir() {
        medidor?.cancel()
        NivelVozEnVivo.shared.reiniciar()
        medidor = Task { @MainActor [weak self] in
            while let self, self.grabando, !Task.isCancelled {
                NivelVozEnVivo.shared.empujar(rms: self.microfono.nivel())
                try? await Task.sleep(for: .milliseconds(66))
            }
        }
    }

    /// La caja de la isla en lugar del aviso pasajero; nil la quita.
    private func mostrar(_ nueva: CajaAsistente?) {
        caja = nueva
        if let nueva, !nueva.trabajando {
            if let desde = rutaDesde {
                let ms = Int(Date().timeIntervalSince(desde.inicio) * 1000)
                if !respondiendo {
                    rutaDesde = nil
                    DiagnosticsLog.info("assistant", "asistente: ruta \(desde.ruta) → respuesta \(ms) ms")
                } else if !desde.primerTexto {
                    rutaDesde?.primerTexto = true
                    DiagnosticsLog.info("assistant", "asistente: ruta \(desde.ruta) → primer texto \(ms) ms")
                }
            }
            if !respondiendo { actividad.cerrar() }
        }
        guard let nueva else {
            actividad.cerrar()
            // Fuera de la pila: `stop()` llega también mientras la isla se desmonta.
            DispatchQueue.main.async { NotchService.shared.dismissAssistant() }
            return
        }
        _ = NotchService.shared.show(NotchNotice(event: .sessions, title: "Asistente", detail: nueva.anuncio, symbol: nueva.simbolo, assistant: nueva))
    }

    /// `motivo`: lo que queda en el registro de un error (12-12), nunca lo que dijo Alex.
    private func avisar(_ texto: String, nivel: IslandProtocol.Level = .info, motivo: String? = nil) {
        if nivel == .error { DiagnosticsLog.info("assistant", "asistente: error \(motivo ?? "sin_motivo")") }
        let actual = caja ?? .escuchando
        switch nivel {
        case .error: mostrar(actual.fallo(texto))
        case .success: mostrar(actual.hecho(texto))
        case .info: mostrar(actual.avisar(texto))
        }
    }
}

/// Lo que se sabe de una llamada a claude mientras llega (12-12).
@MainActor private final class LlamadaClaude {
    let turno: Int
    let conImagen: Bool
    let captura: ZonaEnPantalla.Captura?
    var texto = ""
    var respondida = false
    var salidaCerrada = false
    var codigo: Int32?

    init(turno: Int, conImagen: Bool, captura: ZonaEnPantalla.Captura?) {
        self.turno = turno
        self.conImagen = conImagen
        self.captura = captura
    }
}
