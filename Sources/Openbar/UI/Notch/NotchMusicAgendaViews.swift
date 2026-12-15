// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import EventKit
import SwiftUI

/// A ring that fills toward a moment, drawn as the island's quota circles
/// are: a faint track and the filled part in its tint, starting at the top.
struct NotchAgendaRing<Center: View>: View {
    let progress: Double
    let tint: Color
    var side: CGFloat = NotchMusicAgenda.ringSide
    var lineWidth: CGFloat = 4
    @ViewBuilder let center: () -> Center
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.14), lineWidth: lineWidth)
            if progress > 0 {
                Circle().trim(from: 0, to: min(1, progress))
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            center()
        }
        .padding(lineWidth / 2)
        .frame(width: side, height: side)
        .animation(reduceMotion ? nil : .smooth(duration: 0.5), value: progress)
        .accessibilityHidden(true)
    }
}

/// The tiles' surface: the island's card shape, washed with the colour of
/// what it shows, so an event wears its calendar's colour.
private struct NotchAgendaTileSurface: ViewModifier {
    let tint: Color
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: NotchMusicAgenda.tileRadius, style: .continuous)
        content
            .background(tint.opacity(0.14), in: shape)
            .overlay {
                shape.strokeBorder(.white.opacity(contrast == .increased ? 0.5 : 0.06), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
            .contentShape(shape)
    }
}

/// A small pill button in a tile: filled white once it is the thing to do
/// now, otherwise a quiet plate.
private struct NotchAgendaPill: View {
    let title: String
    var symbol: String? = nil
    var prominent = false
    var help: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .bold)) }
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(prominent ? Color.black : Color.white)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(prominent ? Color.white : Color.white.opacity(0.16), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 14))
        // The calendar's name beside it gives way first; the action never cuts.
        .fixedSize()
        .help(help ?? title)
    }
}

/// The next event: a ring counting down the hour before it, its time and
/// call, and «Join» when the event leads to a video call.
struct NotchMusicEventTile: View {
    let state: NotchMusicAgendaEvent
    let now: Date
    var requesting = false
    var join: (URL) -> Void = { _ in }
    var open: (NotchCalendarEvent) -> Void = { _ in }
    var allow: () -> Void = {}
    var settings: () -> Void = {}
    @ObservedObject private var l10n = L10n.shared
    private var text: NotchMusicAgendaStrings { FeatureStrings.notchMusicAgenda(l10n.language) }
    private var calendarText: NotchCalendarStrings { FeatureStrings.notchCalendar(l10n.language) }
    private var locale: Locale { l10n.language.formattingLocale(system: .autoupdatingCurrent) }
    static let urgentTint = Color(red: 1, green: 0.84, blue: 0.04)
    static let nowTint = Color(nsColor: .systemGreen)

    var body: some View {
        Group {
            switch state {
            case .hidden: EmptyView()
            case let .permission(denied): permission(denied: denied)
            case .free: free
            case let .event(event, ongoing): eventView(event, ongoing: ongoing)
            }
        }
        .frame(height: NotchMusicAgenda.eventTileHeight)
    }

