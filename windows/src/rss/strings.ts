// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// The RSS section's words (NotchRSSStrings.swift), from `windows.rss.*` in
// the overrides, in Windows' sentence case.

import { t, tf } from "../i18n";
import type { RSSAddProblem, RSSProblem } from "./types";

export const S = {
  get title() {
    return t("windows.rss.title");
  },
  get description() {
    return t("windows.rss.description");
  },
  get summary() {
    return t("windows.rss.summary");
  },
  get noFeeds() {
    return t("windows.rss.noFeeds");
  },
  get noFeedsHint() {
    return t("windows.rss.noFeedsHint");
  },
  get addFeeds() {
    return t("windows.rss.addFeeds");
  },
  get loading() {
    return t("windows.rss.loading");
  },
  get noPosts() {
    return t("windows.rss.noPosts");
  },
  get allFeeds() {
    return t("windows.rss.allFeeds");
  },
  get markAllRead() {
    return t("windows.rss.markAllRead");
  },
  get markRead() {
    return t("windows.rss.markRead");
  },
  get markUnread() {
    return t("windows.rss.markUnread");
  },
  get openPost() {
    return t("windows.rss.openPost");
  },
  get copyLink() {
    return t("windows.rss.copyLink");
  },
  get refresh() {
    return t("windows.rss.refresh");
  },
  get feeds() {
    return t("windows.rss.feeds");
  },
  get feedsHint() {
    return t("windows.rss.feedsHint");
  },
  get addPlaceholder() {
    return t("windows.rss.addPlaceholder");
  },
  get add() {
    return t("windows.rss.add");
  },
  get adding() {
    return t("windows.rss.adding");
  },
  get remove() {
    return t("windows.rss.remove");
  },
  get namePlaceholder() {
    return t("windows.rss.namePlaceholder");
  },
  get moveUp() {
    return t("windows.rss.moveUp");
  },
  get moveDown() {
    return t("windows.rss.moveDown");
  },
  get refreshEvery() {
    return t("windows.rss.refreshEvery");
  },
  get every15() {
    return t("windows.rss.every15");
  },
  get every30() {
    return t("windows.rss.every30");
  },
  get every60() {
    return t("windows.rss.every60");
  },
  get importOPML() {
    return t("windows.rss.importOPML");
  },
  get exportOPML() {
    return t("windows.rss.exportOPML");
  },
  get errorUnreachable() {
    return t("windows.rss.errorUnreachable");
  },
  get errorNotFeed() {
    return t("windows.rss.errorNotFeed");
  },
  get errorDuplicate() {
    return t("windows.rss.errorDuplicate");
  },
  get errorAddress() {
    return t("windows.rss.errorAddress");
  },
  get errorOPML() {
    return t("windows.rss.errorOPML");
  },
  get unread() {
    return t("windows.rss.unread");
  },
  imported: (count: number) => tf("windows.rss.importedFormat", count),
  status: (code: number) => tf("windows.rss.errorStatusFormat", code),
};

export function problemText(problem: RSSProblem): string {
  switch (problem.kind) {
    case "unreachable":
      return S.errorUnreachable;
    case "status":
      return S.status(problem.code);
    case "notFeed":
      return S.errorNotFeed;
  }
}

export function addProblemText(problem: RSSAddProblem): string {
  switch (problem.kind) {
    case "address":
      return S.errorAddress;
    case "duplicate":
      return S.errorDuplicate;
    case "opml":
      return S.errorOPML;
    case "fetch":
      return problemText(problem.problem);
  }
}
