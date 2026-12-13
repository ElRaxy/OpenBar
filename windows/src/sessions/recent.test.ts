// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { beforeEach, describe, expect, it } from "vitest";
import { DEFAULT_SESSION_PREFS, RECENT_HIDDEN_LIMIT, resolve, type StoredPrefs } from "../shared/prefs";
import { ago, clockAt, groupRecent, orderRecent, recentName, searchRecent, type RecentSession } from "./recent";
import { demoRecent } from "./recentDemo";
import { clearRecent, hideRecent, undoHide, useRecent, visibleRecent } from "./recentStore";
import { useSessions } from "./store";

const NOW = Date.UTC(2026, 11, 3, 15, 0) / 1000;

/** Stored prefs as the app reads them, odd values and all. */
const resolveAs = (stored: unknown) => resolve(stored as StoredPrefs);

const at = (over: Partial<RecentSession> & Pick<RecentSession, "id">): RecentSession => ({
  key: `${over.provider ?? "claude"}:${over.id}`,
  provider: "claude",
  home: "/h/.claude",
  cwd: "/r/app",
  project: "app",
  startedAt: NOW - 3600,
  endedAt: NOW - 60,
  ending: "finished",
  folder: "ok",
  canBackground: true,
  canFork: true,
  ...over,
});

describe("orderRecent and groupRecent", () => {
  const list = orderRecent([
    at({ id: "a", project: "web", endedAt: NOW - 100 }),
    at({ id: "b", project: "api", endedAt: NOW - 50, provider: "codex" }),
    at({ id: "c", project: "web", endedAt: NOW - 10 }),
    at({ id: "d", project: "api", endedAt: NOW - 500 }),
  ]);

  it("lists the newest first", () => {
    expect(list.map((s) => s.id)).toEqual(["c", "b", "a", "d"]);
  });

  it("groups by project in the order of each group's newest session", () => {
    const groups = groupRecent(list, "project");
    expect(groups.map((g) => [g.title, g.sessions.map((s) => s.id)])).toEqual([
      ["web", ["c", "a"]],
      ["api", ["b", "d"]],
    ]);
    expect(new Set(groups.map((g) => g.key)).size).toBe(2);
  });

  it("groups by agent, named the agent's way", () => {
    const groups = groupRecent(list, "agent");
    expect(groups.map((g) => [g.title, g.provider, g.sessions.length])).toEqual([
      ["Claude Code", "claude", 3],
      ["Codex", "codex", 1],
    ]);
  });

  it("keeps an empty list empty", () => {
    expect(groupRecent([], "project")).toEqual([]);
  });
});

describe("searchRecent", () => {
  const list = [
    at({ id: "1", project: "Café", branch: "feat/login", title: "Fix the form" }),
    at({ id: "2", project: "api", branch: "main" }),
  ];
  const name = (s: RecentSession) => recentName(s, undefined, NOW);

  it("finds by project, branch and the name the row shows, ignoring case and accents", () => {
    expect(searchRecent(list, "cafe", name).map((s) => s.id)).toEqual(["1"]);
    expect(searchRecent(list, "LOGIN", name).map((s) => s.id)).toEqual(["1"]);
    expect(searchRecent(list, "fix form", name).map((s) => s.id)).toEqual(["1"]);
    expect(searchRecent(list, "main", name).map((s) => s.id)).toEqual(["2"]);
  });

  it("needs every word, and an empty search keeps everything", () => {
    expect(searchRecent(list, "api login", name)).toEqual([]);
    expect(searchRecent(list, "   ", name)).toHaveLength(2);
  });

  it("can only find what shows: a title the app left out can't match", () => {
    const hidden = [at({ id: "3", title: undefined })];
    expect(searchRecent(hidden, "secret prompt", name)).toEqual([]);
  });
});

