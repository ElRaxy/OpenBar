// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Openbar

// Where the companion fits in the island: how large it can stand, and where
// across, so that nothing it draws (its figure in any pose, what it holds,
// its sign, its sways) comes near the island's outline, its camera or the
// screen's edge. Plain arithmetic on the island's shape, given as numbers, so
// the island's geometry can ask it how wide a wing to open.

import {
  acrossRange,
  boxMiddleFor,
  cellsDownFrom,
  companionReach,
  FIGURE_ROWS,
  FIGURE_TOP_ROW,
  FRAME_CELLS,
  MAX_FIGURE_HEIGHT,
  type RoomAt,
} from "./pixel";

/** Room it keeps from the island's outline and from the camera. */
export const OUTLINE_CLEAR = 2;
/** Room it keeps from the screen's edge, where the island's black goes on to the bezel. */
export const EDGE_CLEAR = 1;

export interface CompanionPlace {
  /** Pixels a cell of it takes; its box is 18 cells. */
  cell: number;
  /** Its box, `18 · cell`. */
  size: number;
  /** Its box's middle, across and down. */
  x: number;
  y: number;
  /** Room above its figure, for hops and stretches, before it would come near the top. */
  headroom: number;
  /** Which side of its head a sign shows on; 0 where there is no room for one. */
  signSide: -1 | 0 | 1;
}

/**
 * The largest it can stand in `band` (the rows it may draw in, top and
 * bottom), at whole device pixels a cell where it can, with every row inside
 * `room`, its sign toward `signSide` if that fits too. Its figure's middle
 * goes to `center` across when given, else to the middle of its room; it
 * moves aside only as far as its sign needs. Null when it does not fit.
 */
export function placeCompanion(input: {
  band: readonly [number, number];
  room: RoomAt;
  devicePixelRatio: number;
  signSide: -1 | 1;
  center?: number;
  /** Signs only where it rests; elsewhere it reacts without one. */
  signs?: boolean;
  /** The tallest it may stand, in pixels. */
  tallest?: number;
}): CompanionPlace | null {
  // The band on whole device pixels, so a figure of whole-pixel cells lands on
  // them as placed. Put on the screen's pixels, it may still move half a
  // device pixel: across, as the island is centred on the screen, and down
  // too when its cells are a fraction of a device pixel.
  const ratio = input.devicePixelRatio > 0 ? input.devicePixelRatio : 1;
  const slack = 0.5 / ratio;
  const top = Math.ceil(input.band[0] * ratio - 1e-6) / ratio;
  const bottom = Math.floor(input.band[1] * ratio + 1e-6) / ratio;
  const height = bottom - top;
  if (!(height > 0)) return null;
  const room: RoomAt = (from, to) => {
    const [left, right] = input.room(from, to);
    return [left + slack, right - slack];
  };
  const most = Math.min(height, input.tallest ?? MAX_FIGURE_HEIGHT) / FIGURE_ROWS;
  for (const candidate of cellsDownFrom(most, ratio)) {
    const whole = Math.abs(candidate * ratio - Math.round(candidate * ratio)) < 1e-6;
    const cell = whole ? candidate : Math.min(candidate, (height - 2 * slack) / FIGURE_ROWS);
    if (!(cell > 0) || cell * FIGURE_ROWS > height + 1e-6) continue;
    // Its figure in the middle of the band, its top on a device pixel when its cells are whole ones.
    const spare = height - FIGURE_ROWS * cell;
    const above = whole ? Math.floor((spare / 2) * ratio + 1e-6) / ratio : spare / 2;
    const y = top + above - (FIGURE_TOP_ROW - FRAME_CELLS - 9) * cell;
    const headroom = Math.max(0, whole ? above : above - slack);
    const alone = acrossRange(companionReach(0), cell, y, room);
    if (!alone) continue;
    const sides: (-1 | 0 | 1)[] = input.signs === false ? [0] : [input.signSide, 0];
    for (const signSide of sides) {
      const range = signSide === 0 ? alone : acrossRange(companionReach(signSide), cell, y, room);
      if (!range) continue;
      const wanted = input.center !== undefined ? boxMiddleFor(input.center, cell) : (alone[0] + alone[1]) / 2;
      const x = Math.min(range[1], Math.max(range[0], wanted));
      return { cell, size: cell * 18, x, y, headroom, signSide };
    }
  }
  return null;
}

