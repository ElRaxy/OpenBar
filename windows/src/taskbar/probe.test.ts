// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors
import { describe, expect, it } from "vitest";
import { placeWidget, TASKBAR_OFFSET_MAX, unsupportedLayout } from "./probe";

// Windows 11 at 200 %: Widgets, then Start … apps, then the tray (physical px).
const layout = {
  ...unsupportedLayout,
  supported: true,
  leftStart: 324,
  leftEnd: 1291,
  rightStart: 2549,
  rightEnd: 3363,
};

describe("placeWidget", () => {
  it("puts each of the four positions against its anchor", () => {
    expect(placeWidget(layout, 2, "left", "apps", 0, 100).left).toBe(645.5 - 100 - 6);
    expect(placeWidget(layout, 2, "left", "edge", 0, 100).left).toBe(162 + 6);
    expect(placeWidget(layout, 2, "right", "apps", 0, 100).left).toBe(1274.5 + 6);
    expect(placeWidget(layout, 2, "right", "edge", 0, 100).left).toBe(1681.5 - 100 - 6);
  });

  it("shifts away from the anchor and stays inside the free space", () => {
    expect(placeWidget(layout, 2, "left", "apps", 50, 100).left).toBe(645.5 - 100 - 6 - 50);
    expect(placeWidget(layout, 2, "right", "edge", 50, 100).left).toBe(1681.5 - 100 - 6 - 50);
    expect(placeWidget(layout, 2, "left", "edge", TASKBAR_OFFSET_MAX, 50).left).toBe(162 + 6 + TASKBAR_OFFSET_MAX);
    expect(placeWidget(layout, 2, "left", "edge", 10_000, 400).left).toBe(645.5 - 400 - 6);
    expect(placeWidget(layout, 2, "left", "apps", Number.NaN, 100).left).toBe(645.5 - 100 - 6);
    expect(placeWidget(layout, 2, "left", "apps", -40, 100).left).toBe(645.5 - 100 - 6);
  });

  it("uses the right side while the app buttons are aligned left", () => {
    const placed = placeWidget({ ...layout, leftAligned: true }, 2, "left", "edge", 0, 100);
    expect(placed.side).toBe("right");
    expect(placed.left).toBe(1681.5 - 100 - 6);
  });
});
