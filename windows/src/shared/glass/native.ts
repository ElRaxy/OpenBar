// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

// The outlines this window paints as glass, for the compositor to show the
// desktop through (glass.rs): the exact SVG path of each, where it is drawn.
// Sent only when they change and only in the glass design; a design change
// sends them again, or takes them away.

import { invoke } from "@tauri-apps/api/core";
import { useEffect, type RefObject } from "react";
import { inTauri } from "../bridge";

export interface GlassShape {
  /** An SVG path of absolute M, L, C and Z commands, in CSS pixels. */
  d: string;
  /** Where its origin is drawn in the window, in CSS pixels. */
  x: number;
  y: number;
}

/** A rectangle with every corner rounded by `radius`, from (0, 0). */
export function roundedRectPath(width: number, height: number, radius: number): string {
  const r = Math.max(0, Math.min(radius, width / 2, height / 2));
  const k = r * (1 - 0.55228475);
  return [
    `M${r} 0`,
    `L${width - r} 0`,
    `C${width - k} 0 ${width} ${k} ${width} ${r}`,
    `L${width} ${height - r}`,
    `C${width} ${height - k} ${width - k} ${height} ${width - r} ${height}`,
    `L${r} ${height}`,
    `C${k} ${height} 0 ${height - k} 0 ${height - r}`,
    `L0 ${r}`,
    `C0 ${k} ${k} 0 ${r} 0`,
    `Z`,
  ].join(" ");
}

/** A circle of `diameter` as four cubic arcs from (0, 0), the way the island's paths are written. */
export function circlePath(diameter: number): string {
  const r = diameter / 2;
  const k = r * 0.55228475;
  return [
    `M${r} 0`,
    `C${r + k} 0 ${diameter} ${r - k} ${diameter} ${r}`,
    `C${diameter} ${r + k} ${r + k} ${diameter} ${r} ${diameter}`,
    `C${r - k} ${diameter} 0 ${r + k} 0 ${r}`,
    `C0 ${r - k} ${r - k} 0 ${r} 0`,
    `Z`,
  ].join(" ");
}

/** Each part of the page that paints glass keeps its own outlines (the island, the taskbar panel). */
const sources = new Map<string, GlassShape[]>();
let sent: string | null = null;
let sending = false;

function glassOn(): boolean {
  return typeof document !== "undefined" && document.documentElement.dataset.design === "glass";
}

/** Moved to a display of another scale: the same outlines cover other physical pixels. */
function followScale() {
  if (typeof matchMedia === "undefined") return;
  matchMedia(`(resolution: ${devicePixelRatio}dppx)`).addEventListener(
    "change",
    () => {
      followScale();
      send();
    },
    { once: true },
  );
}
let followingScale = false;

function send() {
  if (!inTauri || sending) return;
  if (!followingScale) {
    followingScale = true;
    followScale();
  }
  const list = glassOn() ? [...sources.values()].flat() : [];
  const key = JSON.stringify([devicePixelRatio, list]);
  if (key === sent) return;
  sent = key;
  sending = true;
  void invoke("glass_set_shapes", { shapes: list })
    .catch(() => {})
    .finally(() => {
      sending = false;
      send();
    });
}

export function setGlassShapes(source: string, shapes: GlassShape[]): void {
  if (shapes.length) sources.set(source, shapes);
  else sources.delete(source);
  send();
}

/** The design changed: the compositor gets the outlines, or loses them. */
export function designChanged(): void {
  send();
}

/** The compositor dropped or can draw the backdrops again: every outline goes once more. */
export function resendGlass(): void {
  sent = null;
  send();
}

/**
 * A window whose glass is one element (the tray's sessions panel, the
 * screenshot preview): its box, rounded by `radius`, is the window's glass
 * while it is mounted and `on`.
 */
export function useGlassOutline(source: string, ref: RefObject<HTMLElement | null>, radius: number, on = true): void {
  useEffect(() => {
    const element = ref.current;
    if (!on || !element) return;
    const report = () => {
      const box = element.getBoundingClientRect();
      setGlassShapes(
        source,
        box.width > 0 && box.height > 0
          ? [{ d: roundedRectPath(box.width, box.height, radius), x: box.left, y: box.top }]
          : [],
      );
    };
    report();
    const observer = new ResizeObserver(report);
    observer.observe(element);
    window.addEventListener("resize", report);
    return () => {
      observer.disconnect();
      window.removeEventListener("resize", report);
      setGlassShapes(source, []);
    };
  }, [source, ref, radius, on]);
}
