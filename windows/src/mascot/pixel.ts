// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Openbar

// The companion as pixel art: a little figure in the metal mask from the
// Openbar logo, in a suit, with arms and legs. Everything here is a grid of
// cells drawn as crisp SVG, so it scales to any size without image files.
// The figure stands on a 23-cell grid; the eyes are drawn apart from it, so
// they can blink and change shape, and a sign (a heart, a note, a crossed-out
// microphone...) pops up beside its head for what it reacts to.

import type { MascotEye } from "./model";

/** One cell of the grid, as a share of the companion's size. */
export const PIXEL_UNIT = 1 / 18;
const GRID = 23;

/**
 * Where the grid sits around the companion's box, in shares of its size. The
 * figure is drawn a little taller than its box, centred on it.
 */
export const PIXEL_FRAME = {
  x: 0.5 - (GRID * PIXEL_UNIT) / 2,
  y: 0.5 - 12 * PIXEL_UNIT,
  size: GRID * PIXEL_UNIT,
};

const at = (cell: number, origin: number) => origin + cell * PIXEL_UNIT;

/** The eyes' centres, in shares of its size from the top left corner of its box. */
export const PIXEL_EYES = {
  left: { x: at(8, PIXEL_FRAME.x), y: at(9, PIXEL_FRAME.y) },
  right: { x: at(15, PIXEL_FRAME.x), y: at(9, PIXEL_FRAME.y) },
};

// MARK: Colours

const COLORS: Record<string, string> = {
  W: "#F2F2F4", // the mask
  H: "#FFFFFF", // its light
  L: "#D3D5DD", // its soft shade
  S: "#A9A9B4", // its shade
  M: "#5E6170", // its deep shade, under the brow
  K: "#16161B", // the eye holes
  B: "#6E7383", // the suit
  C: "#8C91A2", // the suit's lit side
  D: "#4B4F5C", // the suit's dark side, the legs
  X: "#2C2E37", // the tie
  T: "#E6E6EA", // the shirt, hands and shoes
  F: "#B9BBC6", // the shoes' shade
  G: "#1A1A20", // its shadow on the ground
};

// MARK: The figure

const HEAD = [
  ".......H.......",
  "......LHL......",
  "....WWLHLWW....",
  "..WWWWLHLWWWW..",
  ".LWWWWLHLWWWWL.",
  "LWSWWWWHWWWWSWL",
  "SKKKMWWHWWMKKKS",
  "SKKKKMWHWMKKKKS",
  "SKKKKKMHMKKKKKS",
  ".LKKKKKWKKKKKL.",
  "..LKKKWHWKKKL..",
  "..SWK.WLW.KWS..",
  "...S..SWS..S...",
  ".......S.......",
];
const TORSO = ["CBBTXTBBD", "CBBBXBBBD", "CBBBXBBBD", "CBBBBBBBD", "DDDDDDDDD"];
const HEAD_X = 4;
const HEAD_Y = 1;
const TORSO_X = 7;
const TORSO_Y = HEAD_Y + 13;

/** What it does with its arms, and what it holds. */
export type PixelPose =
  "rest" | "wave" | "cheer" | "flex" | "mouth" | "laptop" | "hourglass" | "camera" | "mug" | "phones";

export const PIXEL_POSES: readonly PixelPose[] = [
  "rest",
  "wave",
  "cheer",
  "flex",
  "mouth",
  "laptop",
  "hourglass",
  "camera",
  "mug",
  "phones",
];

type Arm = "down" | "up" | "hold" | "front" | "mouth" | "flex";

const ARMS: Record<PixelPose, [Arm, Arm]> = {
  rest: ["down", "down"],
  wave: ["down", "up"],
  cheer: ["up", "up"],
  flex: ["flex", "flex"],
  mouth: ["mouth", "down"],
  laptop: ["front", "front"],
  hourglass: ["down", "hold"],
  camera: ["down", "hold"],
  mug: ["down", "hold"],
  phones: ["down", "down"],
};

/** A small picture: `#` takes `color`, other letters what `palette` gives them, `.` nothing. */
interface Stamp {
  rows: readonly string[];
  color: string;
  palette?: Record<string, string>;
}

