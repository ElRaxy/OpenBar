// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors
import { describe, expect, it } from "vitest";
import { demoDuration, demoFrame, demoSeen, demoStops, edgeAt, markDemoSeen, perimeterOf, pointAt } from "./layoutDemo";

describe("the screen's edges as one line", () => {
  it("goes clockwise from the top left and back", () => {
    expect(pointAt(0.25)).toEqual({ x: 0.25, y: 0 });
    expect(pointAt(1.25)).toEqual({ x: 1, y: 0.25 });
    expect(pointAt(2.25)).toEqual({ x: 0.75, y: 1 });
    expect(pointAt(3.25)).toEqual({ x: 0, y: 0.75 });
    expect(pointAt(4.25)).toEqual(pointAt(0.25));
    expect(pointAt(-0.75)).toEqual(pointAt(3.25));
  });

  it("finds a saved position on it again", () => {
    for (const [position, edge] of [
      [{ x: 0.3, y: 0 }, "top"],
      [{ x: 1, y: 0.6 }, "right"],
      [{ x: 0.2, y: 1 }, "bottom"],
      [{ x: 0, y: 0.4 }, "left"],
    ] as const) {
      const p = perimeterOf(position, edge);
      expect(pointAt(p).x).toBeCloseTo(position.x);
      expect(pointAt(p).y).toBeCloseTo(position.y);
      expect(edgeAt(p)).toBe(edge);
    }
    // The left edge's top end is the start of the line, not past its end.
    expect(perimeterOf({ x: 0, y: 0 }, "left")).toBe(0);
  });
});

describe("the demo", () => {
  it("stops on the middle of every other edge and ends where it started", () => {
    expect(demoStops(0.5)).toEqual([1.5, 2.5, 3.5, 4.5]);
    expect(demoStops(2.9)).toEqual([3.5, 4.5, 5.5, 6.9]);
  });

  it("takes the island to all four edges and back", () => {
    for (const home of [0.5, 0.1, 1.5, 2.8, 3.6]) {
      const seen = new Set<string>();
      const duration = demoDuration(home);
      for (let t = 0; t <= duration; t += 40) seen.add(edgeAt(demoFrame(home, t).p));
      expect([...seen].sort()).toEqual(["bottom", "left", "right", "top"]);
      const end = demoFrame(home, duration + 1);
      expect(end.done).toBe(true);
      expect(end.p).toBeCloseTo(home);
      expect(end.hand).toBe(0);
    }
  });

  it("brings the hand in before it moves anything, and lets go before it leaves", () => {
    const start = demoFrame(0.5, 0);
    expect(start).toMatchObject({ p: 0.5, grabbing: false, hand: 0, reach: 1, edges: false, done: false });
    const arriving = demoFrame(0.5, 400);
    expect(arriving.p).toBe(0.5);
    expect(arriving.hand).toBeGreaterThan(0);
    expect(arriving.reach).toBeLessThan(1);
    const holding = demoFrame(0.5, 1500);
    expect(holding.grabbing).toBe(true);
    expect(holding.edges).toBe(true);
    expect(holding.reach).toBe(0);
    const leaving = demoFrame(0.5, demoDuration(0.5) - 200);
    expect(leaving.grabbing).toBe(false);
    expect(leaving.hand).toBeGreaterThan(0);
    expect(leaving.hand).toBeLessThan(1);
  });

  it("never runs backwards in time", () => {
    expect(demoFrame(0.5, -500)).toEqual(demoFrame(0.5, 0));
  });
});

describe("whether the demo was seen", () => {
  it("plays until it has been seen once", () => {
    const saved = new Map<string, string>();
    const storage = {
      getItem: (k: string) => saved.get(k) ?? null,
      setItem: (k: string, v: string) => void saved.set(k, v),
    };
    expect(demoSeen(storage)).toBe(false);
    markDemoSeen(storage);
    expect(demoSeen(storage)).toBe(true);
  });

  it("does not force itself on every visit when storage is off", () => {
    const broken = {
      getItem: () => {
        throw new Error("denied");
      },
      setItem: () => {
        throw new Error("denied");
      },
    };
    expect(demoSeen(broken)).toBe(true);
    expect(() => markDemoSeen(broken)).not.toThrow();
  });
});
