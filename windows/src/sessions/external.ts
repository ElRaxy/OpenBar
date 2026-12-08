// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// Notices and questions from `openbar notify`, `openbar ask`, scripts and
// MCP clients (#410): what the Sessions list shows of them, where, and the
// answers going back (external/island.rs; the Mac's IslandNoticeService).

import { create } from "zustand";
import { bridge } from "../shared/bridge";
import type { Grouping } from "../shared/prefs";
import type { ExternalItem } from "./externalTypes";
import type { Counts } from "./types";
import { S } from "./strings";

export type { ExternalItem } from "./externalTypes";

interface ExternalState {
  items: ExternalItem[];
  receive(items: ExternalItem[]): void;
  /** Picks a question's choice, or with none closes it; a notice clicked away. */
  answer(id: string, choice: string | null): Promise<boolean>;
}

export const useExternal = create<ExternalState>()((set, get) => ({
  items: [],
  receive(items) {
    set({ items });
  },
  async answer(id, choice) {
    const before = get().items;
    // The row leaves at once; the next list from the app confirms it.
    set({ items: before.filter((item) => item.id !== id) });
    const done = (await bridge.external.answer(id, choice)) ?? false;
    if (!done && !get().items.some((item) => item.id === id)) {
      // Not taken (it timed out meanwhile): the app's list says what is left.
      const fresh = await bridge.external.items();
      if (fresh) set({ items: fresh });
    }
    return done;
  },
}));

let started = false;
/** Follows the app's list, once per window. */
export function startExternal() {
  if (started) return;
  started = true;
  void bridge.external.onItems((items) => useExternal.getState().receive(items));
  void bridge.external.items().then((items) => {
    if (items) useExternal.getState().receive(items);
  });
}

/** What the row is called: the title or the source; only the source with Show previews off. */
export function heading(item: ExternalItem): string {
  if (item.private) return item.kind === "question" ? S.questionFrom(item.source) : S.noticeFrom(item.source);
  return item.title ?? item.source;
}

/** The source beside a title that isn't it. */
export function byline(item: ExternalItem): string | null {
  return !item.private && item.title && item.title !== item.source ? item.source : null;
}

/** How long ago: "now", "4m", "2h". */
export function age(at: number, now: number): string {
  const seconds = Math.max(0, now - at);
  if (seconds < 60) return S.justNow;
  if (seconds < 3600) return `${Math.floor(seconds / 60)}m`;
  return `${Math.floor(seconds / 3600)}h`;
}

/** The time a question has left: "4:59", "1:02:03". */
export function countdown(deadline: number, now: number): string {
  const left = Math.max(0, Math.ceil(deadline - now));
  const h = Math.floor(left / 3600);
  const m = Math.floor((left % 3600) / 60);
  const s = String(left % 60).padStart(2, "0");
  return h > 0 ? `${h}:${String(m).padStart(2, "0")}:${s}` : `${m}:${s}`;
}

/** Questions first, the longest waiting on top; then notices, the newest on top. */
export function orderExternal(items: readonly ExternalItem[]): ExternalItem[] {
  const questions = items.filter((i) => i.kind === "question").sort((a, b) => a.at - b.at);
  const notices = items.filter((i) => i.kind === "notice").sort((a, b) => b.at - a.at);
  return [...questions, ...notices];
}

/** The group a session of that project sits in, when the list is grouped by project (groups.ts groupKey). */
export function externalGroupKey(item: ExternalItem): string | null {
  return item.projectName ? `project::${item.projectName}` : null;
}

/**
 * Where each row goes: in its project's group when the list is grouped by
 * project and that group shows, else on top of the list.
 */
export function placeExternal(
  items: readonly ExternalItem[],
  grouping: Grouping,
  groupKeys: readonly string[],
): { top: ExternalItem[]; inGroup: Map<string, ExternalItem[]> } {
  const top: ExternalItem[] = [];
  const inGroup = new Map<string, ExternalItem[]>();
  const keys = new Set(groupKeys);
  for (const item of orderExternal(items)) {
    const key = grouping === "project" ? externalGroupKey(item) : null;
    if (key && keys.has(key)) inGroup.set(key, [...(inGroup.get(key) ?? []), item]);
    else top.push(item);
  }
  return { top, inGroup };
}

/** The rows that came since the last list: the ones that make a sound or open the island. */
export function arrivals(before: readonly ExternalItem[], after: readonly ExternalItem[]): ExternalItem[] {
  const known = new Set(before.map((item) => item.id));
  return after.filter((item) => !known.has(item.id));
}

/** A question's choice as its button says it: Yes and No in the person's language. */
export function choiceLabel(item: ExternalItem, choice: string): string {
  if (!item.yesNo) return choice;
  return choice.toLowerCase() === "yes" ? S.externalYes : choice.toLowerCase() === "no" ? S.externalNo : choice;
}

/** Questions waiting on the person, not muted: they count as waiting in the closed island, as on the Mac. */
export function waitingQuestions(items: readonly ExternalItem[]): number {
  return items.filter((item) => item.kind === "question" && !item.quiet).length;
}

/** The sessions' counts with the waiting questions added; the same object when there are none. */
export function withQuestions(counts: Counts, questions: number): Counts {
  return questions > 0 ? { ...counts, waiting: counts.waiting + questions } : counts;
}
