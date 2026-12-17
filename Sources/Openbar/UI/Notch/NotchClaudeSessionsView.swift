// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The Sessions page: every running Claude Code session, the ones waiting on
/// the person first, and one session's page when a row is chosen.
struct NotchClaudeSessionsView: View {
    let size: CGSize
    @ObservedObject private var service = ClaudeSessionService.shared
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var away = NotchAwayCard.shared
    @Environment(\.notchSettingsPreview) private var preview
    @Environment(\.notchSessionsInPanel) private var inPanel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(DefaultsKey.notchSessionsBuddies) private var buddies = true
    @AppStorage(DefaultsKey.notchSessionsGrouping) private var groupingRaw = NotchSessionGrouping.none.rawValue
    @AppStorage(DefaultsKey.notchSessionsCollapsedGroups) private var collapsedRaw = ""
    @AppStorage(DefaultsKey.notchSessionsRecentEnabled) private var recentEnabled = true
    @ObservedObject private var recent = NotchRecentModel.shared
    /// Notices and questions from `openbar` and scripts (#410).
    @ObservedObject private var notices = IslandNoticeService.shared
    /// The agents Map's group (VanguardIA fork): only what the Map knows and the list doesn't.
    @AppStorage(DefaultsKey.notchMapaAgentes) private var mapaAgentes = false
    @ObservedObject private var mapa = MapaService.shared
    /// The plan quotas in each agent's group header (VanguardIA fork).
    @ObservedObject private var usage = AgentUsageService.shared
    @ObservedObject private var codexResets = AgentCodexResetService.shared
    @AppStorage(DefaultsKey.notchAgentsEnabled) private var agentsEnabled = false

    private var text: NotchClaudeSessionStrings { FeatureStrings.notchClaudeSessions(l10n.language) }
    private var grouping: NotchSessionGrouping { NotchSessionGrouping(rawValue: groupingRaw) ?? .none }

    /// The open page's session, with the ask the queue opened it on (#269).
    private var focused: ClaudeSession? {
        guard !preview else { return nil }
        return service.focusedSession
    }

    private var queue: NotchPermissionQueue { NotchPermissionQueue(service.listedSessions) }

    /// The Map's group, while it has something to show (VanguardIA fork).
    private var tarjetaMapa: MapaTarjeta? { !preview && mapaAgentes ? mapa.tarjeta : nil }

    /// The rows under the Map's group, which already shows its orchestrator (VanguardIA fork).
    private var filas: [ClaudeSession] {
        MapaTarjeta.sesionesDebajo(service.listedSessions, orquestador: tarjetaMapa?.orquestador?.id)
    }

    /// The quotas show in the agents' headers: read them as the AI page would (VanguardIA fork).
    private var cuotasALaVista: Bool {
        _ = agentsEnabled
        return !preview && grouping == .agent && NotchAgentSupport.isEnabled()
    }

    private func cuota(_ group: NotchSessionGroup, now: Date) -> NotchSessionLimitsSupport.GroupQuota? {
        guard !preview else { return nil }
        _ = agentsEnabled
        return NotchSessionLimitsSupport.groupQuota(group.provider, grouping: grouping,
                                                    agentsOn: NotchAgentSupport.isEnabled(),
                                                    snapshot: usage.snapshot,
                                                    codexResets: codexResets.summary?.available, now: now)
    }

    /// The session whose Clawd is being dressed, over its own page.
    private var dressing: ClaudeSession? {
        guard buddies, let focused, service.dressingID == focused.id else { return nil }
        return focused
    }

