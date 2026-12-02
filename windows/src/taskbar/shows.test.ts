// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors
import { describe, expect, it } from "vitest";
import { taskbarShows } from "./shows";

const idle = {
  waiting: 0,
  working: 0,
  picked: null,
  agents: false,
  music: null,
  timer: false,
  batteryLow: false,
} as const;

describe("taskbarShows", () => {
  it("shows the activity chosen in the panel", () => {
    expect(taskbarShows({ ...idle, working: 1, music: "playing", picked: "music" })).toEqual({ kind: "music" });
    expect(taskbarShows({ ...idle, working: 1, music: "paused", picked: "music" })).toEqual({ kind: "music" });
    expect(taskbarShows({ ...idle, working: 1, music: "playing", picked: "sessions" })).toEqual({ kind: "sessions" });
    expect(taskbarShows({ ...idle, picked: "downloads" })).toEqual({ kind: "activity", id: "downloads" });
  });

  it("keeps a permission ask in front of the chosen activity", () => {
    expect(taskbarShows({ ...idle, waiting: 1, music: "playing", picked: "music" })).toEqual({ kind: "waiting" });
  });

  it("shows a finished turn briefly, behind a waiting ask", () => {
    expect(taskbarShows({ ...idle, finished: true, music: "playing", picked: "music" })).toEqual({ kind: "done" });
    expect(taskbarShows({ ...idle, finished: true, waiting: 1 })).toEqual({ kind: "waiting" });
  });

  it("falls back to the busiest activity when nothing is chosen", () => {
    expect(taskbarShows({ ...idle, working: 2, music: "playing" })).toEqual({ kind: "sessions" });
    expect(taskbarShows({ ...idle, music: "playing" })).toEqual({ kind: "music" });
    expect(taskbarShows({ ...idle, music: "paused" })).toEqual({ kind: "brand" });
    expect(taskbarShows({ ...idle, picked: "music" })).toEqual({ kind: "brand" });
    expect(taskbarShows({ ...idle, batteryLow: true })).toEqual({ kind: "battery" });
  });
});
