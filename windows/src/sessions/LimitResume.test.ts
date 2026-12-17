// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// Continue after the limit resets (#511): what the card says, and the setting.

import { describe, expect, it } from "vitest";
import { resolve } from "../shared/prefs";
import { countdown, minutesLeft, resumeNote } from "./LimitResume";
import type { AutoContinue } from "./types";

const NOW = 1_792_600_000;
const scheduled: AutoContinue = { state: "scheduled", resetsAt: NOW + 240, dueAt: NOW + 300, on: true };

describe("continue after the limit", () => {
  it("counts down as a clock", () => {
    expect(countdown(65)).toBe("1:05");
    expect(countdown(3_729)).toBe("1:02:09");
    expect(countdown(-4)).toBe("0:00");
    expect(countdown(0.2)).toBe("0:01");
  });

  it("says the time left in minutes on the card, never a clock", () => {
    expect(minutesLeft(960, "en-US")).toBe("16 min");
    expect(minutesLeft(959.2, "en-US")).toBe("16 min");
    expect(minutesLeft(10, "en-US")).toBe("1 min");
    expect(minutesLeft(-5, "en-US")).toBe("1 min");
    expect(minutesLeft(3_900, "en-US")).toBe("1 hr, 5 min");
    expect(minutesLeft(3_600, "en-US")).toBe("1 hr");
    expect(minutesLeft(960, "es")).toBe("16 min");
    expect(minutesLeft(960, "en-US")).not.toContain(":");
  });

  it("says what is coming or what happened", () => {
    expect(resumeNote(scheduled, NOW, "en-US")).toBe("Continues in 5 min");
    expect(resumeNote({ ...scheduled, on: false }, NOW, "en-US")).toBeNull();
    expect(resumeNote({ ...scheduled, state: "sending" }, NOW, "en-US")).toBe("Continuing…");
    const sent = { ...scheduled, state: "continued", sentAt: NOW } as const;
    expect(resumeNote(sent, NOW, "en-US")).toMatch(/^Continued at /);
    expect(resumeNote({ ...sent, late: true }, NOW, "en-US")).toMatch(/asleep/);
    expect(resumeNote({ ...scheduled, state: "gaveUp" }, NOW, "en-US")).toMatch(/stopped trying/);
    expect(resumeNote({ ...scheduled, state: "failed", reason: "unreachable" }, NOW, "en-US")).toMatch(/couldn/);
  });

  it("is off until chosen, and keeps only known modes", () => {
    expect(resolve(null).sessions.continueAfterLimit).toBe("off");
    expect(resolve(null).sessions.continueAfterLimitText).toBe("continue");
    expect(resolve(null).sessions.phoneEvents).toContain("continued");
    const stored = (mode: unknown) =>
      resolve({ sessions: { continueAfterLimit: mode } } as unknown as Parameters<typeof resolve>[0]).sessions
        .continueAfterLimit;
    expect(stored("always")).toBe("always");
    expect(stored("ask")).toBe("ask");
    expect(stored("sometimes")).toBe("off");
  });
});
