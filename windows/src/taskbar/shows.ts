// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors
import type { ActivityId } from "../island/store";

export type TaskbarShows =
  | { kind: "waiting" }
  | { kind: "sessions" }
  | { kind: "done" }
  | { kind: "agents" }
  | { kind: "music" }
  | { kind: "timer" }
  | { kind: "battery" }
  | { kind: "activity"; id: ActivityId }
  | { kind: "brand" };

/**
 * What the taskbar widget shows. A session asking for permission always
 * comes first; next the activity chosen in the panel, as the island's strip
 * shows the chosen activity; otherwise the busiest thing going on.
 */
export function taskbarShows(input: {
  waiting: number;
  working: number;
  /** A session's turn just finished (its notice is still up). */
  finished?: boolean;
  picked: ActivityId | null;
  agents: boolean;
  music: "playing" | "paused" | null;
  timer: boolean;
  batteryLow: boolean;
}): TaskbarShows {
  if (input.waiting) return { kind: "waiting" };
  // A finished turn is news: it shows briefly over the chosen activity.
  if (input.finished) return { kind: "done" };
  switch (input.picked) {
    case null:
      break;
    case "sessions":
      return { kind: "sessions" };
    case "agents":
      return { kind: "agents" };
    case "music":
      if (input.music) return { kind: "music" };
      break;
    case "timer":
      return { kind: "timer" };
    default:
      return { kind: "activity", id: input.picked };
  }
  if (input.working) return { kind: "sessions" };
  if (input.agents) return { kind: "agents" };
  if (input.music === "playing") return { kind: "music" };
  if (input.timer) return { kind: "timer" };
  if (input.batteryLow) return { kind: "battery" };
  return { kind: "brand" };
}