    private func eventView(_ event: NotchCalendarEvent, ongoing: Bool) -> some View {
        let urgency = NotchMusicAgenda.urgency(start: event.start, ongoing: ongoing, now: now)
        let tint: Color = urgency == .imminent ? Self.urgentTint : urgency == .now ? Self.nowTint : event.color.color
        let reading = NotchMusicAgenda.ringReading(event, ongoing: ongoing, now: now)
        let time = event.start.formatted(.dateTime.hour().minute().locale(locale))
        let label = [ongoing ? text.now : time, event.meeting?.provider.name].compactMap { $0 }.joined(separator: " · ")
        let title = event.title.isEmpty ? calendarText.untitled : event.title
        let wait = NotchMusicAgenda.durationText((ongoing ? event.end : event.start).timeIntervalSince(now), locale: locale)
        return VStack(alignment: .leading, spacing: 0) {
            Button { open(event) } label: {
                HStack(alignment: .top, spacing: 10) {
                    NotchAgendaRing(progress: urgency == .later ? 0 : NotchMusicAgenda.ringProgress(event, ongoing: ongoing, now: now),
                                    tint: tint) {
                        VStack(spacing: -1) {
                            Text("\(reading.value)").font(.system(size: 15, weight: .semibold)).monospacedDigit()
                            Text(reading.hours ? text.hoursUnit : text.minutesUnit)
                                .font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(urgency == .imminent || urgency == .now ? tint : .white.opacity(0.6))
                            .lineLimit(1)
                        Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([title, String(format: ongoing ? text.endsIn : text.startsIn, wait), time]
                .joined(separator: ", "))
            .accessibilityAddTraits(.isButton)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                // The calendar's own colour and name, a mark as well as a hue.
                Circle().fill(event.color.color).frame(width: 6, height: 6)
                Text(event.calendar).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                Spacer(minLength: 4)
                if let meeting = event.meeting {
                    NotchAgendaPill(title: text.join, symbol: "video.fill",
                                    prominent: urgency == .imminent || urgency == .now,
                                    help: String(format: text.joinIn, meeting.provider.name)) { join(meeting.url) }
                        .accessibilityLabel(String(format: text.joinIn, meeting.provider.name))
                }
            }
            .frame(height: 28)
        }
        .padding(12)
        .modifier(NotchAgendaTileSurface(tint: urgency == .imminent ? Self.urgentTint : event.color.color))
    }

    private var free: some View {
        HStack(spacing: 10) {
            NotchAgendaRing(progress: 1, tint: .white.opacity(0.35)) {
                Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(text.free).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                Text(text.freeDetail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(maxHeight: .infinity)
        .modifier(NotchAgendaTileSurface(tint: .white.opacity(0.5)))
        .accessibilityElement(children: .combine)
    }

    private func permission(denied: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "calendar.badge.exclamationmark").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8)).frame(width: 20)
                Text(denied ? text.deniedCalendar : text.askCalendar).font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.85)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer(minLength: 0)
                if requesting { ProgressView().controlSize(.small) }
                NotchAgendaPill(title: denied ? text.openSettings : text.allow, prominent: true,
                                action: denied ? settings : allow)
                    .disabled(requesting)
            }
            .frame(height: 28)
        }
        .padding(12)
        .modifier(NotchAgendaTileSurface(tint: NotchCalendarColor.fallback.color))
    }
}

/// The timer or the Pomodoro: a ring for the phase, its clock and a button
/// for what comes next. With nothing running it starts a Pomodoro.
struct NotchMusicTimerTile: View {
    let state: NotchMusicAgendaTimer
    let session: NotchTimerSession
    /// The timer service's clock, which sessions count on.
    let clock: TimeInterval
    var start: () -> Void = {}
    var pauseOrResume: () -> Void = {}
    var next: () -> Void = {}
    var dismiss: () -> Void = {}
    var open: () -> Void = {}
    @ObservedObject private var l10n = L10n.shared
    private var activity: NotchActivityStrings { FeatureStrings.notchActivities(l10n.language) }
    private var text: NotchMusicAgendaStrings { FeatureStrings.notchMusicAgenda(l10n.language) }
    static let focusTint = Color(red: 1, green: 0.38, blue: 0.32)
    static let breakTint = Color(nsColor: .systemTeal)
    static let timerTint = Color(nsColor: .systemOrange)

    private func tint(_ phase: NotchTimerPhase) -> Color {
        switch phase {
        case .focus: return Self.focusTint
        case .shortBreak, .longBreak: return Self.breakTint
        case .timer: return Self.timerTint
        case .stopwatch: return .white
        }
    }

    private func symbol(_ phase: NotchTimerPhase) -> String {
        switch phase {
        case .focus: return "brain.head.profile"
        case .shortBreak, .longBreak: return "cup.and.saucer.fill"
        case .timer: return "timer"
        case .stopwatch: return "stopwatch"
        }
    }

    var body: some View {
        Group {
            switch state {
            case .hidden: EmptyView()
            case .idle: idle
            case .session: running
            }
        }
        .frame(height: NotchMusicAgenda.timerTileHeight)
    }

