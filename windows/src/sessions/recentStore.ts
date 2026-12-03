// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// Recent's state (#332): the list the app read, which view shows, the open
// row, the search, and a row's action in flight. What the person hid lives
// in the section's preferences, so it outlives a restart.

import { create } from "zustand";
import { bridge, inTauri } from "../shared/bridge";
import { RECENT_HIDDEN_LIMIT, setPrefs, type SessionPrefs } from "../shared/prefs";
import type { RecentSession } from "./recent";
import { useSessions } from "./store";

/** What a press on a row's tray does. */
export type RecentAction = "resume" | "background" | "fork" | "folder" | "copy" | "hide";

/** A row's action in flight, then its outcome for a moment, with why it failed. */
export type RecentBusy = {
  key: string;
  action: RecentAction;
  phase: "working" | "done" | "failed";
  problem?: string;
};

interface RecentState {
  list: RecentSession[];
  /** Recent shows in place of the live list (the band's clock). */
  open: boolean;
  /** The row whose tray is out. */
  expanded: string | null;
  query: string;
  busy: RecentBusy | null;
  /** The row just hidden, offered back for a few seconds. */
  undo: { keys: string[]; until: number } | null;
  /** The row whose tray asks for the message Codex goes on with in the background. */
  asking: string | null;
  setOpen(open: boolean): void;
  expand(key: string | null): void;
  setQuery(query: string): void;
  receive(list: RecentSession[]): void;
  setBusy(busy: RecentBusy | null): void;
  ask(key: string | null): void;
  /** Gone from Recent once it runs again. */
  drop(key: string): void;
}

export const useRecent = create<RecentState>((set, get) => ({
  list: [],
  open: false,
  expanded: null,
  query: "",
  busy: null,
  undo: null,
  asking: null,
  setOpen: (open) => set({ open, expanded: null, asking: null, query: open ? get().query : "" }),
  expand: (key) => set({ expanded: get().expanded === key ? null : key, asking: null }),
  setQuery: (query) => set({ query, expanded: null, asking: null }),
  receive: (list) => set({ list }),
  setBusy: (busy) => set({ busy }),
  ask: (asking) => set({ asking }),
  drop: (key) =>
    set((s) => ({
      list: s.list.filter((x) => x.key !== key),
      expanded: s.expanded === key ? null : s.expanded,
      asking: s.asking === key ? null : s.asking,
    })),
}));

/** What Recent lists: not hidden, not cleared. */
export function visibleRecent(
  list: readonly RecentSession[],
  prefs: Pick<SessionPrefs, "recentHidden" | "recentClearedAt">,
): RecentSession[] {
  const hidden = new Set(prefs.recentHidden);
  return list.filter((x) => !hidden.has(x.key) && x.endedAt > prefs.recentClearedAt);
}

function savePrefs(patch: Partial<SessionPrefs>) {
  useSessions.setState((s) => ({ prefs: { ...s.prefs, ...patch } }));
  void setPrefs({ sessions: patch });
}

/** Hidden in Openbar only; the agent's own files stay as they are. */
export function hideRecent(key: string) {
  const hidden = useSessions.getState().prefs.recentHidden.filter((k) => k !== key);
  savePrefs({ recentHidden: [...hidden, key].slice(-RECENT_HIDDEN_LIMIT) });
  useRecent.setState((s) => ({
    expanded: s.expanded === key ? null : s.expanded,
    undo: { keys: [key], until: Date.now() + 4000 },
  }));
}

export function undoHide() {
  const undo = useRecent.getState().undo;
  if (!undo) return;
  savePrefs({ recentHidden: useSessions.getState().prefs.recentHidden.filter((k) => !undo.keys.includes(k)) });
  useRecent.setState({ undo: null });
}

/** Everything listed now leaves Recent; sessions that end later show again. */
export function clearRecent(now: number) {
  savePrefs({ recentClearedAt: now, recentHidden: [] });
  useRecent.setState({ expanded: null, undo: null, asking: null });
}

let reading: Promise<void> | null = null;

/** Reads the agents' files again (the app keeps what didn't change). */
export function refreshRecent(): Promise<void> {
  if (!inTauri) return Promise.resolve();
  const prefs = useSessions.getState().prefs;
  if (!prefs.recentEnabled) {
    useRecent.getState().receive([]);
    return Promise.resolve();
  }
  reading ??= bridge.sessions
    .recent(prefs.recentDays)
    .then((list) => {
      if (list) useRecent.getState().receive(list);
    })
    .catch(() => undefined)
    .finally(() => {
      reading = null;
    });
  return reading;
}