    var body: some View {
        Group {
            if away.isShown, !preview {
                NotchAwayCardView(size: size, text: text)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.96, anchor: .top).combined(with: .opacity))
            } else if service.composingSession, !preview {
                NotchClaudeNewSessionView(text: text)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            } else if let dressing {
                NotchClawdWardrobeView(session: dressing, size: size)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            } else if let focused {
                NotchClaudeSessionDetailView(session: focused, size: size)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            } else if recentShown {
                // Sessions that ended (#332), in place of the running ones.
                NotchRecentPage(text: text)
                    .notchBand(leading: { bandLeading }, trailing: { NotchRecentClearButton(text: text) })
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            } else if (service.sessions.isEmpty && (preview || notices.items.isEmpty) && (preview || !hasLater))
                        || (preview && service.listedSessions.isEmpty) {
                NotchEmptyView(symbol: NotchModule.sessions.symbol, message: text.emptyTitle + "\n" + text.emptyDetail)
                    .notchBand(leading: { if !preview { NotchRecentToggle(text: text) } }, trailing: { newSessionButton })
                    .preference(key: NotchSessionsListHeightKey.self, value: NotchSessionsListHeightKey.empty)
            } else {
                list.transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: focused?.id)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: dressing?.id)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: service.composingSession)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82), value: away.isShown)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: recentShown)
        .onAppear { if !preview { service.refreshRecent() } }
        .onChange(of: recentEnabled) { _, on in
            if !on { recent.open = false }
            service.refreshRecent()
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .environment(\.locale, l10n.language.formattingLocale())
        .onChange(of: [focused?.id, dressing?.id, service.composingSession ? "new" : nil, recentShown ? "recent" : nil],
                  initial: true) { _, _ in
            guard !preview else { return }
            if service.composingSession {
                NotchSessionsHost.setPageLayer(inPanel: inPanel, close: {
                    // Start at…'s picker closes first (#512).
                    if let close = service.closeLaterPicker { close() } else { service.composingSession = false }
                })
                return
            }
            // Escape goes back from Recent to the running sessions.
            if recentShown, focused == nil {
                NotchSessionsHost.setPageLayer(inPanel: inPanel, close: { recent.open = false })
                return
            }
            // Escape steps back from the wardrobe to the page, and from the
            // page to the list, before it closes the island.
            let close: (() -> Void)?
            switch NotchClaudeSessionsSupport.pageLayer(focused: focused?.id, dressing: dressing?.id) {
            case .wardrobe: close = { service.dress(nil) }
            case .session: close = { service.focus(nil) }
            case nil: close = nil
            }
            NotchSessionsHost.setPageLayer(inPanel: inPanel, close: close)
        }
        // Clawds turned off take their wardrobe with them, and ⌘Y, ⌘N and
        // ⌘T answer the page again.
        .onChange(of: buddies) { _, shown in
            if !shown { service.dress(nil) }
        }
        .onDisappear {
            guard !preview else { return }
            NotchSessionsHost.setPageLayer(inPanel: inPanel, close: nil)
            // The other place took the sessions over (#331): the island from
            // the menu bar's panel, or the panel from the island. Its page
            // keeps the session and the card open.
            let notch = NotchService.shared
            let handedOver = inPanel ? notch.expanded && notch.selected == .sessions : SessionsMenuBar.shared.panelShown
            guard !handedOver else { return }
            // The card goes with the island: closed, or opened on something else.
            NotchAwayCard.shared.close(collapse: false)
            // The island opens on the list again; a notice or the strip
            // choose a session after the page appears.
            service.focus(nil)
            service.composingSession = false
            recent.open = false
        }
    }

    /// The notices and questions on top, and those filed in a project's
    /// group while the list is grouped by project (#410). A folded group
    /// files none: its rows go on top, where a question can't go unseen.
    /// `filas` leaves «Olvidadas» out, so a notice never files in a group that isn't shown (VanguardIA fork).
    private func placedNotices(_ filas: [ClaudeSession]) -> (top: [IslandNotice], grouped: [String: [IslandNotice]]) {
        let folded = Set(NotchSessionGroupStore.keys(collapsedRaw))
        let groups: Set<String>? = grouping == .project
            ? Set(NotchSessionGroups.groups(filas, by: grouping).map(\.key)).subtracting(folded) : nil
        return IslandNoticeBoard.placement(notices.items, groups: groups)
    }

    /// Something scheduled or kept unsent, which the list shows even with no session (#512).
    private var hasLater: Bool {
        !service.scheduled.isEmpty || !SessionSchedule.unsent(service.queuedPrompts).isEmpty
    }

    /// Recent shows in place of the list: asked for, on, and nothing else in front.
    private var recentShown: Bool { recent.open && recentEnabled && !preview }

    /// How the list is laid out, and the clock that turns to Recent (#233, #332).
    private var bandLeading: some View {
        HStack(spacing: 6) {
            NotchSessionGroupingSwitch(text: text)
            if !preview { NotchRecentToggle(text: text) }
        }
    }

    private var list: some View {
        let queue = queue
        return TimelineView(.periodic(from: .now, by: 1)) { context in
            // The ones waiting hours on your reply go last, in «Olvidadas» (VanguardIA fork).
            let reparto = SesionesOlvidadas.separar(filas, ahora: context.date)
            let placed = placedNotices(reparto.resto)
            ScrollView {
                // One gap between the Map, the groups and «Olvidadas» (VanguardIA fork).
                VStack(spacing: FilaSesion.entreGrupos) {
                    // Notices and questions from scripts, above everything
                    // else unless they sit in their project's group (#410).
                    if !preview, !placed.top.isEmpty {
                        NotchIslandNoticeStack(notices: placed.top, now: context.date, text: text)
                            .padding(.bottom, 4)
                    }
                    if let tarjeta = tarjetaMapa {
                        grupoMapa(tarjeta, now: context.date)
                    }
                    // More than one ask waiting: all of them first, in one queue (#269).
                    if queue.shows, !preview {
                        NotchPermissionQueueView(queue: queue, text: text)
                            .padding(.bottom, 4)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }
                    // Sessions to start later, and prompts kept unsent (#512).
                    if !preview, hasLater {
                        NotchScheduledSection(now: context.date, text: text)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }
                    if grouping == .none {
                        LazyVStack(spacing: FilaSesion.entreFilas) {
                            ForEach(reparto.resto) { session in row(session, now: context.date) }
                        }
                        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85),
                                   value: reparto.resto.map(\.id))
                    } else {
                        grouped(reparto.resto, notices: placed.grouped, now: context.date)
                    }
                    if !reparto.olvidadas.isEmpty {
                        grupoOlvidadas(reparto.olvidadas, now: context.date)
                    }
                    // "3 hidden" and Show (#310).
                    if !preview { NotchHiddenSessionsFooter(text: text) }
                    if !preview { NotchVoiceHintFooter(text: text, now: context.date) }
                }
                .padding(.bottom, 4)
                // The menu bar's panel fits itself to the list (#331).
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: NotchSessionsListHeightKey.self, value: proxy.size.height)
                })
            }
            .scrollIndicators(.automatic)
            .notchScrollEdgeFade()
            .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: queue.shows)
            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85),
                       value: reparto.olvidadas.map(\.id))
        }
        // The open island shows every session, so the band leads with how
        // they're laid out rather than counting them again (#233).
        .notchBand(leading: { bandLeading },
                   trailing: { newSessionButton })
        // The Map's group opens as the orchestrator starts waiting on you and folds back as it stops. With no
        // reading (the list just opened) nothing changes, so reopening the island mid-wait keeps your choice.
        .onChange(of: esperaMapa, initial: true) { _, espera in
            guard let espera else { return }
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.34, dampingFraction: 0.86)) {
                mapa.pliegue.espera(espera)
            }
        }
        // The Map is read only with this list on screen; closing it cancels the reading.
        .task(id: mapaAgentes) {
            guard mapaAgentes, !preview else { return }
            await MapaService.shared.vigilar()
        }
        // The quotas are read as often as with the AI page on screen, and only
        // while the headers show them.
        .task(id: cuotasALaVista) {
            guard cuotasALaVista else { return }
            usage.pageDidAppear()
            if NotchAgentSupport.providers().contains(.codex), NotchAgentSupport.cards().contains(.resets) {
                codexResets.refreshIfStale()
            }
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
            usage.pageDidDisappear()
        }
    }

    /// Whether the Map's orchestrator waits on you, while the Map is read (VanguardIA fork).
    private var esperaMapa: Bool? { tarjetaMapa?.orquestadorEspera(service.listedSessions, ahora: Date()) }

    /// The Map's orchestrator, its delegates and the OKs, as one more group on top (VanguardIA fork): folded
    /// unless the orchestrator waits on you or you opened it (`MapaPliegue`).
    private func grupoMapa(_ tarjeta: MapaTarjeta, now: Date) -> some View {
        let sesion = tarjeta.sesionDelOrquestador(service.listedSessions)
        let abiertoFuera = NotchSessionGroupStore.keys(collapsedRaw).contains(MapaPliegue.claveAbierto)
        return NotchMapaGroupView(
            tarjeta: tarjeta, sesion: sesion, nombre: sesion.map(service.displayName),
            cuenta: sesion.flatMap { service.accountLabels[$0.id] }, quickDecisions: !queue.shows,
            collapsed: mapa.pliegue.plegado(abiertoFuera: abiertoFuera), now: now, text: text,
            toggle: {
                withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.34, dampingFraction: 0.86)) {
                    guard mapa.pliegue.pulsar(abiertoFuera: abiertoFuera) != abiertoFuera else { return }
                    collapsedRaw = NotchSessionGroupStore.raw(
                        NotchSessionGroups.toggled(NotchSessionGroupStore.keys(collapsedRaw), key: MapaPliegue.claveAbierto))
                }
            },
            abrirSesion: { service.focus($0) },
            abrirMapa: { mapa.abrirMapa(vista: $0) })
    }

    /// «Olvidadas (N)», always last whatever the grouping, folded until opened (VanguardIA fork).
    private func grupoOlvidadas(_ olvidadas: [ClaudeSession], now: Date) -> some View {
        NotchOlvidadasGroupView(
            sesiones: olvidadas, collapsed: SesionesOlvidadas.plegado(NotchSessionGroupStore.keys(collapsedRaw)),
            text: text,
            toggle: {
                withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.34, dampingFraction: 0.86)) {
                    collapsedRaw = NotchSessionGroupStore.raw(
                        NotchSessionGroups.toggled(NotchSessionGroupStore.keys(collapsedRaw), key: SesionesOlvidadas.claveAbierta))
                }
            },
            fila: { row($0, now: now, atenuada: true) })
    }

    private func row(_ session: ClaudeSession, now: Date, inProject: Bool = false, atenuada: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            NotchClaudeSessionRow(session: session, name: service.displayName(session), now: now, text: text,
                                  account: service.accountLabels[session.id], inProject: inProject,
                                  // The queue above answers it; the row only says it waits.
                                  quickDecisions: preview || !queue.shows, atenuada: atenuada) {
                guard !preview else { return }
                service.focus(session.id)
            }
            // Mute or hide it or its folder (#310).
            .contextMenu { if !preview { NotchSessionQuietMenuItems(session: session, text: text) } }
            // Its agent team's teammates, on a rail from its Clawd (#311).
            NotchTeamRows(session: session, text: text) {
                guard !preview else { return }
                service.focus(session.id)
            }
        }
    }

    /// The list in groups (#233): groups with someone waiting on top, each
    /// folding its rows away.
    private func grouped(_ filas: [ClaudeSession], notices: [String: [IslandNotice]], now: Date) -> some View {
        let groups = NotchSessionGroups.groups(filas, by: grouping)
        let collapsed = Set(NotchSessionGroupStore.keys(collapsedRaw))
        let spring: Animation? = reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)
        return LazyVStack(alignment: .leading, spacing: FilaSesion.entreGrupos) {
            ForEach(groups) { group in
                let folded = collapsed.contains(group.key)
                // The project most of an agent's rows share, named once in its header (VanguardIA fork).
                let comun = group.kind == .project ? nil : FilaSesion.proyectoComun(group.sessions.map(\.project))
                VStack(spacing: FilaSesion.bajoCabecera) {
                    let quota = cuota(group, now: now)
                    NotchSessionGroupHeader(group: group, collapsed: folded, text: text,
                                            detail: quota.map { NotchSessionGroupQuotas.lectura($0, now: now,
                                                                                                 locale: l10n.language.formattingLocale()) },
                                            toggle: {
                        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.34, dampingFraction: 0.86)) {
                            collapsedRaw = NotchSessionGroupStore.raw(
                                NotchSessionGroups.toggled(NotchSessionGroupStore.keys(collapsedRaw), key: group.key))
                        }
                    }, inline: {
                        if let comun { NotchClaudeProjectTag(project: comun, size: FilaSesion.marca) }
                    }, accessory: {
                        if let quota { NotchSessionGroupQuotas(quota: quota, now: now) }
                    }, actions: { EmptyView() })
                    if !folded {
                        VStack(spacing: FilaSesion.entreFilas) {
                            if !preview, let filed = notices[group.key], !filed.isEmpty {
                                NotchIslandNoticeStack(notices: filed, now: now, text: text, inProject: true)
                            }
                            ForEach(group.sessions) { session in
                                row(session, now: now, inProject: group.kind == .project || session.project == comun)
                            }
                        }
                        .transition(reduceMotion ? .opacity
                                    : .asymmetric(insertion: .opacity.combined(with: .move(edge: .top)), removal: .opacity))
                    }
                }
                .clipped()
            }
        }
        .animation(spring, value: groups.map(\.key))
        .animation(spring, value: filas.map(\.id))
    }

    /// Starts a session from here, where Claude Code is there to start one.
    @ViewBuilder private var newSessionButton: some View {
        if service.canStartSessions || service.canStartCodex, !preview {
            NotchNewSessionButton(text: text) { service.composingSession = true }
        }
    }
}

