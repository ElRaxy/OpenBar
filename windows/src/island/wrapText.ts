// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// Line counting for text that wraps in CSS, so a box can be sized before it renders.

type Measure = Pick<CanvasRenderingContext2D, "measureText">;

/** How many lines `text` takes at `width` (at most `max`), breaking at spaces like the card's CSS. */
export function wrappedLines(ctx: Measure, text: string, width: number, max: number): number {
  let lines = 1;
  let line = "";
  for (const word of text.split(/\s+/).filter(Boolean)) {
    const next = line ? `${line} ${word}` : word;
    if (!line || ctx.measureText(next).width <= width) {
      line = next;
    } else {
      line = word;
      lines++;
    }
    // A word wider than the line breaks anywhere (overflow-wrap: anywhere).
    while (lines < max && ctx.measureText(line).width > width) {
      let fits = 1;
      while (fits < line.length - 1 && ctx.measureText(line.slice(0, fits + 1)).width <= width) fits++;
      line = line.slice(fits);
      lines++;
    }
    if (lines >= max) return max;
  }
  return lines;
}
