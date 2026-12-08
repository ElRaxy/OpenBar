// SPDX-License-Identifier: GPL-3.0-or-later

import { describe, expect, it } from "vitest";
import { importIcalendar } from "./icalImport";

const now = Date.UTC(2026, 5, 1);
const calendar = (body: string) => `BEGIN:VCALENDAR\nVERSION:2.0\n${body.trim()}\nEND:VCALENDAR`;

describe("importIcalendar", () => {
  it("preserves all-day dates, UTC times, and folded event text", () => {
    const text = calendar(`
BEGIN:VEVENT
UID:holiday@example.com
DTSTART;VALUE=DATE:20260605
DTEND;VALUE=DATE:20260607
SUMMARY:Holiday
END:VEVENT
BEGIN:VEVENT
UID:meeting@example.com
DTSTART:20260606T120000Z
DTEND:20260606T130000Z
SUMMARY:Team check-in
LOCATION:Office\\, West
DESCRIPTION:First line\\nSecond
  line
END:VEVENT`);
    const [holiday, meeting] = importIcalendar(text, "Untitled", now).events;
    expect(holiday).toMatchObject({
      allDay: true,
      start: new Date(2026, 5, 5).getTime(),
      end: new Date(2026, 5, 7).getTime(),
    });
    expect(meeting).toMatchObject({
      title: "Team check-in",
      start: Date.UTC(2026, 5, 6, 12),
      end: Date.UTC(2026, 5, 6, 13),
      location: "Office, West",
      description: "First line\nSecond line",
    });
    expect(importIcalendar(text, "Untitled", now).events).toEqual([holiday, meeting]);
  });

  it("expands repeats and applies exclusions, edits and cancellations", () => {
    const text = calendar(`
BEGIN:VEVENT
UID:daily@example.com
DTSTART:20260601T090000Z
DTEND:20260601T100000Z
RRULE:FREQ=DAILY;COUNT=5
EXDATE:20260602T090000Z
SUMMARY:Daily
END:VEVENT
BEGIN:VEVENT
UID:daily@example.com
RECURRENCE-ID:20260603T090000Z
DTSTART:20260603T120000Z
DTEND:20260603T130000Z
SUMMARY:Moved
END:VEVENT
BEGIN:VEVENT
UID:daily@example.com
RECURRENCE-ID:20260604T090000Z
STATUS:CANCELLED
END:VEVENT`);
    const { events } = importIcalendar(text, "Untitled", now);
    expect(events.map(({ title, start }) => [title, start])).toEqual([
      ["Daily", Date.UTC(2026, 5, 1, 9)],
      ["Moved", Date.UTC(2026, 5, 3, 12)],
      ["Daily", Date.UTC(2026, 5, 5, 9)],
    ]);
    expect(new Set(events.map((event) => event.key)).size).toBe(3);
  });

  it("honors an embedded calendar time zone and rejects a web page", () => {
    const text = calendar(`
BEGIN:VTIMEZONE
TZID:Example/Pacific
BEGIN:STANDARD
DTSTART:19700101T000000
TZOFFSETFROM:-0800
TZOFFSETTO:-0800
END:STANDARD
END:VTIMEZONE
BEGIN:VEVENT
UID:west@example.com
DTSTART;TZID=Example/Pacific:20260601T090000
DTEND;TZID=Example/Pacific:20260601T100000
SUMMARY:West
END:VEVENT`);
    expect(importIcalendar(text, "Untitled", now).events[0]?.start).toBe(Date.UTC(2026, 5, 1, 17));
    expect(() => importIcalendar("<html>sign in</html>", "Untitled", now)).toThrow();
  });

  it("uses the imported calendar's title and UID as source metadata", () => {
    const text = calendar("X-WR-CALNAME:Team calendar\nUID:calendar@example.com");
    const parsed = importIcalendar(text, "Untitled", now);
    expect(parsed.title).toBe("Team calendar");
    expect(parsed.uid).toBe("calendar@example.com");
  });
});
