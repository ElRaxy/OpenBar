// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Foundation

/// The video call an event leads to, found in its link, location or notes.
enum NotchMeetingProvider: String, CaseIterable, Sendable {
    case meet, zoom, teams, webex

    var name: String {
        switch self {
        case .meet: return "Meet"
        case .zoom: return "Zoom"
        case .teams: return "Teams"
        case .webex: return "Webex"
        }
    }
}

struct NotchMeetingLink: Equatable, Sendable {
    let provider: NotchMeetingProvider
    let url: URL
}

enum NotchMeetingLinks {
    /// The event's own link first, then its location, then its notes: the
    /// place an organiser chose for the call before what was pasted around it.
    static func find(url: URL?, location: String, notes: String) -> NotchMeetingLink? {
        if let url, let found = Self.link(url) { return found }
        for text in [location, notes] where !text.isEmpty {
            if let found = links(in: text).first { return found }
        }
        return nil
    }

    /// Every call link in a text, in reading order.
    static func links(in text: String) -> [NotchMeetingLink] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: range).compactMap { $0.url.flatMap { Self.link($0) } }
    }

    /// A link the call's own app opens. Outlook wraps links it receives in a
    /// "safe links" redirect that carries the real one in its query.
    static func link(_ url: URL) -> NotchMeetingLink? {
        guard let scheme = url.scheme?.lowercased() else { return nil }
        if scheme == "zoommtg" || scheme == "zoomus" { return NotchMeetingLink(provider: .zoom, url: url) }
        if scheme == "msteams" { return NotchMeetingLink(provider: .teams, url: url) }
        guard scheme == "https" || scheme == "http", let host = url.host?.lowercased() else { return nil }
        if host.hasSuffix("safelinks.protection.outlook.com"),
           let inner = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "url" })?.value.flatMap(URL.init(string:)) {
            return Self.link(inner)
        }
        let path = url.path.lowercased()
        let provider: NotchMeetingProvider?
        if host == "meet.google.com" {
            // A meeting code, not the landing page or its help.
            provider = path.count > 1 && !path.hasPrefix("/_") && path != "/new" ? .meet : nil
        } else if host == "zoom.us" || host.hasSuffix(".zoom.us") || host == "zoom.com" || host.hasSuffix(".zoom.com")
                    || host.hasSuffix(".zoomgov.com") {
            provider = ["/j/", "/my/", "/w/", "/s/", "/wc/join/"].contains { path.hasPrefix($0) } ? .zoom : nil
        } else if host == "teams.microsoft.com" || host == "teams.live.com" || host == "teams.cloud.microsoft" {
            provider = path.hasPrefix("/l/meetup-join/") || path.hasPrefix("/meet/") ? .teams : nil
        } else if host.hasSuffix(".webex.com") {
            provider = path.contains("/meet/") || path.contains("/j.php") || path.contains("/join")
                || path.hasPrefix("/wbxmjs/joinservice") ? .webex : nil
        } else {
            provider = nil
        }
        return provider.map { NotchMeetingLink(provider: $0, url: url) }
    }
}

/// What the music page's agenda column says about the calendar.
enum NotchMusicAgendaEvent: Equatable {
    /// The calendar is off: no tile.
    case hidden
    /// Calendar access is still to be asked for, or was refused.
    case permission(denied: Bool)
    /// Nothing more today.
    case free
    case event(NotchCalendarEvent, ongoing: Bool)
}

/// How near an event is, which sets its tile's weight.
enum NotchMusicAgendaUrgency: Equatable {
    /// More than an hour away.
    case later
    /// Within the hour before it, as the closed island counts it down.
    case soon
    /// Five minutes or less: the join button takes the lead.
    case imminent
    /// Under way.
    case now
}

/// What the agenda column says about the timer.
enum NotchMusicAgendaTimer: Equatable {
    case hidden
    /// Nothing running: a way to start a Pomodoro.
    case idle
    case session
}

enum NotchCalendarAccessState: Equatable {
    case notDetermined, denied, granted
}

enum NotchMusicAgenda {
    static let imminentLead: TimeInterval = 5 * 60
    /// The island wide enough for two columns: «Amplia» and wider.
    static let minimumWidth: CGFloat = 480
    /// The agenda column, and the room between it and the player.
    static let columnWidth: CGFloat = 192
    static let columnGap: CGFloat = 16
    static let eventTileHeight: CGFloat = 100
    static let timerTileHeight: CGFloat = 68
    static let tileSpacing: CGFloat = 8
    static let tileRadius: CGFloat = 18
    static let ringSide: CGFloat = 44
    /// The player's rows in its column: from the cover to the timeline, and
    /// between the timeline, the buttons and the volume.
    static let headToTimeline: CGFloat = 10
    static let rowGap: CGFloat = 4
    static let volumeHeight: CGFloat = 22
    static let upNextGap: CGFloat = 10
    static let upNextHeight: CGFloat = 32

    /// Whether the page splits into the player and the agenda: room for both,
    /// and a calendar or a timer to show.
    static func showsColumn(width: CGFloat, calendar: Bool, timer: Bool) -> Bool {
        width >= minimumWidth && (calendar || timer)
    }

    static func showsColumn(width: CGFloat, in defaults: UserDefaults = .standard) -> Bool {
        showsColumn(width: width, calendar: NotchCalendarSupport.isEnabled(in: defaults),
                    timer: NotchTimerSupport.isEnabled(in: defaults))
    }

    /// The player's column: head, timeline, buttons, volume and the line
    /// with the next song, which is always kept so the page never resizes
    /// when a player starts or stops sharing its queue.
    static func playerColumnHeight(head: CGFloat) -> CGFloat {
        head + headToTimeline + NotchLayout.musicTimelineHeight + rowGap + NotchLayout.musicTransportHeight
            + rowGap + volumeHeight + upNextGap + upNextHeight
    }