describe("names and times", () => {
  it("prefers the island's own name, then the agent's title, then the agent and when", () => {
    const s = at({ id: "x", title: "Agent title" });
    expect(recentName(s, "Mine", NOW)).toBe("Mine");
    expect(recentName(s, "  ", NOW)).toBe("Agent title");
    expect(recentName(at({ id: "y" }), undefined, NOW)).toMatch(/^Claude Code · /);
    expect(recentName(at({ id: "z", provider: "codex" }), undefined, NOW)).toMatch(/^Codex · /);
  });

  it("says how long ago in the shortest words", () => {
    expect(ago(NOW - 5, NOW)).toBe("1m");
    expect(ago(NOW - 5 * 60, NOW)).toBe("5m");
    expect(ago(NOW - 3 * 3600, NOW)).toBe("3h");
    expect(ago(NOW - 2 * 86_400, NOW)).toBe("2d");
    expect(ago(NOW - 15 * 86_400, NOW)).toBe("2w");
    // A clock a little ahead never makes it negative.
    expect(ago(NOW + 30, NOW)).toBe("1m");
  });

  it("shows a weekday only past today", () => {
    const weekday = (at: number) => new Intl.DateTimeFormat("en-US", { weekday: "short" }).format(new Date(at * 1000));
    expect(clockAt(NOW - 60, NOW)).not.toContain(weekday(NOW - 60));
    expect(clockAt(NOW - 3 * 86_400, NOW)).toContain(weekday(NOW - 3 * 86_400));
  });
});

describe("hiding and clearing", () => {
  beforeEach(() => {
    useSessions.setState({ prefs: { ...DEFAULT_SESSION_PREFS } });
    useRecent.setState({ list: demoRecent(), undo: null, expanded: null });
  });

  const shown = () => visibleRecent(useRecent.getState().list, useSessions.getState().prefs).map((s) => s.key);

  it("hides a row in Openbar, offers it back, and brings it back", () => {
    const key = useRecent.getState().list[0]!.key;
    useRecent.setState({ expanded: key });
    hideRecent(key);
    expect(shown()).not.toContain(key);
    expect(useRecent.getState().expanded).toBeNull();
    expect(useRecent.getState().undo?.keys).toEqual([key]);
    undoHide();
    expect(shown()).toContain(key);
    expect(useRecent.getState().undo).toBeNull();
  });

  it("hiding twice keeps the key once", () => {
    const key = useRecent.getState().list[0]!.key;
    hideRecent(key);
    hideRecent(key);
    expect(useSessions.getState().prefs.recentHidden.filter((k) => k === key)).toHaveLength(1);
  });

  it("clears everything that ended before now, and what ends later shows", () => {
    // demoRecent() dates its rows from the real clock, so clear from there too.
    const now = Date.now() / 1000;
    clearRecent(now);
    expect(shown()).toEqual([]);
    expect(useSessions.getState().prefs.recentHidden).toEqual([]);
    const later = at({ id: "later", endedAt: now + 60 });
    useRecent.setState({ list: [...useRecent.getState().list, later] });
    expect(shown()).toEqual([later.key]);
  });
});

describe("Recent's preferences", () => {
  it("defaults to on, 14 days, nothing hidden", () => {
    const prefs = resolveAs({}).sessions;
    expect([prefs.recentEnabled, prefs.recentDays, prefs.recentHidden, prefs.recentClearedAt]).toEqual([
      true,
      14,
      [],
      0,
    ]);
  });

  it("keeps the days between 1 and 90, whole", () => {
    expect(resolveAs({ sessions: { recentDays: 0 } }).sessions.recentDays).toBe(1);
    expect(resolveAs({ sessions: { recentDays: 400 } }).sessions.recentDays).toBe(90);
    expect(resolveAs({ sessions: { recentDays: 6.6 } }).sessions.recentDays).toBe(7);
    expect(resolveAs({ sessions: { recentDays: "30" } }).sessions.recentDays).toBe(14);
  });

  it("keeps only strings in the hidden list, the newest when there are too many", () => {
    const many = Array.from({ length: RECENT_HIDDEN_LIMIT + 5 }, (_, i) => `claude:${i}`);
    const prefs = resolveAs({ sessions: { recentHidden: [...many, 7, null] } }).sessions;
    expect(prefs.recentHidden).toHaveLength(RECENT_HIDDEN_LIMIT);
    expect(prefs.recentHidden.at(-1)).toBe(`claude:${RECENT_HIDDEN_LIMIT + 4}`);
    expect(resolveAs({ sessions: { recentClearedAt: -4 } }).sessions.recentClearedAt).toBe(0);
  });
});
