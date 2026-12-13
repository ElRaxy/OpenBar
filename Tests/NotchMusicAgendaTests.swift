// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Música + agenda: the call link an event leads to, what the agenda column
/// shows in each state, its countdown, and the line with the next song.
enum NotchMusicAgendaTests {
    static func run(_ suite: TestSuite) {
        meetingLinks(suite)
        eventTile(suite)
        countdown(suite)
        timerAndColumn(suite)
        upNext(suite)
        closedStrip(suite)
        readableTint(suite)
    }

    private static func provider(_ text: String) -> NotchMeetingProvider? {
        NotchMeetingLinks.find(url: nil, location: "", notes: text)?.provider
    }

    private static func meetingLinks(_ suite: TestSuite) {
        suite.expect(provider("https://meet.google.com/abc-defg-hij") == .meet, "a Meet code is a Google Meet call")
        suite.expect(provider("Join: https://us02web.zoom.us/j/81234567890?pwd=abc") == .zoom,
                     "a Zoom link on a regional host is a Zoom call")
        suite.expect(provider("zoommtg://zoom.us/join?confno=81234567890") == .zoom, "Zoom's own scheme is a Zoom call")
        suite.expect(provider("https://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=%7b%7d") == .teams,
                     "a Teams meetup-join link is a Teams call")
        suite.expect(provider("https://teams.live.com/meet/9387401234") == .teams, "a personal Teams link is a Teams call")
        suite.expect(provider("https://acme.webex.com/meet/alex") == .webex
                     && provider("https://acme.webex.com/acme/j.php?MTID=m1234") == .webex,
                     "Webex personal rooms and meeting numbers are Webex calls")
        suite.expect(provider("Agenda https://docs.google.com/document/d/1 then https://meet.google.com/xyz-abcd-efg") == .meet,
                     "the call is found among other links in the notes")
        let wrapped = "https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fteams.microsoft.com%2Fl%2Fmeetup-join%2F19%253ax&data=1"
        let unwrapped = NotchMeetingLinks.find(url: nil, location: "", notes: wrapped)
        suite.expect(unwrapped?.provider == .teams && unwrapped?.url.host == "teams.microsoft.com",
                     "an Outlook safe link opens the call it wraps")
        for text in ["https://meet.google.com/", "https://zoom.us/pricing", "https://example.com/meet/alex",
                     "https://www.webex.com/pricing", "Sala 3, segunda planta", ""] {
            suite.expect(provider(text) == nil, "no call link in \(text.isEmpty ? "an empty text" : text)")
        }
        let own = URL(string: "https://meet.google.com/own-link-abc")
        let found = NotchMeetingLinks.find(url: own, location: "https://us02web.zoom.us/j/1",
                                           notes: "https://teams.live.com/meet/2")
        suite.expect(found?.url == own, "the event's own link comes before its location and notes")
        suite.expect(NotchMeetingLinks.find(url: URL(string: "https://example.com"), location: "https://us02web.zoom.us/j/1",
                                            notes: "https://teams.live.com/meet/2")?.provider == .zoom,
                     "a link that is no call gives way to the location, before the notes")
    }

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }()
    /// 13-12-2026 at 16:16 in Madrid.
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 16, minute: 16))!

    private static func event(_ id: String, from start: TimeInterval, minutes: Double, allDay: Bool = false) -> NotchCalendarEvent {
        let begin = now.addingTimeInterval(start * 60)
        return NotchCalendarEvent(id: id, title: id, calendar: "Trabajo", start: begin,
                                  end: begin.addingTimeInterval(minutes * 60), allDay: allDay, location: "")
    }

    private static func eventTile(_ suite: TestSuite) {
        func tile(_ events: [NotchCalendarEvent], access: NotchCalendarAccessState = .granted,
                  enabled: Bool = true) -> NotchMusicAgendaEvent {
            NotchMusicAgenda.eventTile(enabled: enabled, access: access, events: events, now: now, calendar: calendar)
        }
        let soon = event("llamada", from: 14, minutes: 30)
        suite.expect(tile([soon], enabled: false) == .hidden, "with the calendar off there is no event tile")
        suite.expect(tile([soon], access: .notDetermined) == .permission(denied: false),
                     "without an answer yet the tile asks for calendar access")
        suite.expect(tile([soon], access: .denied) == .permission(denied: true),
                     "refused access sends to Settings instead of asking again")
        suite.expect(tile([]) == .free, "no events: nothing more today")
        suite.expect(tile([event("mañana", from: 9 * 60, minutes: 30)]) == .free,
                     "an event tomorrow leaves today free")
        suite.expect(tile([event("todo el día", from: -60, minutes: 24 * 60, allDay: true)]) == .free,
                     "an all-day event is not a next event")
        suite.expect(tile([event("pasado", from: -60, minutes: 30)]) == .free, "an event that has ended is not shown")
        let ongoing = event("en curso", from: -30, minutes: 120)
        suite.expect(tile([ongoing, soon]) == .event(soon, ongoing: false),
                     "an event starting within the hour comes before one under way")
        let later = event("tarde", from: 90, minutes: 30)
        suite.expect(tile([ongoing, later]) == .event(ongoing, ongoing: true),
                     "with the next one more than an hour away, the one under way shows")
        suite.expect(tile([later]) == .event(later, ongoing: false), "the next one today shows even hours ahead")
        let older = event("antes", from: -90, minutes: 180)
        suite.expect(tile([older, ongoing]) == .event(ongoing, ongoing: true),
                     "of two events under way, the one that started last shows")
    }

    private static func countdown(_ suite: TestSuite) {
        func urgency(_ minutes: Double, ongoing: Bool = false) -> NotchMusicAgendaUrgency {
            NotchMusicAgenda.urgency(start: now.addingTimeInterval(minutes * 60), ongoing: ongoing, now: now)
        }
        suite.expect(urgency(61) == .later && urgency(60) == .soon && urgency(5.5) == .soon,
                     "the hour before an event counts down")
        suite.expect(urgency(5) == .imminent && urgency(0.2) == .imminent, "five minutes or less is urgent")
        suite.expect(urgency(-10, ongoing: true) == .now, "an event under way is now")
        let soon = event("llamada", from: 14, minutes: 30)
        let reading = NotchMusicAgenda.ringReading(soon, ongoing: false, now: now)
        suite.expect(reading.value == 14 && !reading.hours, "fourteen minutes before, the ring reads 14 min")
        let early = NotchMusicAgenda.ringReading(event("x", from: 13.1, minutes: 30), ongoing: false, now: now)
        suite.expect(early.value == 14, "a part of a minute counts as a whole one, so 0 never shows before the start")
        let far = NotchMusicAgenda.ringReading(event("x", from: 130, minutes: 30), ongoing: false, now: now)
        suite.expect(far.value == 2 && far.hours, "beyond the hour the ring reads whole hours")
        let underway = event("en curso", from: -15, minutes: 30)
        suite.expect(NotchMusicAgenda.ringReading(underway, ongoing: true, now: now).value == 15,
                     "under way the ring reads what is left")
        suite.expectClose(NotchMusicAgenda.ringProgress(soon, ongoing: false, now: now), 46.0 / 60, "ring 14 min before")
        suite.expectClose(NotchMusicAgenda.ringProgress(underway, ongoing: true, now: now), 0.5, "ring halfway through")
        suite.expectClose(NotchMusicAgenda.ringProgress(event("x", from: 200, minutes: 30), ongoing: false, now: now), 0,
                          "an event hours away leaves the ring empty")
        let spanish = Locale(identifier: "es")
        let short = NotchMusicAgenda.durationText(14 * 60, locale: spanish)
        let long = NotchMusicAgenda.durationText(80 * 60, locale: spanish)
        suite.expect(short.contains("14") && !short.contains("h"), "14 minutes read as minutes: \(short)")
        suite.expect(long.contains("1") && long.contains("20"), "80 minutes read as an hour and twenty: \(long)")
        suite.expect(NotchMusicAgenda.durationText(10, locale: spanish).contains("1"),
                     "seconds before a start read as one minute, never zero")
    }

    private static func timerAndColumn(_ suite: TestSuite) {
        var session = NotchTimerSession()
        suite.expect(NotchMusicAgenda.timerTile(enabled: false, session: session) == .hidden, "with the timer off, no tile")
        suite.expect(NotchMusicAgenda.timerTile(enabled: true, session: session) == .idle,
                     "with nothing running, the tile offers a Pomodoro")
        session.start(mode: .pomodoro, minutes: 25, now: 0)
        suite.expect(NotchMusicAgenda.timerTile(enabled: true, session: session) == .session, "a running Pomodoro shows")
        suite.expectClose(NotchMusicAgenda.timerProgress(session, at: 750) ?? -1, 0.5, "halfway through the focus")
        var stopwatch = NotchTimerSession()
        stopwatch.start(mode: .stopwatch, minutes: 0, now: 0)
        suite.expect(NotchMusicAgenda.timerProgress(stopwatch, at: 30) == nil, "a stopwatch has no ring to fill")

        suite.expect(!NotchMusicAgenda.showsColumn(width: 424, calendar: true, timer: true),
                     "«Compacta» keeps the full-width player")
        suite.expect(NotchMusicAgenda.showsColumn(width: 504, calendar: true, timer: false)
                     && NotchMusicAgenda.showsColumn(width: 504, calendar: false, timer: true),
                     "«Amplia» splits for a calendar or a timer")
        suite.expect(!NotchMusicAgenda.showsColumn(width: 504, calendar: false, timer: false),
                     "with neither, the player keeps the whole page")
        for band: CGFloat in [0, 32, 36, 38] {
            let page = NotchMusicAgenda.pageHeight(band: band)
            suite.expect(page <= NotchLayout.spaciousContentHeight,
                         "the page fits «Amplia» without scrolling beside a \(band)-point row: \(page)")
        }
        suite.expectClose(Double(NotchMusicAgenda.pageHeight(band: 36)), 232, "page height beside a camera")
    }

    private static func upNext(_ suite: TestSuite) {
        func item(_ id: String, _ offset: Int, _ title: String) -> NotchQueueItem {
            NotchQueueItem(id: id, offset: offset, title: title, artist: "Artista", duration: 200)
        }
        func snapshot(_ items: [NotchQueueItem]) -> NotchQueueSnapshot {
            NotchQueueSnapshot(requestID: UUID(), currentIdentifier: "now", pid: 1, items: items, canPlay: true)
        }
        suite.expect(NotchMusicAgenda.upNext(nil) == nil, "a player that shares no queue shows no line")
        suite.expect(NotchMusicAgenda.upNext(snapshot([])) == nil, "an empty queue shows no line")
        suite.expect(NotchMusicAgenda.upNext(snapshot([item("a", 1, "  ")])) == nil, "an entry without a name shows no line")
        suite.expect(NotchMusicAgenda.upNext(snapshot([item("c", 2, "Después"), item("b", 1, "Siguiente")]))?.id == "b",
                     "the line names the song right after this one")
        suite.expect(NotchMusicAgenda.upNext(snapshot([item("a", 1, ""), item("b", 2, "Siguiente")]))?.id == "b",
                     "an unnamed entry gives way to the next named one")
    }

    private static func closedStrip(_ suite: TestSuite) {
        typealias Selection = NotchActivitySelection
        suite.expect(Selection.automaticCompanion(of: .calendar, companions: [.downloads, .music]) == .music,
                     "an event's countdown keeps the song's cover beside it")
        suite.expect(Selection.automaticCompanion(of: .timer, companions: [.music]) == .music,
                     "a running timer keeps the song's cover beside it")
        suite.expect(Selection.automaticCompanion(of: .timer, companions: []) == nil,
                     "a paused timer, or no song, keeps the countdown alone")
        suite.expect(Selection.automaticCompanion(of: .calendar, companions: [.downloads]) == nil,
                     "only the song is paired on its own; a download stays a choice")
        suite.expect(Selection.automaticCompanion(of: .music, companions: [.calendar]) == nil,
                     "the song alone borrows no countdown")
    }

    private static func readableTint(_ suite: TestSuite) {
        func contrast(_ t: NotchArtworkTint) -> Double {
            let linear = [t.red, t.green, t.blue].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return (0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2] + 0.05) / 0.05
        }
        let deepBlue = NotchArtworkTint(red: 0.2, green: 0.06, blue: 0.92)
        let lifted = NotchMusicAgenda.readableTint(deepBlue)
        suite.expect(contrast(deepBlue) < 4.5 && contrast(lifted) >= 7.4 && contrast(lifted) < 7.6,
                     "a dark cover's colour is lifted just enough to read on black and its glow: \(contrast(lifted))")
        suite.expect(lifted.blue >= lifted.red && lifted.blue >= lifted.green, "lifting keeps the hue's leading channel")
        let green = NotchArtworkTint(red: 0.3, green: 0.9, blue: 0.5)
        suite.expect(NotchMusicAgenda.readableTint(green) == green, "a colour that already reads is left as it is")
    }
}
