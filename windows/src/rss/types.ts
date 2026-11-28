// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// What rss/mod.rs sends (NotchRSSSupport.swift's feeds and posts, #339).

export type RSSProblem = { kind: "unreachable" } | { kind: "status"; code: number } | { kind: "notFeed" };

export interface RSSFeed {
  id: string;
  url: string;
  /** The person's own name; empty keeps the feed's title. */
  name: string;
  title: string;
  site?: string;
  icon?: string;
  problem?: RSSProblem;
  /** Milliseconds since 1970. */
  checked?: number;
}

export interface RSSItem {
  id: string;
  feed: string;
  title: string;
  link: string;
  /** Milliseconds since 1970. */
  date: number;
  image?: string;
}

export interface RSSSnapshot {
  feeds: RSSFeed[];
  items: RSSItem[];
  read: string[];
  refreshing: boolean;
  adding: boolean;
}

export type RSSAddProblem =
  { kind: "address" } | { kind: "duplicate" } | { kind: "opml" } | { kind: "fetch"; problem: RSSProblem };

export type RSSInterval = 15 | 30 | 60;
