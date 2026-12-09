// SPDX-License-Identifier: GPL-3.0-or-later

import ICAL from "ical.js";
import type { ImportedEvent } from "./types";

export const MAX_ICS_BYTES = 5 * 1024 * 1024;
const MAX_EVENTS = 10_000;
const MAX_RECURRENCE_STEPS = 200_000;
const MAX_END = Date.UTC(2200, 0, 1);

function milliseconds(time: ICAL.Time) {
  return time.isDate ? new Date(time.year, time.month - 1, time.day).getTime() : time.toJSDate().getTime();
}

function truncate(text: string | null, length: number) {
  return Array.from(text?.trim() ?? "")
    .slice(0, length)
    .join("");
}

export class ImportTooLarge extends Error {}

export function importIcalendar(text: string, untitled: string, now = Date.now()) {
  const calendar = new ICAL.Component(ICAL.parse(text.replace(/^\uFEFF/, "")));
  if (calendar.name !== "vcalendar") throw new Error("Missing VCALENDAR");
  const components = calendar.getAllSubcomponents("vevent");
  if (components.length > MAX_EVENTS) throw new ImportTooLarge();

  const zones = new Map<string, ICAL.Timezone | undefined>();
  const events = new Map<string, ImportedEvent>();
  const first = new Date(now);
  first.setFullYear(first.getFullYear() - 1);
  const last = new Date(now);
  last.setFullYear(last.getFullYear() + 2);

  const add = (event: ICAL.Event, start: ICAL.Time, end: ICAL.Time, occurrence?: ICAL.Time) => {
    const begins = milliseconds(start);
    const ends = Math.max(begins + 1, milliseconds(end));
    if (!Number.isFinite(ends) || begins < 0 || ends > MAX_END) return;
    const key = JSON.stringify([event.uid, occurrence?.toString()]);
    events.set(key, {
      key,
      title: truncate(event.summary, 200) || untitled,
      start: begins,
      end: ends,
      allDay: start.isDate,
      location: truncate(event.location, 500),
      description: truncate(event.description, 10_000),
      color: "#59a6ff",
    });
    if (events.size > MAX_EVENTS) throw new ImportTooLarge();
  };

  try {
    for (const zone of calendar.getAllSubcomponents("vtimezone")) {
      const tzid = zone.getFirstPropertyValue("tzid");
      if (typeof tzid !== "string" || ["Z", "UTC", "GMT"].includes(tzid)) continue;
      if (!zones.has(tzid)) zones.set(tzid, ICAL.TimezoneService.get(tzid));
      ICAL.TimezoneService.register(zone);
    }
    const exceptions = new Map<string, ICAL.Component[]>();
    const cancellations = new Map<string, Set<number>>();
    const masters = new Set<string>();
    for (const component of components) {
      const uid = component.getFirstPropertyValue("uid");
      if (typeof uid !== "string" || !uid) continue;
      if (component.hasProperty("recurrence-id")) {
        if (component.getFirstPropertyValue("status") === "CANCELLED") {
          const date = component.getFirstPropertyValue("recurrence-id");
          if (date instanceof ICAL.Time) {
            const dates = cancellations.get(uid) ?? new Set<number>();
            dates.add(milliseconds(date));
            cancellations.set(uid, dates);
          }
          continue;
        }
        const group = exceptions.get(uid) ?? [];
        group.push(component);
        exceptions.set(uid, group);
      } else {
        masters.add(uid);
      }
    }
    let remaining = MAX_RECURRENCE_STEPS;
    for (const component of components) {
      const uid = component.getFirstPropertyValue("uid");
      if (typeof uid !== "string" || !uid || !component.hasProperty("dtstart")) continue;
      if (component.getFirstPropertyValue("status") === "CANCELLED") continue;
      const isException = component.hasProperty("recurrence-id");
      if (isException && masters.has(uid)) continue;
      const event = new ICAL.Event(component, { exceptions: isException ? [] : (exceptions.get(uid) ?? []) });
      if (!event.isRecurring()) {
        add(event, event.startDate, event.endDate, event.recurrenceId ?? undefined);
        continue;
      }
      const iterator = event.iterator();
      const cancelled = cancellations.get(uid);
      for (let at = iterator.next(); at; at = iterator.next()) {
        if (--remaining < 0) throw new ImportTooLarge();
        const start = milliseconds(at);
        if (start >= last.getTime()) break;
        if (cancelled?.has(start)) continue;
        const { item, startDate, endDate } = event.getOccurrenceDetails(at);
        if (milliseconds(endDate) >= first.getTime() && milliseconds(startDate) < last.getTime())
          add(item, startDate, endDate, at);
      }
    }
    const name = calendar.getFirstPropertyValue("name") ?? calendar.getFirstPropertyValue("x-wr-calname");
    const uid = calendar.getFirstPropertyValue("uid") ?? calendar.getFirstPropertyValue("x-wr-relcalid");
    return {
      events: [...events.values()].sort((a, b) => a.start - b.start),
      title: typeof name === "string" ? truncate(name, 200) : "",
      uid: typeof uid === "string" ? uid.trim() : "",
    };
  } finally {
    for (const [name, previous] of zones) {
      if (previous) ICAL.TimezoneService.register(previous, name);
      else ICAL.TimezoneService.remove(name);
    }
  }
}
