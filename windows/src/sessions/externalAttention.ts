// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// What a new notice or question from a script does beyond its row (#410):
// a notice sounds like a finished turn and shows a short island notice; a
// question sounds like a session's question and opens the island where
// sessions may. Muted folders and quiet hours keep both quiet, as they do
// sessions (#310).

import type { SessionPrefs } from "../shared/prefs";
import type { ExternalItem } from "./externalTypes";
import { mayInterrupt, type Attention } from "./quiet";
import { SOUND_KEYS, soundsMuted } from "./soundPreferences";

/** A notice counts as a finished turn, a question as a question (never a permission ask). */
export const externalAttention = (item: Pick<ExternalItem, "kind">): Attention =>
  item.kind === "question" ? "question" : "finished";

/** Whether it may make a sound or open the island by itself now. */
export function externalAttracts(
  item: Pick<ExternalItem, "kind" | "quiet">,
  prefs: SessionPrefs,
  now: Date,
  dnd: boolean | null,
): boolean {
  return !item.quiet && mayInterrupt(prefs, now, dnd, externalAttention(item));
}

/** The sound to play for it, or null: none chosen, muted, or the list already in front. */
export function externalSound(
  item: Pick<ExternalItem, "kind" | "quiet">,
  prefs: SessionPrefs,
  now: Date,
  dnd: boolean | null,
  inView: boolean,
): string | null {
  if (inView || !externalAttracts(item, prefs, now, dnd)) return null;
  if (soundsMuted(prefs, now.getTime() / 1000) || prefs.soundVolume <= 0) return null;
  const kind = item.kind === "question" ? "question" : "finished";
  const choice = prefs[SOUND_KEYS[kind]];
  return choice === "none" ? null : choice;
}

/** Fresh enough to announce: a window reloading its list isn't news. */
export const FRESH_SECONDS = 5;
export const isFresh = (item: Pick<ExternalItem, "at">, now: number) => now - item.at <= FRESH_SECONDS;
