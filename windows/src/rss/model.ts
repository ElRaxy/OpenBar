// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// The page's reading of the feeds (NotchRSSSupport.timeline and friends):
// one list newest first, a filter per feed, unread posts, names and icons.

import type { RSSFeed, RSSItem } from "./types";

/** Every feed's posts in one list, newest first, without removed feeds. */
export function timeline(items: RSSItem[], feeds: RSSFeed[], filter: string | null = null): RSSItem[] {
  const known = new Set(feeds.map((f) => f.id));
  return items
    .filter((i) => known.has(i.feed) && (filter === null || i.feed === filter))
    .sort((a, b) => b.date - a.date || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
}

export const unread = (items: RSSItem[], read: readonly string[]): RSSItem[] => {
  const seen = new Set(read);
  return items.filter((i) => !seen.has(i.id));
};

/** The person's name, the feed's title, or its host. */
export function displayName(feed: RSSFeed | undefined): string {
  if (!feed) return "";
  const own = feed.name.trim();
  if (own) return own;
  if (feed.title) return feed.title;
  try {
    return new URL(feed.url).host;
  } catch {
    return feed.url;
  }
}

/** The feed's own picture, else the site's favicon. */
export function iconUrl(feed: RSSFeed | undefined): string | null {
  if (!feed) return null;
  if (feed.icon) return feed.icon;
  try {
    const base = new URL(feed.site ?? feed.url);
    return `${base.protocol}//${base.host}/favicon.ico`;
  } catch {
    return null;
  }
}

/** "5 min ago", "3 hr ago", "2 days ago" in the island's language; never ahead of now. */
export function ago(date: number, now: number, locale: string): string {
  // A post dated ahead of this computer's clock (a feed's wrong zone, a clock
  // running late) reads as just now, never "in 2 hours".
  const seconds = Math.round((Math.min(date, now) - now) / 1000);
  const format = new Intl.RelativeTimeFormat(locale, { numeric: "auto", style: "short" });
  const steps: [Intl.RelativeTimeFormatUnit, number][] = [
    ["second", 60],
    ["minute", 60],
    ["hour", 24],
    ["day", 7],
    ["week", 4.35],
    ["month", 12],
    ["year", Infinity],
  ];
  let value = seconds;
  for (const [unit, size] of steps) {
    if (Math.abs(value) < size) return format.format(Math.round(value), unit);
    value /= size;
  }
  return format.format(Math.round(value), "year");
}
