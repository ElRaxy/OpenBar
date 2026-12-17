// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors
import { describe, expect, it } from "vitest";
import { positionUnder } from "./PositionPreview";

const screen = { width: 1920, height: 1080 };
// A 48 px taskbar at the bottom.
const usable = { left: 0, top: 0, right: 1920, bottom: 1032 };
const sizeOn = (edge: string) =>
  edge === "left" || edge === "right" ? { width: 32, height: 200 } : { width: 200, height: 32 };

describe("a click on the preview's screen", () => {
  it("puts the island's middle under the pointer, on the nearest edge", () => {
    const top = positionUnder({ x: 600, y: 20 }, screen, usable, sizeOn);
    expect(top.y).toBe(0);
    // Its middle at 600 px: (600 - 100) / (1920 - 200).
    expect(top.x).toBeCloseTo(500 / 1720);
    const right = positionUnder({ x: 1900, y: 516 }, screen, usable, sizeOn);
    expect(right).toEqual({ x: 1, y: expect.closeTo(0.5, 5) });
    const bottom = positionUnder({ x: 960, y: 1020 }, screen, usable, sizeOn);
    expect(bottom).toEqual({ x: expect.closeTo(0.5, 5), y: 1 });
    const left = positionUnder({ x: 10, y: 300 }, screen, usable, sizeOn);
    expect(left.x).toBe(0);
    expect(left.y).toBeCloseTo((300 - 100) / (1032 - 200));
  });

  it("keeps it on the screen near a corner or past the work area", () => {
    const corner = positionUnder({ x: 2, y: 2 }, screen, usable, sizeOn);
    expect(corner.x === 0 || corner.y === 0).toBe(true);
    expect(corner.x).toBeGreaterThanOrEqual(0);
    expect(corner.y).toBeGreaterThanOrEqual(0);
    // On the taskbar itself: the bottom edge of the work area, never under the taskbar.
    const onTaskbar = positionUnder({ x: 960, y: 1070 }, screen, usable, sizeOn);
    expect(onTaskbar).toEqual({ x: expect.closeTo(0.5, 5), y: 1 });
  });
});