const HELD: Partial<Record<PixelPose, { stamp: Stamp; x: number; y: number }>> = {
  hourglass: {
    stamp: { rows: ["###", "#a#", ".a.", "#a#", "###"], color: "#C9A86A", palette: { a: "#F6CC46" } },
    x: 19,
    y: 13,
  },
  camera: {
    stamp: { rows: [".##..", "#####", "#.o.#", "#####"], color: "#C7CAD3", palette: { o: "#7FE7FF" } },
    x: 18,
    y: 13,
  },
  mug: {
    stamp: { rows: [".s.s.", "..s..", "####.", "#..##", "####."], color: "#C98B5A", palette: { s: "#A9A9B4" } },
    x: 18,
    y: 11,
  },
  laptop: {
    stamp: {
      rows: [".#######.", ".#ccccc#.", ".#c.c.c#.", ".#######.", "ggggggggg"],
      color: "#9AA0B0",
      palette: { c: "#7FE7FF", g: "#C7CAD3" },
    },
    x: 7,
    y: 17,
  },
};

type Cells = Map<string, [number, number, string]>;

function put(cells: Cells, x: number, y: number, color: string) {
  if (x < 0 || y < 0 || x >= GRID || y >= GRID) return;
  cells.set(`${x},${y}`, [x, y, color]);
}

function stampAt(cells: Cells, stamp: Stamp, x: number, y: number) {
  stamp.rows.forEach((row, r) =>
    [...row].forEach((ch, c) => {
      if (ch === ".") return;
      const color = ch === "#" ? stamp.color : stamp.palette?.[ch];
      if (color) put(cells, x + c, y + r, color);
    }),
  );
}

function arm(cells: Cells, side: -1 | 1, kind: Arm) {
  const x0 = side < 0 ? TORSO_X - 1 : TORSO_X + 9;
  const y0 = TORSO_Y + 1;
  const s = side;
  const points: [number, number, boolean?][] = {
    down: [
      [0, 0],
      [0, 1],
      [0, 2, true],
    ],
    up: [
      [0, 0],
      [s, -1],
      [s, -2],
      [s, -3, true],
    ],
    hold: [
      [0, 0],
      [s, 0],
      [2 * s, 0, true],
    ],
    front: [
      [0, 0],
      [-s, 1],
      [-2 * s, 2, true],
    ],
    mouth: [
      [0, 0],
      [-s, -1],
      [-2 * s, -2, true],
      [-3 * s, -2, true],
    ],
    flex: [
      [0, 0],
      [s, 0],
      [s, -1],
      [s, -2, true],
    ],
  }[kind] as [number, number, boolean?][];
  for (const [dx, dy, hand] of points) put(cells, x0 + dx, y0 + dy, hand ? COLORS.T! : COLORS.B!);
}

/** The cells of the figure in `pose`, without its eyes. */
export function figureCells(pose: PixelPose): [number, number, string][] {
  const cells: Cells = new Map();
  TORSO.forEach((row, r) => [...row].forEach((ch, c) => put(cells, TORSO_X + c, TORSO_Y + r, COLORS[ch]!)));
  const legTop = TORSO_Y + 5;
  for (let r = 0; r < 2; r++) for (const x of [8, 9, 13, 14]) put(cells, x, legTop + r, COLORS.D!);
  for (const x of [7, 8, 9, 13, 14, 15]) put(cells, x, legTop + 2, x === 9 || x === 15 ? COLORS.F! : COLORS.T!);
  for (let x = 7; x <= 15; x++) put(cells, x, legTop + 3, COLORS.G!);
  const [left, right] = ARMS[pose];
  arm(cells, -1, left);
  arm(cells, 1, right);
  HEAD.forEach((row, r) =>
    [...row].forEach((ch, c) => {
      if (ch !== ".") put(cells, HEAD_X + c, HEAD_Y + r, COLORS[ch]!);
    }),
  );
  if (pose === "phones") {
    const band = "#3A3D48";
    const cup = "#E86068";
    for (let c = 3; c <= 11; c++) put(cells, HEAD_X + c, HEAD_Y - 1, band);
    for (const [x, y] of [
      [2, 0],
      [1, 1],
      [0, 2],
      [-1, 3],
      [-1, 4],
    ] as const) {
      put(cells, HEAD_X + x, HEAD_Y + y, band);
      put(cells, HEAD_X + 14 - x, HEAD_Y + y, band);
    }
    for (let r = 5; r <= 8; r++) for (const x of [-2, -1, 15, 16]) put(cells, HEAD_X + x, HEAD_Y + r, cup);
  }
  const held = HELD[pose];
  if (held) stampAt(cells, held.stamp, held.x, held.y);
  return [...cells.values()];
}

