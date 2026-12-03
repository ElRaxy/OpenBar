// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { renderToStaticMarkup } from "react-dom/server";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { DEFAULT_SESSION_PREFS } from "../shared/prefs";
import type { RecentSession } from "./recent";
import { RecentPage, RecentToggle } from "./RecentSessions";
import { useRecent } from "./recentStore";
import { useSessions } from "./store";

// Server rendering asks Zustand for its initial snapshot; read the test state.
vi.mock("./store", async (importOriginal) => {
  const actual = await importOriginal<typeof import("./store")>();
  const store = actual.useSessions;
  return {
    ...actual,
    useSessions: Object.assign(
      (select: (state: ReturnType<typeof store.getState>) => unknown) => select(store.getState()),
      store,
    ),
  };
});
vi.mock("./recentStore", async (importOriginal) => {
  const actual = await importOriginal<typeof import("./recentStore")>();
  const store = actual.useRecent;
  return {
    ...actual,
    useRecent: Object.assign(
      (select: (state: ReturnType<typeof store.getState>) => unknown) => select(store.getState()),
      store,
    ),
  };
});

const now = Date.now() / 1000;
const at = (over: Partial<RecentSession> & Pick<RecentSession, "id">): RecentSession => ({
  key: `${over.provider ?? "claude"}:${over.id}`,
  provider: "claude",
  home: "/h/.claude",
  cwd: "/r/app",
  project: "app",
  startedAt: now - 7200,
  endedAt: now - 3600,
  ending: "finished",
  folder: "ok",
  canBackground: true,
  canFork: true,
  ...over,
});

function page(list: RecentSession[], state: Partial<ReturnType<typeof useRecent.getState>> = {}, grouping = "project") {
  useSessions.setState({ prefs: { ...DEFAULT_SESSION_PREFS, grouping: grouping as "project" }, names: {} });
  useRecent.setState({ list, open: true, expanded: null, query: "", busy: null, undo: null, asking: null, ...state });
  return renderToStaticMarkup(<RecentPage />);
}

beforeEach(() => useSessions.setState({ names: {} }));

