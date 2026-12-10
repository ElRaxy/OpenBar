// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

// A session's figure for the phone (#214): the first message in its Telegram
// thread is a picture of it. The Rust side can't draw Clawd, so it asks the
// island (`phone://figure`, phone/mod.rs), which draws the session's own
// character in the outfit its row shows, standing still, and answers with a
// PNG. The Mac draws the same with NotchClawdSprite.

import { invoke } from "@tauri-apps/api/core";
import { inTauri } from "../shared/bridge";
import { characterOf, resolvedCostume } from "./clawd/costume";
import { basePose, HEIGHT, pixels, WIDTH } from "./clawd/sprite";
import { useSessions } from "./store";

/** The picture: the figure 12 times its pixels (288 × 264) in its middle. */
export const FIGURE_CANVAS = { width: 360, height: 330 } as const;
export const FIGURE_SCALE = 12;
/** Telegram turns photos into JPEG, so the background is solid, not clear. */
export const FIGURE_BACKGROUND: readonly [number, number, number] = [0x1c, 0x1c, 0x1e];

/**
 * The sprite's straight RGBA (`width` × `height`) blown up `scale` times,
 * nearest-neighbour, centred on a solid background: every byte of the
 * picture, ready for ImageData.
 */
export function figureImage(
  sprite: Uint8ClampedArray,
  width: number = WIDTH,
  height: number = HEIGHT,
  scale: number = FIGURE_SCALE,
  canvas: { width: number; height: number } = FIGURE_CANVAS,
  background: readonly [number, number, number] = FIGURE_BACKGROUND,
): Uint8ClampedArray<ArrayBuffer> {
  const out = new Uint8ClampedArray(canvas.width * canvas.height * 4);
  for (let at = 0; at < out.length; at += 4) {
    out.set([background[0], background[1], background[2], 255], at);
  }
  const left = Math.floor((canvas.width - width * scale) / 2);
  const top = Math.floor((canvas.height - height * scale) / 2);
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const from = (y * width + x) * 4;
      const alpha = sprite[from + 3] / 255;
      if (alpha === 0) continue;
      // Sprite pixels are opaque or clear; anything between is laid over the background.
      const color = [0, 1, 2].map((c) => Math.round(sprite[from + c] * alpha + background[c] * (1 - alpha)));
      for (let row = top + y * scale; row < top + (y + 1) * scale; row++) {
        if (row < 0 || row >= canvas.height) continue;
        for (let column = left + x * scale; column < left + (x + 1) * scale; column++) {
          if (column < 0 || column >= canvas.width) continue;
          out.set([color[0], color[1], color[2], 255], (row * canvas.width + column) * 4);
        }
      }
    }
  }
  return out;
}

/** The session's figure as its row draws it (SessionAvatar), as PNG bytes; none without a canvas. */
async function figurePng(session: string, provider: string): Promise<number[]> {
  const character = characterOf(provider);
  const costume = resolvedCostume(session, useSessions.getState().costumes[session], null, character);
  const image = figureImage(pixels(costume, basePose({}), character));
  const canvas = document.createElement("canvas");
  canvas.width = FIGURE_CANVAS.width;
  canvas.height = FIGURE_CANVAS.height;
  const context = canvas.getContext("2d");
  if (!context) return [];
  context.putImageData(new ImageData(image, canvas.width, canvas.height), 0, 0);
  const blob = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, "image/png"));
  if (!blob) return [];
  return Array.from(new Uint8Array(await blob.arrayBuffer()));
}

/** Answers the phone bridge's asks for figures for as long as the island runs. */
export function answerFigures() {
  if (!inTauri) return;
  void import("@tauri-apps/api/event").then(({ listen }) =>
    listen<{ id: number; session: string; provider: string }>("phone://figure", async ({ payload }) => {
      const png = await figurePng(payload.session, payload.provider).catch(() => []);
      // Always an answer, an empty one too: the message doesn't wait for nothing.
      void invoke("phone_figure", { id: payload.id, png }).catch(() => {});
    }),
  );
}