/** Cells as one path per colour, each row's runs joined, offset by `ox`, `oy` and scaled by `unit`. */
function runs(cells: [number, number, string][], unit = 1, ox = 0, oy = 0): Map<string, string> {
  const byColor = new Map<string, Set<string>>();
  for (const [x, y, color] of cells) {
    let set = byColor.get(color);
    if (!set) byColor.set(color, (set = new Set()));
    set.add(`${x},${y}`);
  }
  const paths = new Map<string, string>();
  for (const [color, set] of byColor) {
    const points = [...set].map((key) => key.split(",").map(Number) as [number, number]);
    points.sort((a, b) => a[1] - b[1] || a[0] - b[0]);
    let d = "";
    let start: [number, number] | null = null;
    let length = 0;
    const flush = () => {
      if (!start) return;
      const x = ox + start[0] * unit;
      const y = oy + start[1] * unit;
      d += `M${round(x)} ${round(y)}h${round(length * unit)}v${round(unit)}h${round(-length * unit)}Z`;
    };
    for (const point of points) {
      if (start && point[1] === start[1] && point[0] === start[0] + length) {
        length++;
        continue;
      }
      flush();
      start = point;
      length = 1;
    }
    flush();
    paths.set(color, d);
  }
  return paths;
}

const round = (value: number) => Number(value.toFixed(3));

function svgUrl(width: number, height: number, cells: [number, number, string][]) {
  const body = [...runs(cells)].map(([color, d]) => `<path fill="${color}" d="${d}"/>`).join("");
  const svg =
    `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" ` +
    `viewBox="0 0 ${width} ${height}" shape-rendering="crispEdges">${body}</svg>`;
  return `data:image/svg+xml,${encodeURIComponent(svg)}`;
}

const figures = new Map<PixelPose, string>();

/** The figure in `pose`, as an image filling `PIXEL_FRAME`. */
export function figureUrl(pose: PixelPose): string {
  let url = figures.get(pose);
  if (!url) figures.set(pose, (url = svgUrl(GRID, GRID, figureCells(pose))));
  return url;
}

// MARK: Eyes

export const EYE_COLOR = "#7FE7FF";
export const GLINT_COLOR = "#E8FCFF";

/** Each eye's cells around its centre, for the left eye: the right one is its mirror image. */
const EYE_CELLS: Record<MascotEye, readonly (readonly [number, number])[]> = {
  open: [
    [-1, -1],
    [0, -1],
    [-1, 0],
    [0, 0],
  ],
  wide: [
    [-1, -1],
    [0, -1],
    [-1, 0],
    [0, 0],
    [-1, 1],
    [0, 1],
  ],
  closed: [
    [-2, 0],
    [-1, 0],
    [0, 0],
    [1, 0],
  ],
  happy: [
    [-2, 0],
    [-1, -1],
    [0, -1],
    [1, 0],
  ],
  heart: [
    [-2, -2],
    [0, -2],
    [-3, -1],
    [-2, -1],
    [-1, -1],
    [0, -1],
    [1, -1],
    [-2, 0],
    [-1, 0],
    [0, 0],
    [-1, 1],
  ],
  sleepy: [
    [-1, 0],
    [0, 0],
  ],
  squint: [
    [-1, -1],
    [0, -1],
    [-2, 0],
    [-1, 0],
    [0, 0],
    [1, 0],
  ],
  determined: [
    [-2, -1],
    [-1, -1],
    [-2, 0],
    [-1, 0],
    [0, 0],
  ],
};

const GLINT_CELLS: Partial<Record<MascotEye, readonly (readonly [number, number])[]>> = {
  open: [[-1, -1]],
  wide: [[-1, -1]],
};

