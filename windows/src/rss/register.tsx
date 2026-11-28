// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// Wires the RSS section into the island (#339): its page and top row, and
// telling rss/mod.rs whenever the section turns on or off or the interval
// changes, so feeds are read only while it is on.

import { useIsland } from "../island/store";
import { pages } from "../island/views/Expanded";
import { RSSLeading, RSSPage, RSSTrailing } from "./RSSPage";
import { subscribeRSS, syncActive } from "./store";
import "./rss.css";

pages.rss = { Page: RSSPage, Leading: RSSLeading, Trailing: RSSTrailing };

useIsland.subscribe((s, prev) => {
  if (s.settings !== prev.settings) syncActive();
});
void subscribeRSS().then(syncActive);
