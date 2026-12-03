// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// Whether the island may open by itself for the sessions: a session that
// needs the person, a reminder and the away card all follow one switch, so
// Click to open can mean a click alone (#382). The taskbar widget has its own.

import { useIsland } from "../island/store";
import { useSessions } from "./store";

export function opensBySelf(): boolean {
  const island = useIsland.getState();
  return island.settings.shellMode === "taskbar"
    ? island.settings.taskbarOpenOnSessionAsk
    : useSessions.getState().prefs.autoExpand;
}