function eyeCellsPath(
  cells: readonly (readonly [number, number])[],
  unit: number,
  center: { x: number; y: number },
  right: boolean,
) {
  if (cells.length === 0) return "M0 0";
  const placed = cells.map(([x, y]) => [right ? -1 - x : x, y, "eye"] as [number, number, string]);
  return runs(placed, unit, center.x, center.y).get("eye") ?? "M0 0";
}

/** An eye's cells as a path, `unit` pixels a cell, around `center`. */
export const pixelEyePath = (eye: MascotEye, unit: number, center: { x: number; y: number }, right: boolean) =>
  eyeCellsPath(EYE_CELLS[eye], unit, center, right);

/** The light in an eye that has one, or an empty path. */
export const pixelGlintPath = (eye: MascotEye, unit: number, center: { x: number; y: number }, right: boolean) =>
  eyeCellsPath(GLINT_CELLS[eye] ?? [], unit, center, right);

// MARK: Signs

/** What it shows beside its head for something that happened. */
export type MascotSign =
  | "heart"
  | "zzz"
  | "note"
  | "check"
  | "cross"
  | "bang"
  | "hourglass"
  | "camera"
  | "sparkles"
  | "micOff"
  | "mic"
  | "mug"
  | "bolt"
  | "battery"
  | "unlock"
  | "calendar";

export const MASCOT_SIGNS: readonly MascotSign[] = [
  "heart",
  "zzz",
  "note",
  "check",
  "cross",
  "bang",
  "hourglass",
  "camera",
  "sparkles",
  "micOff",
  "mic",
  "mug",
  "bolt",
  "battery",
  "unlock",
  "calendar",
];

/** A microphone: its head, the cup around it and the stand, in two tones. */
const MIC = [
  "...h#...",
  "..h###..",
  "..####..",
  "c.####.c",
  "c..##..c",
  ".c....c.",
  "..cccc..",
  "...cc...",
  "..cccc..",
];
/** A red stroke across the microphone, corner to corner. */
const SLASH = MIC.map((_, row) => {
  const x = 7 - Math.round((row * 7) / (MIC.length - 1));
  return ".".repeat(x) + "r" + ".".repeat(7 - x);
});

/** Each icon is a few stamps placed together, `x` and `y` in cells. */
const ICONS: Partial<Record<MascotSign, { stamp: Stamp; x: number; y: number }[]>> = {
  heart: [
    { stamp: { rows: ["h#.##", "#####", ".###.", "..#.."], color: "#FF6F9F", palette: { h: "#FFC2D6" } }, x: 0, y: 3 },
    { stamp: { rows: ["#.#", "###", ".#."], color: "#FF9EC7" }, x: 5, y: 0 },
  ],
  zzz: [
    { stamp: { rows: ["####", "...#", "..#.", ".#..", "####"], color: "#EDEDF2" }, x: 3, y: 0 },
    { stamp: { rows: ["###", ".#.", "###"], color: "#A9A9B4" }, x: 0, y: 5 },
  ],
  note: [
    { stamp: { rows: ["..###", "..#.#", "..#..", "###..", "###.."], color: "#AC80E4" }, x: 0, y: 2 },
    { stamp: { rows: [".#", ".#", "##"], color: "#C9A8F2" }, x: 5, y: 0 },
  ],
  check: [{ stamp: { rows: [".....#", "....##", "#..##.", "####..", ".##..."], color: "#7CF29A" }, x: 0, y: 1 }],
  cross: [{ stamp: { rows: ["#...#", "##.##", ".###.", "##.##", "#...#"], color: "#FF6B6B" }, x: 0, y: 1 }],
  bang: [
    { stamp: { rows: ["##", "##", "##", "..", "##"], color: "#FFC94A" }, x: 0, y: 1 },
    { stamp: { rows: ["#", "#", ".", "#"], color: "#FF6B6B" }, x: 3, y: 0 },
  ],
  camera: [
    {
      stamp: { rows: ["..#..", "..#..", "##h##", "..#..", "..#.."], color: "#FFFFFF", palette: { h: "#FFF6C2" } },
      x: 0,
      y: 0,
    },
  ],
  sparkles: [
    {
      stamp: { rows: ["..#..", "..#..", "##h##", "..#..", "..#.."], color: "#AC80E4", palette: { h: "#E5D4FF" } },
      x: 0,
      y: 2,
    },
    { stamp: { rows: [".#.", "###", ".#."], color: "#7FE7FF" }, x: 5, y: 0 },
  ],
  micOff: [
    {
      stamp: { rows: MIC, color: "#C7CAD3", palette: { h: "#F2F2F4", c: "#8C91A2" } },
      x: 0,
      y: 0,
    },
    { stamp: { rows: SLASH, color: "", palette: { r: "#FF5A5F" } }, x: 0, y: 0 },
  ],
  mic: [{ stamp: { rows: MIC, color: "#7CF29A", palette: { h: "#D4FFE0", c: "#3FA866" } }, x: 0, y: 0 }],
  bolt: [{ stamp: { rows: ["..##", ".##.", "####", ".##.", "##.."], color: "#F6CC46" }, x: 0, y: 1 }],
  battery: [
    {
      stamp: { rows: ["######.", "#rr...#", "#rr...#", "######."], color: "#C7CAD3", palette: { r: "#FF6B6B" } },
      x: 0,
      y: 2,
    },
  ],
  unlock: [{ stamp: { rows: [".###.", "#...#", "#....", "#####", "##.##", "#####"], color: "#7CF29A" }, x: 0, y: 0 }],
  calendar: [
    {
      stamp: {
        rows: [".k..k.", "rrrrrr", "rrrrrr", "wwwwww", "wkwkww", "wwwwww"],
        color: "",
        palette: { r: "#FF6B6B", w: "#EDEDF2", k: "#3A3D48" },
      },
      x: 0,
      y: 0,
    },
  ],
};