/// «+ New session» in the band (VanguardIA fork: its own view, so the page renders draw the same one).
struct NotchNewSessionButton: View {
    let text: NotchClaudeSessionStrings
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            // A tile, as the island's other actions (15-12): the page's one primary action.
            HStack(spacing: 5) {
                Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                Text(text.newSession).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 9))
        .help(text.newSession)
    }
}

/// One session in the list: what it is called, what it does, where it
/// works and for how long.
struct NotchClaudeSessionRow: View {
    let session: ClaudeSession
    let name: String
    let now: Date
    let text: NotchClaudeSessionStrings
    /// The Claude account it runs under, while more than one is in use.
    var account: String? = nil
    /// In a project's group, whose header names the project (#233).
    var inProject = false
    /// Allow and Deny beside a short ask; off while the queue shows it (#269).
    var quickDecisions = true
    /// In «Olvidadas», faded like a sleeping one whatever its Clawd does (VanguardIA fork).
    var atenuada = false
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(DefaultsKey.notchSessionsBuddies) private var buddies = true
    @AppStorage(DefaultsKey.notchSessionsProgressStyle) private var progressRaw = NotchSessionProgressStyle.ring.rawValue
    @State private var hovered = false
    @FocusState private var focused: Bool

    private var progressStyle: NotchSessionProgressStyle { NotchSessionProgressStyle(rawValue: progressRaw) ?? .ring }
    /// The session's task list, when it keeps one (#215).
    private var tasks: ClaudeTaskProgress? { session.tasks.flatMap { $0.total > 0 ? $0 : nil } }