describe("RecentPage", () => {
  it("puts the newest session in the large card and the rest under their projects", () => {
    const html = page([
      at({ id: "old", title: "Older", project: "api", endedAt: now - 9000 }),
      at({ id: "new", title: "Newest", endedAt: now - 60 }),
      at({ id: "mid", title: "Middle", endedAt: now - 600 }),
    ]);
    expect(html).toContain("r-hero");
    expect(html.indexOf("Newest")).toBeLessThan(html.indexOf("Middle"));
    expect(html.indexOf("Middle")).toBeLessThan(html.indexOf("Older"));
    expect(html.match(/s-group-head/g)).toHaveLength(2);
  });

  it("names a session with no title by its agent and time, never anything it said", () => {
    const html = page([at({ id: "a" }), at({ id: "b", provider: "codex", canBackground: false })]);
    expect(html).toMatch(/Claude Code · /);
    expect(html).toMatch(/Codex · /);
  });

  it("uses the island's own name for a session first", () => {
    useSessions.setState({ names: { a: "My name" } });
    useRecent.setState({ list: [at({ id: "a", title: "Agent title" })], open: true });
    const html = renderToStaticMarkup(<RecentPage />);
    expect(html).toContain("My name");
    expect(html).not.toContain("Agent title");
  });

  it("marks how each one ended", () => {
    const html = page(
      [
        at({ id: "f", endedAt: now - 10 }),
        at({ id: "s", ending: "stopped", endedAt: now - 20 }),
        at({ id: "l", ending: "limit", resetsAt: now + 3600, endedAt: now - 30 }),
        at({ id: "u", ending: "unknown", endedAt: now - 40 }),
      ],
      {},
      "none",
    );
    expect(html.match(/r-ending is-finished/g)).toHaveLength(1);
    expect(html.match(/r-ending is-stopped/g)).toHaveLength(1);
    expect(html.match(/r-ending is-limit/g)).toHaveLength(1);
    expect(html).not.toContain("is-unknown");
    expect(html).toMatch(/Limit resets/);
  });

  it("opens a row's tray with only the actions its agent has", () => {
    const codex = at({ id: "c", provider: "codex", canBackground: false, endedAt: now - 500 });
    const html = page([at({ id: "top", endedAt: now - 10 }), codex], { expanded: codex.key });
    expect(html).toContain('aria-label="Fork"');
    expect(html).toContain('aria-label="Open folder"');
    expect(html).toContain('aria-label="Copy resume command"');
    expect(html).toContain('aria-label="Hide"');
    // The large card offers it for Claude Code; the Codex row's tray does not.
    const tray = html.slice(html.indexOf("r-tray-buttons"));
    expect(tray).not.toContain('aria-label="Resume in background"');
  });

  it("asks what to do before Codex goes on in the background", () => {
    const codex = at({ id: "c", provider: "codex", endedAt: now - 500 });
    const html = page([at({ id: "top", endedAt: now - 10 }), codex], { expanded: codex.key, asking: codex.key });
    expect(html).toContain("r-ask");
    expect(html).toContain("What should it do next?");
  });

  it("offers to make a removed worktree again, or the main folder", () => {
    const gone = at({ id: "g", cwd: "/r/app/.claude/worktrees/fix", folder: "worktreeGone", endedAt: now - 500 });
    const html = page([at({ id: "top", endedAt: now - 10 }), gone], { expanded: gone.key });
    expect(html).toContain("Worktree removed");
    expect(html).toContain("Recreate");
    expect(html).toContain("Main folder");
  });

  it("offers the same in the large card when the newest session's worktree is gone", () => {
    const gone = at({ id: "g", cwd: "/r/app/.claude/worktrees/fix", folder: "worktreeGone", endedAt: now - 5 });
    const html = page([gone, at({ id: "older", endedAt: now - 500 })]);
    expect(html).toContain("r-hero-wide");
    expect(html).toContain("Recreate");
    expect(html).toContain("Main folder");
  });

  it("asks Codex's message in the large card too", () => {
    const codex = at({ id: "c", provider: "codex", endedAt: now - 5 });
    const html = page([codex], { asking: codex.key });
    expect(html).toContain("r-hero-wide");
    expect(html).toContain("What should it do next?");
  });

  it("says why an action failed", () => {
    const row = at({ id: "x", endedAt: now - 500 });
    const html = page([at({ id: "top", endedAt: now - 10 }), row], {
      expanded: row.key,
      busy: { key: row.key, action: "fork", phase: "failed", problem: "Folder is gone" },
    });
    expect(html).toContain('role="alert"');
    expect(html).toContain("Folder is gone");
  });

  it("keeps a row whose folder is gone from being resumed", () => {
    const html = page([at({ id: "m", folder: "missing" })]);
    expect(html).toMatch(/r-resume[^"]*" aria-label="Resume" title="Folder is gone" disabled/);
  });

  it("leaves out what the person hid or cleared", () => {
    useSessions.setState({
      prefs: { ...DEFAULT_SESSION_PREFS, recentHidden: ["claude:h"], recentClearedAt: now - 5000 },
    });
    useRecent.setState({
      list: [
        at({ id: "h", title: "Hidden one" }),
        at({ id: "o", title: "Old one", endedAt: now - 6000 }),
        at({ id: "k", title: "Kept" }),
      ],
      open: true,
    });
    const html = renderToStaticMarkup(<RecentPage />);
    expect(html).toContain("Kept");
    expect(html).not.toContain("Hidden one");
    expect(html).not.toContain("Old one");
  });

  it("finds nothing politely, and says so when there is nothing at all", () => {
    expect(page([at({ id: "a", title: "Alpha" })], { query: "zzz" })).toContain("No matches");
    expect(page([])).toContain("Nothing recent");
  });
});

describe("RecentToggle", () => {
  it("shows only with something to show, and not when Recent is off", () => {
    useSessions.setState({ prefs: { ...DEFAULT_SESSION_PREFS } });
    useRecent.setState({ list: [], open: false });
    expect(renderToStaticMarkup(<RecentToggle />)).toBe("");
    useRecent.setState({ list: [at({ id: "a" })] });
    expect(renderToStaticMarkup(<RecentToggle />)).toContain('aria-label="Recent sessions"');
    useSessions.setState({ prefs: { ...DEFAULT_SESSION_PREFS, recentEnabled: false } });
    expect(renderToStaticMarkup(<RecentToggle />)).toBe("");
  });
});
