// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

// Glass lights up where the pointer is: one listener for the whole window
// writes the pointer's place inside the pane under it as --lg-px / --lg-py,
// at most once a frame, and the pane's bloom gradient is centred there.

export const GLASS_PANES = ".n-tile, .n-icon-button, .n-pill-button, .n-bubble, [data-glass-pane]";

export function pointerSpot(rect: { left: number; top: number; width: number; height: number }, x: number, y: number) {
  const px = rect.width > 0 ? ((x - rect.left) / rect.width) * 100 : 50;
  const py = rect.height > 0 ? ((y - rect.top) / rect.height) * 100 : 50;
  const clamp = (v: number) => Math.round(Math.max(-20, Math.min(120, v)) * 10) / 10;
  return { px: `${clamp(px)}%`, py: `${clamp(py)}%` };
}

let installed = false;

export function followPointer(doc: Document = document): void {
  if (installed) return;
  installed = true;
  let frame = 0;
  let last: { x: number; y: number; target: EventTarget | null } | null = null;
  const paint = () => {
    frame = 0;
    if (!last || doc.documentElement.dataset.design !== "glass") return;
    const pane = last.target instanceof Element ? last.target.closest<HTMLElement>(GLASS_PANES) : null;
    if (!pane) return;
    const spot = pointerSpot(pane.getBoundingClientRect(), last.x, last.y);
    pane.style.setProperty("--lg-px", spot.px);
    pane.style.setProperty("--lg-py", spot.py);
  };
  doc.addEventListener(
    "pointermove",
    (e) => {
      last = { x: e.clientX, y: e.clientY, target: e.target };
      if (!frame) frame = requestAnimationFrame(paint);
    },
    { passive: true },
  );
  doc.addEventListener(
    "pointerdown",
    (e) => {
      last = { x: e.clientX, y: e.clientY, target: e.target };
      paint();
    },
    { passive: true, capture: true },
  );
}