const icons = new Map<MascotSign, { url: string; width: number; height: number } | null>();

/** The picture of `sign`, and its size in cells, or null for a sign that only changes its pose. */
export function signIcon(sign: MascotSign): { url: string; width: number; height: number } | null {
  if (icons.has(sign)) return icons.get(sign)!;
  const parts = ICONS[sign];
  if (!parts) {
    icons.set(sign, null);
    return null;
  }
  const cells: [number, number, string][] = [];
  let width = 0;
  let height = 0;
  for (const { stamp, x, y } of parts) {
    stamp.rows.forEach((row, r) =>
      [...row].forEach((ch, c) => {
        if (ch === ".") return;
        const color = ch === "#" ? stamp.color : stamp.palette?.[ch];
        if (!color) return;
        cells.push([x + c, y + r, color]);
        width = Math.max(width, x + c + 1);
        height = Math.max(height, y + r + 1);
      }),
    );
  }
  const icon = { url: svgUrl(width, height, cells), width, height };
  icons.set(sign, icon);
  return icon;
}

/** How it shows each sign: the pose it takes, and a colour its eyes light up in. */
export const SIGN_LOOK: Record<MascotSign, { pose: PixelPose; tint: string | null }> = {
  heart: { pose: "rest", tint: "#FF8FC0" },
  zzz: { pose: "mouth", tint: null },
  note: { pose: "phones", tint: null },
  check: { pose: "cheer", tint: "#7CF29A" },
  cross: { pose: "rest", tint: "#FF6B6B" },
  bang: { pose: "cheer", tint: "#FFC94A" },
  hourglass: { pose: "hourglass", tint: null },
  camera: { pose: "camera", tint: null },
  sparkles: { pose: "laptop", tint: null },
  micOff: { pose: "mouth", tint: null },
  mic: { pose: "wave", tint: null },
  mug: { pose: "mug", tint: "#FFC94A" },
  bolt: { pose: "flex", tint: "#F6CC46" },
  battery: { pose: "rest", tint: null },
  unlock: { pose: "wave", tint: "#7CF29A" },
  calendar: { pose: "cheer", tint: "#FFC94A" },
};

/** Where an icon sits beside its head, in cells of the grid, toward `side`. */
export function signPlace(icon: { width: number; height: number }, side: -1 | 1) {
  const x = side > 0 ? HEAD_X + 15 : HEAD_X - icon.width;
  return { x, y: Math.max(-2, HEAD_Y + 4 - icon.height) };
}