    /// A session whose Clawd sleeps fades back a little, and comes forward
    /// under the pointer or the keyboard to be read. With more contrast asked
    /// for, nothing fades.
    private var dimmed: Bool {
        contrast != .increased && !hovered && !focused
            && (atenuada || buddies && NotchClaudeSessionsSupport.dozes(session, now: now))
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: open) {
                HStack(spacing: 10) {
                    NotchClaudeSessionAvatar(session: session, now: now, agentMark: true)
                        .overlay {
                            if let tasks, progressStyle == .ring {
                                // Clear of the row's edge, and of the border a waiting row gets.
                                NotchTaskRing(tasks: tasks, tint: session.provider.tint, gapped: true)
                                    .frame(width: 38, height: 38)
                            }
                        }
                    summary
                    if !quickDecision {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.3))
                            .accessibilityHidden(true)
                    }
                }
                .opacity(dimmed ? NotchClaudeSessionsSupport.dozingOpacity : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: dimmed)
                .padding(.leading, 11)
                .padding(.trailing, quickDecision ? 0 : 11)
                .frame(maxWidth: .infinity, minHeight: FilaSesion.alto, maxHeight: FilaSesion.alto)
                .contentShape(Rectangle())
            }
            .buttonStyle(NotchButtonStyle(cornerRadius: 14, lifts: false, highlights: false))
            .help(lectura)
            .focused($focused)
            .accessibilityLabel([name, session.quiet.map { $0.mode == .hide ? text.quietHidden : text.quietMuted },
                                 text.agent(session.provider), session.project,
                                 NotchSessionGroups.branchLabel(session)?.full,
                                 session.ended != nil ? text.endedMark : text.phase(session.phase)]
                .compactMap { $0 }.joined(separator: ", "))
            .accessibilityValue([NotchClaudeSessionFormat.activity(session, text: text, title: session.title != name, now: now),
                                 NotchSessionRunningMark.spoken(session, text: text)]
                .compactMap { $0 }.joined(separator: ", "))
            if quickDecision, let permission = session.permission {
                // A request short enough to read whole on the line beside is
                // answered from the list too; a longer one opens its page.
                HStack(spacing: 5) {
                    NotchClaudeDecisionButton(title: text.deny, symbol: "xmark", role: .deny, compact: true) {
                        ClaudeSessionService.shared.decide(session.id, request: permission.requestID, .deny)
                    }
                    NotchClaudeDecisionButton(title: text.allow, symbol: "checkmark", role: .allow, compact: true) {
                        ClaudeSessionService.shared.decide(session.id, request: permission.requestID, .allow)
                    }
                }
                .padding(.trailing, 9)
            }
        }
        .modifier(NotchControlSurface(cornerRadius: 14))
        // What needs you is seen without reading: the row takes its phase's color (VanguardIA fork, 15-12).
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(session.tint.opacity(FilaSesion.lavado(session.phase) * (atenuada && dimmed ? NotchClaudeSessionsSupport.dozingOpacity : 1)))
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            if let tasks, progressStyle == .bar { NotchTaskBar(tasks: tasks, tint: session.provider.tint) }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(session.tint.opacity((session.phase.isWaiting ? 0.55 : session.phase == .limited ? 0.4 : 0)
                                                   // In «Olvidadas» the border fades with the row (VanguardIA fork).
                                                   * (atenuada && dimmed ? NotchClaudeSessionsSupport.dozingOpacity : 1)),
                              lineWidth: 1)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { hovered = $0 }
    }

    private var quickDecision: Bool { quickDecisions && session.permission?.fitsOnALine == true }

    /// What left the row for the pointer: the model, its effort and the context (VanguardIA fork).
    private var lectura: String {
        FilaSesion.lectura(modelo: NotchSessionProgress.shortModel(session), esfuerzo: session.effort,
                           contexto: session.context?.share.map { text.contextFull(Int(($0 * 100).rounded())) })
    }

    /// The second line, with what the last turn left open in amber (#404).
    private var activityLine: Text {
        let line = NotchClaudeSessionFormat.activity(session, text: text, title: session.title != name, now: now)
        guard let open = NotchClaudeSessionFormat.openMark(session, text: text),
              let range = line.range(of: " · " + open) else { return Text(line) }
        return Text(line[..<range.lowerBound]) + Text(" · ")
            + Text(open).foregroundColor(ClaudeSessionPhase.waitingPermission.tint).fontWeight(.semibold)
            + Text(line[range.upperBound...])
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(name)
                    // The name leads the row (VanguardIA fork: 13 pt on 12-12, 14 pt on 15-12).
                    .font(.system(size: FilaSesion.nombre, weight: .semibold))
                    .foregroundStyle(.white.opacity(session.quiet == nil ? 0.95 : 0.78))
                    .lineLimit(1)
                    .truncationMode(.tail)
                // Beside the name: it says something of the session, not its timing (#310).
                if let quiet = session.quiet { NotchSessionQuietMark(quiet: quiet, text: text) }
                if session.background != nil { NotchClaudeBackgroundMark(text: text) }
                if let alias = session.host.remoteAlias { NotchRemoteHostBadge(alias: alias) }
                if let origin = session.origin { NotchClaudeOriginBadge(origin: origin, text: text) }
                if let multiplexer = session.host.multiplexer { NotchMultiplexerBadge(name: multiplexer, text: text) }
                if let editor = session.editor { NotchEditorBadge(agent: session.provider.displayName, editor: editor, text: text) }
                if let account { NotchClaudeAccountBadge(name: account) }
                // Without its capsule: it says how the session runs, not what needs you (VanguardIA fork).
                if session.autoMode { NotchSessionAutoBadge(provider: session.provider, text: text, size: FilaSesion.marca, filled: false) }
                // Will continue by itself when the limit resets, and how soon (#511).
                if let resume = NotchSessionContinueMark.shows(session) { NotchSessionContinueMark(resume: resume, now: now, text: text) }
                Spacer(minLength: 4)
                // The model, and the context until it nears the limit, go to the row's tooltip (VanguardIA fork).
                if let context = session.context, FilaSesion.contextoVisible(context.share) {
                    NotchContextRing(context: context, text: text)
                }
                if let tasks { NotchTaskCount(tasks: tasks, tint: session.provider.tint, style: progressStyle, text: text) }
                // A server or watcher it left running, and its port (#440).
                NotchSessionRunningMark(session: session, text: text)
                if let clock = NotchClaudeSessionFormat.clock(session, now: now) {
                    Text(clock)
                        .font(.system(size: FilaSesion.reloj, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(session.tint)
                }
            }
            HStack(spacing: 6) {
                // The project first, in its own color, so sessions of one
                // project are found together at a glance; in a project's
                // group the header names it.
                if !inProject {
                    NotchClaudeProjectTag(project: session.project, size: FilaSesion.marca)
                        .layoutPriority(3)
                }
                // Then where it works: the branch, and a worktree's name (#233). A bare «main» says nothing
                // (VanguardIA fork).
                if let label = NotchSessionGroups.branchLabel(session),
                   FilaSesion.ramaVisible(rama: label.branch, worktree: label.worktree) {
                    NotchSessionBranchChip(session: session, size: FilaSesion.marca)
                        .layoutPriority(2)
                }
                activityLine
                    .foregroundStyle(session.phase.isWaiting || session.phase == .limited ? session.tint : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
            }
            .font(.system(size: FilaSesion.linea))
        }
    }
}

