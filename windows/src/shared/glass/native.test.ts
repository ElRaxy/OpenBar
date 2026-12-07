// SPDX-License-Identifier: GPL-3.0-or-later
import { describe, expect, it } from "vitest";
import { circlePath, roundedRectPath } from "./native";

/** The commands glass.rs reads: absolute M, L, C and Z, nothing else. */
const COMMANDS = /^[MLCZ\d\s.e-]+$/;

const points = (d: string) =>
  [...d.matchAll(/(-?\d*\.?\d+(?:e-?\d+)?) (-?\d*\.?\d+(?:e-?\d+)?)/g)].map((m) => [Number(m[1]), Number(m[2])]);

describe("glass outlines", () => {
  it("draws a circle inside its box, starting and ending at the top", () => {
    const d = circlePath(44);
    expect(d).toMatch(COMMANDS);
    const p = points(d);
    expect(p[0]).toEqual([22, 0]);
    expect(p.at(-1)).toEqual([22, 0]);
    for (const [x, y] of p) {
      expect(x).toBeGreaterThanOrEqual(0);
      expect(x).toBeLessThanOrEqual(44);
      expect(y).toBeGreaterThanOrEqual(0);
      expect(y).toBeLessThanOrEqual(44);
    }
  });

  it("rounds a rectangle's corners, never past half its side", () => {
    const d = roundedRectPath(100, 30, 24);
    expect(d).toMatch(COMMANDS);
    expect(points(d)[0]).toEqual([15, 0]);
    expect(d).toContain("L85 0");
    expect(roundedRectPath(100, 30, 0)).toContain("M0 0 L100 0");
  });
});