/** A notch's black, hanging from the top: its ears `s` in from each end below `rise`, its bottom corners `b` round. */
export interface HangingOutline {
  width: number;
  height: number;
  s: number;
  rise: number;
  b: number;
}

/** How far in from an end the hanging notch's black starts, at the worst point between `top` and `bottom`. */
export function hangingInset(outline: HangingOutline, top: number, bottom: number): number {
  const { height: h, s, b } = outline;
  const y = Math.min(h, Math.max(top, bottom));
  if (b <= 0 || y <= h - b) return s;
  const into = y - (h - b);
  return s + b - Math.sqrt(Math.max(0, b * b - into * into));
}

/**
 * How far in from an end everything between `top` and `bottom` must stay to
 * be `clear` from the outline in every direction, not only straight across:
 * beside a rounded corner the outline is nearer on a slant. `inset(y)` is
 * where the black starts at height `y`, for heights within `heights`.
 */
export function clearInset(
  top: number,
  bottom: number,
  clear: number,
  heights: readonly [number, number],
  inset: (y: number) => number,
): number {
  const within = (y: number) => Math.min(heights[1], Math.max(heights[0], y));
  const upper = Math.min(top, bottom);
  const lower = Math.max(top, bottom);
  let most = Math.max(inset(within(upper)), inset(within(lower))) + clear;
  const steps = 16;
  for (let step = 1; step <= steps; step++) {
    const away = (clear * step) / steps;
    const across = Math.sqrt(Math.max(0, clear * clear - away * away));
    for (const y of [upper - away, lower + away]) {
      if (y >= heights[0] && y <= heights[1]) most = Math.max(most, inset(y) + across);
    }
  }
  return most;
}

/** The room in the wing on `side` of a hanging notch whose camera is `camera` wide in its middle. */
export function wingRoom(outline: HangingOutline, camera: number, side: "left" | "right"): RoomAt {
  const wing = (outline.width - camera) / 2;
  const inset = (top: number, bottom: number) =>
    clearInset(top, bottom, OUTLINE_CLEAR, [0, outline.height], (y) => hangingInset(outline, y, y));
  return side === "left"
    ? (top, bottom) => [inset(top, bottom), wing - OUTLINE_CLEAR]
    : (top, bottom) => [wing + camera + OUTLINE_CLEAR, outline.width - inset(top, bottom)];
}

/** The rows a hanging notch `height` tall leaves it: clear of the screen's edge above and its outline below. */
export const hangingBand = (height: number): [number, number] => [EDGE_CLEAR, height - OUTLINE_CLEAR];

/** A capsule's body, and how round its corners are. */
export interface CapsuleOutline {
  x: number;
  y: number;
  width: number;
  height: number;
  radius: number;
}

/** How far in from an end a capsule's black starts between `top` and `bottom`, past its rounded corners. */
export function capsuleInset(capsule: CapsuleOutline, top: number, bottom: number): number {
  const r = Math.max(0, Math.min(capsule.radius, capsule.height / 2, capsule.width / 2));
  const upper = capsule.y + r - Math.max(capsule.y, top);
  const lower = Math.min(capsule.y + capsule.height, bottom) - (capsule.y + capsule.height - r);
  const into = Math.max(upper, lower, 0);
  if (r <= 0 || into <= 0) return capsule.x;
  return capsule.x + r - Math.sqrt(Math.max(0, r * r - Math.min(r, into) * Math.min(r, into)));
}

/** The room across a capsule's body, kept clear of its rounded ends. */
export const capsuleRoom =
  (capsule: CapsuleOutline): RoomAt =>
  (top, bottom) => {
    const inset = clearInset(
      top,
      bottom,
      OUTLINE_CLEAR,
      [capsule.y, capsule.y + capsule.height],
      (y) => capsuleInset(capsule, y, y) - capsule.x,
    );
    return [capsule.x + inset, capsule.x + capsule.width - inset];
  };

/** The rows a capsule's body leaves it. */
export const capsuleBand = (capsule: CapsuleOutline): [number, number] => [
  capsule.y + OUTLINE_CLEAR,
  capsule.y + capsule.height - OUTLINE_CLEAR,
];
