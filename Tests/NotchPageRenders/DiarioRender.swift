// SPDX-License-Identifier: GPL-3.0-or-later
//
// Fixed session samples for Alex's island diary. Only views whose visible
// state comes from the samples are drawn; private live state stays untouched.

import SwiftUI

private let diarioCommand = """
cd ~/proyecto
swift build -c release
./scripts/firmar.sh Openbar.app
"""

@MainActor
enum DiarioRender {
    static func run() {
        let now = SessionsPageRender.now
        let text = FeatureStrings.notchClaudeSessions(L10n.shared.language)

        let content = PermissionContent(full: diarioCommand, complete: true, originalLength: diarioCommand.unicodeScalars.count)
        let permission = ClaudePermission(
            requestID: "diario-permiso-bash", tool: "Bash", summary: "Revisar los cambios de la isla",
            detail: content.preview, content: content, offersAlways: true,
            since: now.addingTimeInterval(-90))
        let waiting = SessionsPageRender.session(
            "diario-permiso", "Diario de la isla", .waitingPermission, since: 90,
            title: "Revisar los cambios antes de continuar", permission: permission)

        PageRender.expect(waiting.phase == .waitingPermission && waiting.permission == permission
                          && permission.tool == "Bash" && permission.content?.full == diarioCommand
                          && diarioCommand.split(separator: "\n").count == 3 && content.available,
                          "sesion-detalle: la sesión espera ese permiso Bash con un comando de tres líneas")
        PageRender.render("sesion-detalle", height: PageRender.contentHeight, settings: PageRender.settings()) {
            NotchClaudeSessionDetailView(session: waiting,
                                        size: CGSize(width: PageRender.islandWidth, height: PageRender.contentHeight))
                .allowsHitTesting(false)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        // The permission card alone, as it sits on the session's page.
        PageRender.render("permiso", height: 220, settings: PageRender.settings()) {
            NotchClaudeSessionPermissionCard(session: waiting, text: text, open: {})
                .allowsHitTesting(false)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        // The notice a denying rule brings, built as IslandNoticeService.ruleDenied builds it (#513).
        let regla = IslandNotice(id: "regla", kind: .notice(.error), source: "Openbar", title: waiting.name,
                                 text: text.deniedByRule("Bash(rm -rf *)"), project: waiting.cwd, date: now)
        PageRender.expect(regla.text?.contains("Bash(rm -rf *)") == true && regla.kind == .notice(.error),
                          "aviso-regla: the notice names the rule and reads as an error")
        PageRender.render("aviso-regla", height: 120, settings: PageRender.settings()) {
            NotchIslandNoticeStack(notices: [regla], now: now, text: text)
                .allowsHitTesting(false)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }

        PageRender.expect(!diarioCommand.isEmpty && content.full == diarioCommand,
                          "comando-completo: el visor recibe el mismo comando no vacío del permiso")
        PageRender.render("comando-completo", height: 120, settings: PageRender.settings()) {
            // El visor usa AppKit; la captura debe comprobar que las tres líneas se dibujan.
            NotchFullCommandView(text: diarioCommand, shown: {})
                .frame(height: 120)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(.black)
        }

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
        let counts = ClaudeSessionCounts(working: 1, waiting: 1)
        PageRender.expect(counts.working == 1 && counts.waiting == 1 && !counts.isEmpty,
                          "isla-cerrada: hay una sesión trabajando y otra esperando")
        PageRender.render("isla-cerrada", height: 60, settings: PageRender.settings()) {
            HStack(spacing: 8) {
                NotchClaudeSessionStripMark(counts: counts, size: 14)
                NotchClaudeSessionStripCounts(counts: counts, size: 13)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }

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

        // revisar: VoiceChatReading solo admite muted y deafened; su API no permite fijar niveles de audio.
        let voice = VoiceChatReading(muted: true, deafened: true)
        PageRender.expect(voice.active && voice.muted && voice.deafened,
                          "tira-voz: la muestra fija tiene el micrófono silenciado y los auriculares desactivados")
        PageRender.render("tira-voz", height: 60, settings: PageRender.settings()) {
            NotchVoiceMarks(reading: voice, size: 13, spacing: DiscordVoiceSupport.stripMarkSpacing)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// DiarioRender.run()