    /// The agenda column starts below the camera's row.
    static func agendaColumnHeight(band: CGFloat) -> CGFloat {
        (band > 0 ? band + NotchLayout.spacing : 0) + eventTileHeight + tileSpacing + timerTileHeight
    }

    /// The whole page, the same whatever its tiles show, so the island keeps
    /// one size while events come and go.
    static func pageHeight(band: CGFloat) -> CGFloat {
        max(playerColumnHeight(head: NotchLayout.musicHeadHeight(band: band)), agendaColumnHeight(band: band))
            + NotchLayout.musicBottomRoom
    }

    static func access(_ granted: Bool, denied: Bool) -> NotchCalendarAccessState {
        granted ? .granted : denied ? .denied : .notDetermined
    }

    /// An event starting within the hour comes first; otherwise one under
    /// way, the most recent to start; otherwise the next one today.
    static func eventTile(enabled: Bool, access: NotchCalendarAccessState, events: [NotchCalendarEvent], now: Date,
                          calendar: Calendar = .current) -> NotchMusicAgendaEvent {
        guard enabled else { return .hidden }
        switch access {
        case .notDetermined: return .permission(denied: false)
        case .denied: return .permission(denied: true)
        case .granted: break
        }
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let timed = NotchCalendarSupport.ordered(events).filter { !$0.allDay && $0.end > now }
        let next = timed.first { $0.start > now && $0.start < endOfDay }
        let ongoing = timed.filter { $0.start <= now }.max { $0.start < $1.start }
        if let next, next.start.timeIntervalSince(now) <= NotchCalendarSupport.countdownLeadTime {
            return .event(next, ongoing: false)
        }
        if let ongoing { return .event(ongoing, ongoing: true) }
        if let next { return .event(next, ongoing: false) }
        return .free
    }

    static func urgency(start: Date, ongoing: Bool, now: Date) -> NotchMusicAgendaUrgency {
        if ongoing { return .now }
        let left = start.timeIntervalSince(now)
        if left <= imminentLead { return .imminent }
        return left <= NotchCalendarSupport.countdownLeadTime ? .soon : .later
    }

    /// How full the event's ring is: the hour before it fills up as it
    /// nears, and an event under way fills as it goes.
    static func ringProgress(_ event: NotchCalendarEvent, ongoing: Bool, now: Date) -> Double {
        let fraction: Double
        if ongoing {
            let length = event.end.timeIntervalSince(event.start)
            fraction = length > 0 ? now.timeIntervalSince(event.start) / length : 1
        } else {
            fraction = 1 - event.start.timeIntervalSince(now) / NotchCalendarSupport.countdownLeadTime
        }
        return fraction.isFinite ? min(1, max(0, fraction)) : 0
    }

    /// The number inside the ring and its unit: minutes within the hour,
    /// whole hours beyond it. To the start, or to the end while under way.
    static func ringReading(_ event: NotchCalendarEvent, ongoing: Bool, now: Date) -> (value: Int, hours: Bool) {
        let left = max(0, (ongoing ? event.end : event.start).timeIntervalSince(now))
        guard left.isFinite else { return (0, false) }
        if left < 3600 { return (Int((left / 60).rounded(.up)), false) }
        return (Int(left / 3600), true)
    }

    /// "14 min", "1 h 20 min": the wait to a start, or what is left of an event.
    static func durationText(_ seconds: TimeInterval, locale: Locale) -> String {
        let minutes = seconds.isFinite ? max(1, Int((seconds / 60).rounded(.up))) : 1
        return Duration.seconds(minutes * 60).formatted(
            .units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2).locale(locale))
    }

    static func timerTile(enabled: Bool, session: NotchTimerSession) -> NotchMusicAgendaTimer {
        guard enabled else { return .hidden }
        return session.hasSession ? .session : .idle
    }

    /// How far the phase has gone; a stopwatch has no end to fill toward.
    static func timerProgress(_ session: NotchTimerSession, at now: TimeInterval) -> Double? {
        guard !session.countsUp else { return nil }
        if session.completed { return 1 }
        guard session.duration > 0 else { return nil }
        let fraction = 1 - session.reading(at: now) / session.duration
        return fraction.isFinite ? min(1, max(0, fraction)) : nil
    }

    /// The cover's colour lifted toward white until text in it reads on the
    /// island's black at 7:1 or more, which keeps 4.5:1 over the cover's own
    /// glow behind it as drawn; a dark cover's deep blue would not.
    static func readableTint(_ tint: NotchArtworkTint) -> NotchArtworkTint {
        func luminance(_ c: [Double]) -> Double {
            let linear = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let base = [tint.red, tint.green, tint.blue]
        // (L + 0.05) / 0.05 >= 7.4 against black.
        let least = 0.32
        guard luminance(base) < least else { return tint }
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let mid = (low + high) / 2
            if luminance(base.map { $0 + (1 - $0) * mid }) >= least { high = mid } else { low = mid }
        }
        let lifted = base.map { min(1, $0 + (1 - $0) * high) }
        return NotchArtworkTint(red: lifted[0], green: lifted[1], blue: lifted[2])
    }

    /// The song after this one, when the player says. A player that keeps
    /// its queue to itself, or an entry without a name, shows no line.
    static func upNext(_ snapshot: NotchQueueSnapshot?) -> NotchQueueItem? {
        guard let snapshot else { return nil }
        return snapshot.items.sorted { $0.offset < $1.offset }
            .first { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}