    private var idle: some View {
        let minutes = NotchPomodoroConfiguration.load().focusMinutes
        return HStack(spacing: 10) {
            NotchAgendaRing(progress: 0, tint: Self.focusTint) {
                Image(systemName: symbol(.focus)).font(.system(size: 15, weight: .medium)).foregroundStyle(Self.focusTint)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(activity.pomodoro).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text("\(minutes) \(text.minutesUnit)").font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            roundButton("play.fill", title: activity.start, action: start)
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .modifier(NotchAgendaTileSurface(tint: Self.focusTint))
    }

    private var running: some View {
        let phase = session.completed && session.canStartNext ? session.nextPhase : session.phase
        let progress = NotchMusicAgenda.timerProgress(session, at: clock) ?? 0
        let paused = session.isPaused
        let detail = activity.phase(phase)
        return HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 8) {
                    NotchAgendaRing(progress: progress, tint: tint(session.phase)) {
                        // A Pomodoro shows which session it is in; paused, the ring says so.
                        if session.mode == .pomodoro, !paused {
                            Text("\(session.sessionNumber)/\(session.configuration.totalSessions)")
                                .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        } else {
                            Image(systemName: paused ? "pause.fill" : symbol(session.phase))
                                .font(.system(size: 14, weight: .medium)).foregroundStyle(tint(session.phase))
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(NotchTimerSupport.clockText(for: session, at: clock))
                            .font(.system(size: 22, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(.white.opacity(paused ? 0.55 : 1))
                            .lineLimit(1).minimumScaleFactor(0.8)
                        // Down to 10 points before it cuts.
                        Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                            .minimumScaleFactor(10.0 / 11)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            if session.completed {
                if session.canStartNext {
                    roundButton("forward.fill", title: activity.start + " · " + activity.phase(session.nextPhase), action: next)
                } else {
                    roundButton("checkmark", title: activity.finished, action: dismiss)
                }
            } else {
                roundButton(paused ? "play.fill" : "pause.fill", title: paused ? activity.resume : text.pause,
                            action: pauseOrResume)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .modifier(NotchAgendaTileSurface(tint: tint(session.phase)))
    }

    private func roundButton(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 28, height: 28)
                .background(.white.opacity(0.16), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 14))
        .help(title)
        .accessibilityLabel(title)
    }
}

/// The song after this one, one line under the player.
struct NotchMusicUpNextRow: View {
    let item: NotchQueueItem
    var artwork: NSImage?
    /// Opens the whole queue below the player.
    var open: () -> Void = {}
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        let label = FeatureStrings.notchMusicExtras(l10n.language).queue
        let line = [item.title, item.artist].filter { !$0.isEmpty }.joined(separator: " · ")
        Button(action: open) {
            HStack(spacing: 10) {
                NotchArtwork(image: artwork, size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(label).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                    Text(line).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: NotchMusicAgenda.upNextHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label + ", " + line)
    }
}

/// The Mac's volume in a line under the buttons, as a phone's player has it:
/// mute, the level and its reading, without a menu to open first.
struct NotchMusicVolumeRow: View {
    let level: Double?
    let muted: Bool?
    var setVolume: (Double) -> Void = { _ in }
    var toggleMute: () -> Void = {}
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = muted == true ? 0 : level
        HStack(spacing: 8) {
            Button(action: toggleMute) {
                Image(systemName: muted == true ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(muted == true ? Color.red : Color.white.opacity(0.7))
                    .contentTransition(.symbolEffect(.replace))
                    .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: muted)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .notchHitMargin(NotchHitArea(width: 22, height: 22))
            }
            .buttonStyle(NotchButtonStyle(cornerRadius: 6, hitArea: NotchHitArea(width: 22, height: 22)))
            .notchHitMarginGivenBack(NotchHitArea(width: 22, height: 22))
            .disabled(muted == nil)
            .accessibilityLabel(muted == true ? l10n.s.actionUnmute : l10n.s.actionMute)
            if let shown {
                NotchLevelSlider(value: Binding(get: { shown }, set: setVolume),
                                 label: FeatureStrings.notch(l10n.language).volume, trackThickness: 6, easesChanges: true)
                    .frame(height: NotchMusicAgenda.volumeHeight)
                Text(shown.formatted(.percent.precision(.fractionLength(0)).locale(l10n.language.formattingLocale(system: .autoupdatingCurrent))))
                    .font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 38, alignment: .trailing)
                    .accessibilityHidden(true)
            } else {
                Text(l10n.s.mixerOutputUnavailable).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: NotchMusicAgenda.volumeHeight)
    }
}

/// The volume row on the Mac's own output, set as the island's top row sets it.
struct NotchMusicSystemVolumeRow: View {
    @ObservedObject private var mixer = AppVolumeMixer.shared
    @Environment(\.notchSettingsPreview) private var preview

    var body: some View {
        NotchMusicVolumeRow(level: mixer.systemOutputVolume, muted: mixer.systemOutputMuted, setVolume: { value in
            guard !preview else { return }
            NotchService.shared.noteOwnLevelAdjustment(.volume)
            mixer.requestOutputAdjustment(volume: value, muted: nil)
        }, toggleMute: {
            guard !preview, let muted = mixer.systemOutputMuted else { return }
            NotchService.shared.noteOwnLevelAdjustment(.volume)
            mixer.requestOutputAdjustment(volume: nil, muted: !muted)
        })
    }
}

/// The music page's right column: the next event over the timer, each read
/// from its own service, ticking each second only while a timer runs.
struct NotchMusicAgendaColumn: View {
    @ObservedObject private var calendar = NotchCalendarService.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var timer = NotchTimerService.shared
    @ObservedObject private var features = FeatureRuntime.shared

    var body: some View {
        let calendarOn = NotchCalendarSupport.isEnabled()
        let timerOn = NotchTimerSupport.isEnabled()
        let status = permissions.calendarAccess
        let access = NotchMusicAgenda.access(status == .fullAccess,
                                             denied: status == .denied || status == .restricted || status == .writeOnly)
        TimelineView(.periodic(from: .now, by: timer.session.isRunning ? 1 : 15)) { context in
            NotchMusicAgendaTiles(
                event: NotchMusicAgenda.eventTile(enabled: calendarOn, access: access, events: calendar.events,
                                                  now: context.date),
                timer: NotchMusicAgenda.timerTile(enabled: timerOn, session: timer.session),
                session: timer.session, now: context.date, clock: timer.now,
                requestingCalendar: permissions.requestingCalendar)
        }
        .id(features.revision)
    }
}

/// The two tiles, from values, so a render can draw them as the island does.
struct NotchMusicAgendaTiles: View {
    let event: NotchMusicAgendaEvent
    let timer: NotchMusicAgendaTimer
    let session: NotchTimerSession
    let now: Date
    let clock: TimeInterval
    var requestingCalendar = false
    @Environment(\.notchSettingsPreview) private var preview

    var body: some View {
        VStack(spacing: NotchMusicAgenda.tileSpacing) {
            if event != .hidden {
                NotchMusicEventTile(state: event, now: now, requesting: requestingCalendar, join: { url in
                    guard !preview else { return }
                    // The call's app comes forward as a click on the link brings it.
                    NotchService.shared.perform { NSWorkspace.shared.open(url) }
                }, open: { event in
                    guard !preview, NotchService.shared.modules.contains(.calendar) else { return }
                    NotchCalendarService.shared.revealing = event.id
                    NotchService.shared.select(.calendar)
                }, allow: {
                    if !preview { Permissions.shared.requestCalendar() }
                }, settings: {
                    if !preview { Permissions.shared.openCalendarSettings() }
                })
            }
            if timer != .hidden {
                NotchMusicTimerTile(state: timer, session: session, clock: clock, start: {
                    guard !preview else { return }
                    NotchTimerService.shared.start(mode: .pomodoro,
                                                   minutes: NotchPomodoroConfiguration.load().focusMinutes)
                }, pauseOrResume: {
                    if !preview { NotchTimerService.shared.pauseOrResume() }
                }, next: {
                    if !preview { NotchTimerService.shared.startNext() }
                }, dismiss: {
                    if !preview { NotchTimerService.shared.cancel() }
                }, open: {
                    if !preview { NotchService.shared.select(.timer) }
                })
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }
}
