// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// The island's style (Classic or Glass) is one switch for the whole island:
// the document carries it, and shared/island-style.css dresses every card,
// tile and round button from it, so no section keeps the other style.

import { useLayoutEffect } from "react";
import type { IslandSettings } from "./settings";
import { useIsland } from "./store";

export type IslandStyle = IslandSettings["sectionTileStyle"];

/** Puts the chosen style on the document's root element. */
export function applyIslandStyle(style: IslandStyle, root: HTMLElement = document.documentElement) {
  root.dataset.islandStyle = style;
}

/** Keeps the document's style in step with the island settings. */
export function useIslandStyle() {
  const style = useIsland((s) => s.settings.sectionTileStyle);
  useLayoutEffect(() => applyIslandStyle(style), [style]);
}
