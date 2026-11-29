// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// The RSS section as the island and Settings know it (NotchRSSService.swift):
// what rss/mod.rs last sent, the feed the page shows alone, and telling Rust
// when the section is on so feeds are read only then.

import { create } from "zustand";
import { openUrl } from "@tauri-apps/plugin-opener";
import { modulesOf, useIsland } from "../island/store";
import { bridge, inTauri } from "../shared/bridge";
import type { RSSItem, RSSSnapshot } from "./types";

export interface RSSState extends RSSSnapshot {
  /** A first answer from rss/mod.rs has arrived. */
  received: boolean;
  /** The feed the page shows alone; null shows every feed. */
  filter: string | null;
}

export const useRSS = create<RSSState>(() => ({
  feeds: [],
  items: [],
  read: [],
  refreshing: false,
  adding: false,
  received: !inTauri,
  filter: null,
}));

function apply(snapshot: RSSSnapshot) {
  const filter = useRSS.getState().filter;
  useRSS.setState({
    ...snapshot,
    received: true,
    // A removed feed's filter goes with it.
    filter: filter && snapshot.feeds.some((f) => f.id === filter) ? filter : null,
  });
}

let subscribed: Promise<void> | null = null;
export function subscribeRSS(): Promise<void> {
  subscribed ??= (async () => {
    await bridge.rss.onSnapshot(apply);
    const snapshot = await bridge.rss.snapshot();
    if (snapshot) apply(snapshot);
  })();
  return subscribed;
}

export function rssEnabled(): boolean {
  const island = useIsland.getState();
  return island.settings.enabled && modulesOf(island).includes("rss");
}

let sent: string | null = null;
/** Tells Rust whether the section is on and how often to look. */
export function syncActive() {
  const active = rssEnabled();
  const stored = useIsland.getState().settings.rssInterval;
  const minutes = [15, 30, 60].includes(stored) ? stored : 30;
  const key = `${active}:${minutes}`;
  if (key === sent) return;
  sent = key;
  void bridge.rss.setActive(active, minutes);
}

/** A local copy follows at once; Rust's snapshot confirms it. */
export function setRead(ids: string[], read: boolean) {
  const current = new Set(useRSS.getState().read);
  for (const id of ids) {
    if (read) current.add(id);
    else current.delete(id);
  }
  useRSS.setState({ read: [...current] });
  void bridge.rss.setRead(ids, read);
}

export function openItem(item: RSSItem) {
  setRead([item.id], true);
  if (inTauri) void openUrl(item.link);
  else window.open(item.link, "_blank", "noopener");
}

export function copyLink(item: RSSItem) {
  if (inTauri) void bridge.clipboard.copyText(item.link);
  else void navigator.clipboard?.writeText(item.link);
}
