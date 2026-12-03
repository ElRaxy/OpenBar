// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// Recent's state (#332): the list the app read, which view shows, the open
// row, the search, and what the person hid.

import { create } from "zustand";
import type { RecentSession } from "./recent";

/** What a press on a row's tray does. */
export type RecentAction = "resume" | "background" | "fork" | "folder" | "copy" | "hide";

/** A row's action in flight, then its outcome for a moment. */
export type RecentBusy = { key: string; action: RecentAction; phase: "working" | "done" | "failed" };

interface RecentState {
  list: RecentSession[];
  /** Recent shows in place of the live list (the band's clock). */
  open: boolean;
  /** The row whose tray is out. */
  expanded: string | null;
  query: string;
  /** Hidden in Openbar only: key → when. */
  hidden: Record<string, number>;
  /** Everything that ended before this is hidden (Clear). */
  clearedAt: number;
  busy: RecentBusy | null;
  /** The row just hidden, offered back for a few seconds. */
  undo: { keys: string[]; until: number } | null;
  setOpen(open: boolean): void;
  expand(key: string | null): void;
  setQuery(query: string): void;
  receive(list: RecentSession[]): void;
  hide(key: string): void;
  undoHide(): void;
  clear(now: number): void;
  setBusy(busy: RecentBusy | null): void;
  /** Gone from Recent once it runs again. */
  drop(key: string): void;
}

export const useRecent = create<RecentState>((set, get) => ({
  list: [],
  open: false,
  expanded: null,
  query: "",
  hidden: {},
  clearedAt: 0,
  busy: null,
  undo: null,
  setOpen: (open) => set({ open, expanded: null, query: open ? get().query : "" }),
  expand: (key) => set({ expanded: get().expanded === key ? null : key }),
  setQuery: (query) => set({ query, expanded: null }),
  receive: (list) => set({ list }),
  hide: (key) =>
    set((s) => ({
      hidden: { ...s.hidden, [key]: Date.now() / 1000 },
      expanded: s.expanded === key ? null : s.expanded,
      undo: { keys: [key], until: Date.now() + 4000 },
    })),
  undoHide: () =>
    set((s) => {
      if (!s.undo) return {};
      const hidden = { ...s.hidden };
      for (const key of s.undo.keys) delete hidden[key];
      return { hidden, undo: null };
    }),
  clear: (now) => set({ clearedAt: now, expanded: null, undo: null }),
  setBusy: (busy) => set({ busy }),
  drop: (key) => set((s) => ({ list: s.list.filter((x) => x.key !== key), expanded: null })),
}));

/** What Recent lists: not hidden, not cleared. */
export function visibleRecent(s: Pick<RecentState, "list" | "hidden" | "clearedAt">): RecentSession[] {
  return s.list.filter((x) => !(x.key in s.hidden) && x.endedAt > s.clearedAt);
}
