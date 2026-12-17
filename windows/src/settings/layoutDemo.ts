// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// The demo on Settings › Layout: a hand takes the island once around the
// screen, stopping on every edge, so a person sees it can sit on any of them.
// It plays by itself the first time the page opens and again on request.

import type { IslandEdge, IslandPosition } from "../island/placement";

/**
 * A place on the screen's edges as one number, clockwise: 0–1 the top (left
 * to right), 1–2 the right side (top to bottom), 2–3 the bottom (right to
 * left) and 3–4 the left side (bottom to top). Saved positions run along each
 * edge's travel, so a perimeter point is a saved position too.
 */
export function perimeterOf(position: IslandPosition, edge: IslandEdge): number {
  switch (edge) {
    case "top":
      return position.x;
    case "right":
      return 1 + position.y;
    case "bottom":
      return 3 - position.x;
    case "left":
      return (4 - position.y) % 4;
  }
}

const wrap = (p: number) => ((p % 4) + 4) % 4;

/** The edge a perimeter point lies on. */
export function edgeAt(p: number): IslandEdge {
  const f = wrap(p);
  return f < 1 ? "top" : f < 2 ? "right" : f < 3 ? "bottom" : "left";
}

/** The saved position at a perimeter point. */
export function pointAt(p: number): IslandPosition {
  const f = wrap(p);
  if (f < 1) return { x: f, y: 0 };
  if (f < 2) return { x: 1, y: f - 1 };
  if (f < 3) return { x: 3 - f, y: 1 };
  return { x: 0, y: 4 - f };
}

export interface DemoFrame {
  /** Where the island is, as a perimeter point. */
  p: number;
  /** The hand holds the island. */
  grabbing: boolean;
  /** How visible the hand is, 0 to 1. */
  hand: number;
  /** How far the hand still is from the island, 1 at the start, 0 on it. */
  reach: number;
  /** The edges the island can go to are lit. */
  edges: boolean;
  done: boolean;
}

const ease = (t: number) => (t < 0.5 ? 4 * t * t * t : 1 - (-2 * t + 2) ** 3 / 2);

interface Step {
  at: number;
  until: number;
  from: number;
  to: number;
}

/** The hand comes in, takes hold, then the island moves. */
const APPROACH = 700;
const PRESS = 250;
/** A short stop in the middle of each edge it visits. */
const HOLD = 320;
const RELEASE = 300;
const LEAVE = 450;
const legDuration = (distance: number) => 650 + 550 * distance;

/** The island's stops: the middle of each of the next three edges, then home again. */
export function demoStops(home: number): number[] {
  const first = Math.floor(wrap(home)) + 1.5;
  return [first, first + 1, first + 2, wrap(home) + 4];
}

function steps(home: number): { moves: Step[]; end: number } {
  const moves: Step[] = [];
  let at = APPROACH + PRESS;
  let from = wrap(home);
  for (const [index, to] of demoStops(home).entries()) {
    const until = at + legDuration(Math.abs(to - from));
    moves.push({ at, until, from, to });
    at = until + (index < 3 ? HOLD : 0);
    from = to;
  }
  return { moves, end: at };
}

/** How long the demo lasts from `home`, in milliseconds. */
export function demoDuration(home: number): number {
  return steps(home).end + RELEASE + LEAVE;
}

/** What the demo shows `elapsed` milliseconds after it starts from `home`. */
export function demoFrame(home: number, elapsed: number): DemoFrame {
  const { moves, end } = steps(home);
  const t = Math.max(0, elapsed);
  let p = wrap(home);
  for (const move of moves) {
    if (t >= move.until) p = move.to;
    else if (t > move.at) {
      p = move.from + (move.to - move.from) * ease((t - move.at) / (move.until - move.at));
      break;
    } else break;
  }
  const released = end + RELEASE;
  const hand = t < APPROACH ? t / APPROACH : t < released ? 1 : Math.max(0, 1 - (t - released) / LEAVE);
  return {
    p: wrap(p),
    grabbing: t >= APPROACH + PRESS / 2 && t < end + RELEASE / 2,
    hand,
    reach: t < APPROACH ? 1 - ease(t / APPROACH) : 0,
    edges: t >= APPROACH && t < released,
    done: t >= released + LEAVE,
  };
}

const SEEN = "openbar.layout.dragDemo.v1";

/** The demo plays by itself only until a person has seen it once. */
export function demoSeen(storage: Pick<Storage, "getItem"> | undefined = globalThis.localStorage): boolean {
  try {
    return storage?.getItem(SEEN) === "seen";
  } catch {
    // Web storage can be off; then the demo is not forced on every visit.
    return true;
  }
}

export function markDemoSeen(storage: Pick<Storage, "setItem"> | undefined = globalThis.localStorage) {
  try {
    storage?.setItem(SEEN, "seen");
  } catch {
    /* Without web storage the demo simply shows again next time. */
  }
}