/// A project's name in its color, the same wherever the project shows.
struct NotchClaudeProjectTag: View {
    let project: String
    var size: CGFloat = 10.5

    /// Hues clear of the phases' orange, amber and green.
    static let palette: [Color] = [
        Color(red: 0.42, green: 0.64, blue: 1.0), Color(red: 0.72, green: 0.55, blue: 1.0),
        Color(red: 1.0, green: 0.50, blue: 0.74), Color(red: 0.27, green: 0.82, blue: 0.84),
        Color(red: 0.62, green: 0.84, blue: 0.36), Color(red: 0.84, green: 0.68, blue: 0.52),
        Color(red: 0.38, green: 0.86, blue: 1.0), Color(red: 0.86, green: 0.78, blue: 1.0),
    ]

    static func color(_ project: String) -> Color { palette[NotchClaudeSessionsSupport.projectColor(project) % palette.count] }

    var body: some View {
        let color = Self.color(project)
        Text(project)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.16), in: Capsule())
            .frame(maxWidth: 160, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(project)
    }
}

/// The phase as a shape and a color, never a color alone. At work it shows
/// the mark of the agent doing the work, in that agent's color.
struct NotchClaudeSessionBadge: View {
    let phase: ClaudeSessionPhase
    var provider = ClaudeSessionProvider.claude
    var size: CGFloat = 26

