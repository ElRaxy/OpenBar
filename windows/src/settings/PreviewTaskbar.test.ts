// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
import { describe, expect, it } from "vitest";
import { previewBars } from "./PreviewTaskbar";

const screen = { width: 1920, height: 1080 };

describe("previewBars", () => {
  it("draws nothing when the work area is the whole screen", () => {
    expect(previewBars(screen, { left: 0, top: 0, right: 1920, bottom: 1080 })).toEqual([]);
  });

  it("draws the Windows taskbar below the work area", () => {
    expect(previewBars(screen, { left: 0, top: 0, right: 1920, bottom: 1032 })).toEqual([
      { edge: "bottom", x: 0, y: 1032, width: 1920, height: 48 },
    ]);
  });

  it("draws a top bar and a side dock between them", () => {
    expect(previewBars(screen, { left: 64, top: 32, right: 1920, bottom: 1080 })).toEqual([
      { edge: "top", x: 0, y: 0, width: 1920, height: 32 },
      { edge: "left", x: 0, y: 32, width: 64, height: 1048 },
    ]);
  });

  it("draws a taskbar on the right", () => {
    expect(previewBars(screen, { left: 0, top: 0, right: 1860, bottom: 1080 })).toEqual([
      { edge: "right", x: 1860, y: 0, width: 60, height: 1080 },
    ]);
  });
});
