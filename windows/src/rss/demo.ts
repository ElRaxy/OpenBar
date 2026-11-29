// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// Sample feeds for designing in a plain browser: island.html?rss (three
// feeds, pictures on some posts, a few read), ?rss=empty (no feeds yet),
// ?rss=loading (feeds, no posts yet); add &open to start on the page.
// settings.html?rss shows the same feeds in Settings › Content › RSS, one
// of them failing.

import { useIsland } from "../island/store";
import { setPrefs } from "../shared/prefs";
import { useRSS } from "./store";
import type { RSSFeed, RSSItem } from "./types";

function picture(hue: number, label: string): string {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="104" height="104"><defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="hsl(${hue},70%,55%)"/><stop offset="1" stop-color="hsl(${hue + 40},70%,30%)"/></linearGradient></defs><rect width="104" height="104" fill="url(#g)"/><text x="52" y="62" font-family="Segoe UI, sans-serif" font-size="30" font-weight="700" fill="rgba(255,255,255,0.9)" text-anchor="middle">${label}</text></svg>`;
  return `data:image/svg+xml,${encodeURIComponent(svg)}`;
}

function badge(color: string, letter: string): string {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32" rx="7" fill="${color}"/><text x="16" y="22" font-family="Segoe UI, sans-serif" font-size="18" font-weight="700" fill="#fff" text-anchor="middle">${letter}</text></svg>`;
  return `data:image/svg+xml,${encodeURIComponent(svg)}`;
}

export function demoFeeds(): RSSFeed[] {
  return [
    {
      id: "a",
      url: "https://blog.example.com/feed.xml",
      name: "",
      title: "Example Engineering",
      icon: badge("#ff6a00", "E"),
      checked: Date.now(),
    },
    {
      id: "b",
      url: "https://news.example.org/atom",
      name: "Morning news",
      title: "The Example Times",
      icon: badge("#2f6fde", "T"),
      checked: Date.now(),
    },
    {
      id: "c",
      url: "https://down.example.net/rss",
      name: "",
      title: "Release notes",
      icon: badge("#3aa76d", "R"),
      problem: { kind: "status", code: 503 },
      checked: Date.now(),
    },
  ];
}

export function demoItems(now: number): RSSItem[] {
  const minute = 60_000;
  const post = (feed: string, n: number, title: string, ago: number, image?: string): RSSItem => ({
    id: `${feed}\u001f${n}`,
    feed,
    title,
    link: `https://example.com/${feed}/${n}`,
    date: now - ago,
    image,
  });
  return [
    post("a", 1, "How we cut our build times in half with a shared cache", 4 * minute, picture(18, "CI")),
    post("b", 1, "City council approves the new riverside bike lanes after two years of debate", 22 * minute),
    post("c", 1, "Version 4.2: offline mode, faster sync and a darker dark theme", 55 * minute, picture(150, "4.2")),
    post("a", 2, "A field guide to flaky tests", 3 * 60 * minute),
    post("b", 2, "Weekend forecast: clear skies and the first frost of the season", 5 * 60 * minute, picture(205, "☀")),
    post("a", 3, "Postmortem: the Tuesday outage, minute by minute", 26 * 60 * minute, picture(280, "!")),
    post("c", 2, "Version 4.1.3 fixes a crash when importing large libraries", 2 * 24 * 60 * minute),
    post("b", 3, "Five small museums worth the detour this winter", 3 * 24 * 60 * minute),
  ];
}

export function seedRSSDemo(kind: string | null) {
  const now = Date.now();
  const feeds = kind === "empty" ? [] : demoFeeds();
  const items = kind === "empty" || kind === "loading" ? [] : demoItems(now);
  useRSS.setState({
    feeds,
    items,
    read: items.filter((i) => i.id.endsWith("3") || i.id === "a\u001f2").map((i) => i.id),
    refreshing: kind === "loading",
    adding: false,
    received: true,
  });
}

export function startRSSDemo(kind: string | null) {
  seedRSSDemo(kind);
  const sections = { ...useIsland.getState().settings.sections, rss: true };
  void setPrefs({ island: { sections } }).then(() => {
    if (new URLSearchParams(location.search).has("open")) useIsland.getState().open("rss");
  });
}