    var body: some View {
        let tint = phase.tint(for: provider)
        ZStack {
            Circle().fill(tint.opacity(0.16))
            if phase.isWorking {
                NotchSessionAgentGlyph(provider: provider, size: size * 0.42, working: true)
            } else {
                Image(systemName: NotchClaudeSessionsSupport.symbol(phase))
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct NotchClaudeSessionInlineLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

extension ClaudeSessionPhase {
    /// The phase's color in a Claude Code session, and for the phases every
    /// agent shares.
    var tint: Color { tint(for: .claude) }

    /// The agent's own color while it works, amber while it waits on the
    /// person, green for a result to read: only work tells agents apart.
    func tint(for provider: ClaudeSessionProvider) -> Color {
        switch self {
        case .generating, .runningTool: return provider.tint
        case .background: return provider.tint.opacity(0.75)
        case .waitingPermission, .waitingInput: return Color(red: 1.0, green: 0.78, blue: 0.28)
        // Coral, apart from waiting's amber: the work stopped and waits on the plan.
        case .limited: return Color(red: 1.0, green: 0.46, blue: 0.42)
        case .finished: return Color(red: 0.36, green: 0.84, blue: 0.52)
        case .idle: return .white.opacity(0.45)
        }
    }
}

extension ClaudeSessionProvider {
    /// Claude's orange or Codex's periwinkle, the same as on the AI page,
    /// and OpenCode's and Copilot's from there too. Gemini CLI gets the cyan
    /// of its star's first light, and Cursor a silver for its grey cube. Pi
    /// takes the pink of its P, Mistral Vibe the amber of Mistral's M,
    /// Devin CLI a violet no other agent wears, and Google Antigravity the
    /// deep blue of its arch's foot. Grok CLI, whose mark has no color,
    /// gets the moss green no other agent wears, and ZCode, black and white
    /// too, a magenta no other agent wears. Hermes takes the pale gold of
    /// its terminal's own colors, apart from Vibe's amber, and Qwen Code the
    /// indigo of its mark, between Antigravity's blue and Devin's violet.
    /// Factory Droid, white on black too, the bright tangerine of its
    /// terminal's own highlights, redder than Vibe's amber and brighter
    /// than Claude's clay. Cline, white on black as well, a sea green no
    /// other agent wears, between Gemini's sky and Grok's moss. Kimi Code
    /// the pale blue its mark's head fades to, lighter than Antigravity's
    /// and less green than Gemini's sky. Kiro CLI the violet of its ghost's
    /// ground, deeper than Devin's orchid and redder than Qwen's indigo.
    /// Goose, black and white as well, a lime no other agent wears,
    /// yellower and lighter than Grok's moss. Aider the spring green its "a"
    /// glows in, brighter and greener than Cline's sea green.
    /// Amp the coral of its mark, softer than OpenClaw's red and redder
    /// than Droid's tangerine. CodeBuddy the teal its mark's square starts
    /// from, deeper and bluer than Cline's sea green. Command Code the white
    /// its black key turns on the dark island, warmer than a tool's grey.
    /// MiniMax Code CLI the raspberry its mark starts from, redder than
    /// ZCode's orchid and bluer than OpenClaw's red.
    /// MiMo Code the orange of its wordmark, lifted to an apricot lighter
    /// than Droid's tangerine and Amp's coral.
    /// Oh My Pi the pink its π starts from, lifted for the dark island and
    /// pinker than Pi's coral.
    /// Qoder the green of its Q, deeper than Aider's spring green and
    /// bluer than Grok's moss. Trae and TRAE CLI the green of its screen,
    /// paled to a mint lighter than Aider's spring green and Qoder's.
    /// Kilo Code the yellow of its letters, brighter than Hermes's pale gold
    /// and yellower than Vibe's amber and the amber of waiting.
    var tint: Color {
        if let agent { return agent.tint }
        switch self {
        case .gemini: return Color(red: 0.30, green: 0.74, blue: 0.98)
        case .pi: return Color(red: 0.95, green: 0.55, blue: 0.56)
        case .vibe: return Color(red: 1.0, green: 0.69, blue: 0.0)
        case .devin: return Color(red: 0.70, green: 0.55, blue: 1.0)
        case .antigravity: return Color(red: 0.19, green: 0.53, blue: 1.0)
        case .grok: return Color(red: 0.55, green: 0.80, blue: 0.40)
        case .zcode: return Color(red: 0.88, green: 0.44, blue: 0.78)
        case .hermes: return Color(red: 0.96, green: 0.84, blue: 0.40)
        case .qwen: return Color(red: 0.47, green: 0.45, blue: 1.0)
        case .droid: return Color(red: 1.0, green: 0.42, blue: 0.13)
        case .cline: return Color(red: 0.25, green: 0.84, blue: 0.74)
        case .kimi: return Color(red: 0.47, green: 0.71, blue: 1.0)
        case .kiro: return Color(red: 0.60, green: 0.36, blue: 1.0)
        case .openclaw: return Color(red: 1.0, green: 0.30, blue: 0.30)
        case .goose: return Color(red: 0.80, green: 0.93, blue: 0.29)
        case .aider: return Color(red: 0.0, green: 1.0, blue: 0.61)
        case .amp: return Color(red: 0.96, green: 0.42, blue: 0.33)
        case .deepseek: return Color(red: 0.30, green: 0.42, blue: 1.0)
        case .codebuddy: return Color(red: 0.20, green: 0.70, blue: 0.66)
        case .commandcode: return Color(red: 0.93, green: 0.93, blue: 0.93)
        case .minimax: return Color(red: 0.93, green: 0.20, blue: 0.50)
        case .mimo: return Color(red: 1.0, green: 0.62, blue: 0.36)
        case .ohmypi: return Color(red: 0.97, green: 0.42, blue: 0.84)
        case .qoder: return Color(red: 0.16, green: 0.86, blue: 0.36)
        case .kilo: return Color(red: 1.0, green: 0.87, blue: 0.0)
        case .trae, .traecli: return Color(red: 0.62, green: 0.98, blue: 0.80)
        default: return Color(red: 0.80, green: 0.82, blue: 0.90)
        }
    }
}

extension ClaudeSession {
    /// The session's phase in its agent's color.
    var tint: Color { phase.tint(for: provider) }
}

extension NotchClaudeSessionsSupport.StripItem {
    /// An agent's count at work in its color; the rest in the phase's. A
    /// count joining several agents at work takes none of theirs.
    var tint: Color {
        if scheduled { return NotchSessionSchedule.tint }
        if open { return ClaudeSessionPhase.waitingPermission.tint }
        if phase == .generating, provider == nil { return .white.opacity(0.9) }
        return phase.tint(for: provider ?? .claude)
    }
}

enum NotchClaudeSessionFormat {
    /// The time the turn under way has run, or how long the session has
    /// waited; nothing for a quiet one.
    static func clock(_ session: ClaudeSession, now: Date) -> String? {
        switch session.phase {
        case .generating, .runningTool:
            return AgentFormat.clock(now.timeIntervalSince(session.turnStarted ?? session.phaseSince))
        case .waitingPermission, .waitingInput:
            // From a minute on, how long it has waited in words (#231).
            if let minutes = NotchSessionReminders.waitedMinutes(session, now: now) {
                return FeatureStrings.notchClaudeSessions(L10n.shared.language).waitingFor(minutes: minutes)
            }
            return AgentFormat.clock(now.timeIntervalSince(session.phaseSince))
        case .background:
            return AgentFormat.clock(now.timeIntervalSince(session.phaseSince))
        case .limited, .finished, .idle:
            return nil
        }
    }

    /// The counts, read aloud, the ones at work with whose they are, and the
    /// limit the strip shows.
    static func counts(_ counts: ClaudeSessionCounts, text: NotchClaudeSessionStrings,
                       limit: (provider: AgentProvider, window: AgentLimitWindow, share: String)? = nil) -> String {
        let items = NotchClaudeSessionsSupport.stripReading(counts).map { item in
            if item.open { return text.handoffOpen(item.count) }
            if item.scheduled { return text.scheduledCount(item.count) }
            let reading = "\(item.count) \(text.phase(item.phase))"
            return item.provider.map { "\(reading) (\(text.agent($0)))" } ?? reading
        }
        let agentText = FeatureStrings.notchAgents(L10n.shared.language)
        let reading = limit.map { limit in
            "\(limit.provider.displayName): " + (NotchAgentSupport.limitDisplay() == .used
                ? agentText.usedShare(limit.share) : agentText.left(limit.share))
        }
        return (items + [reading].compactMap { $0 }).joined(separator: ", ")
    }

    /// Why a reply did not go.
    static func problem(_ failure: ClaudeSessionService.SendFailure, text: NotchClaudeSessionStrings) -> String {
        switch failure {
        case .waiting: return text.sendWhileWaiting
        // The words went in, not the return (#497): the field is emptied, they're in its prompt.
        case .askedFirst: return text.sendTypedAsked
        case .notReturned: return text.sendTypedNotSent
        case .unreachable: return text.sendFailed
        case .unsure(let doubt): return text.unsure(doubt)
        }
    }

    /// The phase in words, or what Agent View says of a background session.
    static func phaseName(_ session: ClaudeSession, text: NotchClaudeSessionStrings) -> String {
        // Its agent exited; it stays while something it left runs (#440).
        if session.ended != nil { return text.endedMark }
        return NotchClaudeSessionsSupport.backgroundPhase(session, text: text) ?? text.phase(session.phase)
    }

    /// The handoff a session's page shows: its last turn's, once it ended
    /// and nothing runs or waits (#404).
    static func shownHandoff(_ session: ClaudeSession) -> SessionHandoff? {
        NotchClaudeSessionsSupport.shownHandoff(session)
    }

    /// "2 open" for a finished session whose last turn left items open (#404).
    static func openMark(_ session: ClaudeSession, text: NotchClaudeSessionStrings) -> String? {
        NotchClaudeSessionsSupport.openMark(session, text: text)
    }

    /// What the row's second line says: what the session does now. The
    /// title is left out where the session
    /// is already called by it.
    static func activity(_ session: ClaudeSession, text: NotchClaudeSessionStrings, title showsTitle: Bool = true,
                         now: Date = Date()) -> String {
        // A team's lead says how far the team is, or which teammate asks (#311).
        if let line = NotchClaudeTeam.activity(session, phaseName: phaseName(session, text: text), text: text) {
            return line
        }
        var parts = [phaseName(session, text: text)]
        // What its last turn left open, right after "Done" (#404).
        if let open = openMark(session, text: text) { parts.append(open) }
        switch session.phase {
        case .limited:
            // When it goes on: as the agent said, or as the limits reading has it.
            if let resets = NotchSessionLimitsSupport.reset(of: session, snapshot: AgentUsageService.shared.snapshot, now: now,
                                                                accounts: AgentUsageService.shared.claudeAccounts) {
                parts.append(text.resumes(NotchSessionLimitsSupport.resetText(
                    resets, now: now, locale: L10n.shared.language.formattingLocale())))
            }
            if showsTitle, let title = session.title { parts.append(title) }
        case .waitingPermission:
            let what = session.permission.map { $0.fitsOnALine ? $0.detail : $0.summary ?? "" }
            // A shell's command says it all: no «Bash ·» before it (VanguardIA fork).
            if let tool = session.permission?.tool ?? session.currentTool?.name,
               let shown = FilaSesion.herramienta(tool, resumen: what) { parts.append(shown) }
            if let what { parts.append(what) }
        case .runningTool:
            if let tool = session.currentTool {
                let shown = FilaSesion.herramienta(tool.name, resumen: tool.summary)
                parts.append([shown, tool.summary].compactMap { $0 }.joined(separator: ": "))
            }
        case .waitingInput:
            if let permission = session.permission, permission.asksQuestions {
                parts.append(permission.summary ?? "")
            } else if showsTitle, let title = session.title {
                parts.append(title)
            }
        case .generating:
            if showsTitle, let title = session.title { parts.append(title) }
        case .background:
            if let label = session.backgroundLabel { parts.append(label) } else if showsTitle, let title = session.title { parts.append(title) }
            if session.cost > 0 { parts.append(AgentFormat.cost(session.cost)) }
        case .finished, .idle:
            // Stopped from the island, until the session's next turn (#309).
            if session.stoppedAt != nil { parts.append(text.stoppedByYou) }
            if showsTitle, let title = session.title { parts.append(title) }
            if session.cost > 0 { parts.append(AgentFormat.cost(session.cost)) }
        }
        // A dev server or an emulator left running, which is not work; the
        // row's own mark says it once the processes are read (#440).
        if session.services > 0, !session.phase.isWorking, session.running.isEmpty {
            parts.append(text.leftRunning(session.services))
        }
        // The row draws the task list's reading itself (#215).
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
