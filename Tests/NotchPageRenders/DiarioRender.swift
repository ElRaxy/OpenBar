// SPDX-License-Identifier: GPL-3.0-or-later
//
// Fixed session samples for Alex's island diary. Only views whose visible
// state comes from the samples are drawn; private live state stays untouched.

import SwiftUI

@MainActor
enum DiarioRender {
    static func run() {
        let now = SessionsPageRender.now
        let text = FeatureStrings.notchClaudeSessions(L10n.shared.language)

        // A multiline command alone does not require the inspector. A long
        // comment also crosses its preview limit, exposing the full-read action.
        let command = """
        git status --short
        git diff --check
        git diff --stat
        """ + "\n# " + String(repeating: "Revisar los cambios. ", count: 500)
        let content = PermissionContent(full: command, complete: true, originalLength: command.unicodeScalars.count)
        let permission = ClaudePermission(
            requestID: "diario-permiso-bash", tool: "Bash", summary: "Revisar los cambios de la isla",
            detail: content.preview, content: content, offersAlways: true,
            since: now.addingTimeInterval(-90))
        let waiting = SessionsPageRender.session(
            "diario-permiso", "Diario de la isla", .waitingPermission, since: 90,
            title: "Revisar los cambios antes de continuar", permission: permission)

        PageRender.expect(waiting.phase == .waitingPermission && waiting.permission?.tool == "Bash"
                          && waiting.permission?.content?.requiresInspection == true && content.available,
                          "sesion-detalle: la sesión espera un permiso Bash con acceso a leer el comando completo")
        // omitido: sesion-detalle: NotchClaudeSessionDetailView observa servicios privados sin inyección de muestras y usa TimelineView; PermissionCard y ReplyField también dependen de servicios privados.

        PageRender.expect(command.split(separator: "\n").count > 1 && content.full == command
                          && content.truncated && content.available,
                          "comando-completo: el comando conserva varias líneas y supera la vista previa sin exceder el visor")
        // omitido: NotchFullCommandView es private (comando-completo); su única llamada depende de una inspección privada obtenida del servicio, sin entrada internal para la muestra.
        // Its NSViewRepresentable may draw blank through PageRender's cacheDisplay.

        let tasks = ClaudeTaskProgress(
            done: 3, total: 5, current: "Revisar el detalle de sesión",
            items: [
                ClaudeTaskItem(title: "Preparar las muestras", state: .done),
                ClaudeTaskItem(title: "Dibujar el anillo de tareas", state: .done),
                ClaudeTaskItem(title: "Ajustar la tarjeta de reanudación", state: .done),
                ClaudeTaskItem(title: "Revisar el detalle de sesión", state: .current),
                ClaudeTaskItem(title: "Validar las capturas", state: .pending),
            ])
        let working = SessionsPageRender.session(
            "diario-tareas", "Renders de Openbar", .generating, since: 180,
            title: "Preparar las capturas del diario", tasks: tasks)
        let closedSessions = [working, waiting]
        PageRender.expect(closedSessions.contains { $0.phase.isWorking }
                          && closedSessions.contains { $0.phase.isWaiting },
                          "isla-cerrada: hay una sesión trabajando y otra esperando")
        // omitido: isla-cerrada: NotchClaudeSessionStrip lee counts de ClaudeSessionService y cuotas de AgentUsageService privados; no admite una lista de sesiones de muestra.

        PageRender.expect(tasks.done == 3 && tasks.total == 5 && tasks.items.count == 5
                          && tasks.items.filter { $0.state == .done }.count == 3
                          && tasks.items.filter { $0.state == .current }.count == 1
                          && tasks.items.filter { $0.state == .pending }.count == 1 && !tasks.finished,
                          "progreso-tareas: hay tres tareas hechas de cinco, una actual y una pendiente")
        PageRender.render("progreso-tareas", height: PageRender.contentHeight, settings: PageRender.settings()) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    // A 32 pt ring leaves room for its stroke beside the title.
                    NotchTaskRing(tasks: tasks, tint: working.tint)
                        .frame(width: 32, height: 32)
                    Text("Preparar las capturas del diario")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                }
                NotchTaskChecklist(tasks: tasks, tint: working.tint, text: text, rows: tasks.total)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }

        let resetsAt = now.addingTimeInterval(15 * 60)
        let resume = SessionAutoContinue(state: .scheduled, resetsAt: resetsAt,
                                        dueAt: resetsAt.addingTimeInterval(60), on: true)
        var limited = SessionsPageRender.session(
            "diario-limite", "Revisión de la isla", .limited, since: 5 * 60,
            title: "Continuar la revisión al recuperar la cuota")
        limited.limitStop = ClaudeLimitStop(at: limited.phaseSince, resetsAt: resetsAt, kind: .session)
        limited.autoContinue = resume
        PageRender.expect(limited.phase == .limited && limited.limitStop?.holds(at: now) == true
                          && limited.autoContinue == resume && resume.state == .scheduled && resume.on
                          && resume.resetsAt > now && resume.dueAt.timeIntervalSince(resetsAt) == 60,
                          "limite-reanudar: el límite sigue vigente y la reanudación está prevista un minuto después del reinicio")
        PageRender.render("limite-reanudar", height: PageRender.contentHeight, settings: PageRender.settings()) {
            NotchSessionContinueCard(session: limited, resume: resume, now: now, text: text)
                // The switch's setter calls the live service; a render only reads the sample.
                .allowsHitTesting(false)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }

        let voice = VoiceChatReading(muted: true, deafened: true)
        PageRender.expect(voice.active && voice.muted && voice.deafened,
                          "tira-voz: la muestra fija tiene el micrófono silenciado y los auriculares desactivados")
        // omitido: tira-voz: NotchVoiceStrip observa DiscordVoiceService.shared privado, sin inyección de snapshot ni niveles; solo muestra marcas de silencio y auriculares.
    }
}

// DiarioRender.run()
