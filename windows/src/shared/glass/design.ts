// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

// Settings › General › Design, on the root element of every window: the
// glass styles all start from :root[data-design="glass"], so the classic
// design keeps exactly the rules it had. The engine decides what the glass
// can do in the page itself: WebView2 (Chromium) refracts through an SVG
// backdrop filter, WebKitGTK only blurs.

import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import type { Design } from "../../island/settings";
import { inTauri } from "../bridge";
import { designChanged, resendGlass } from "./native";
import { followPointer } from "./pointer";
import "./glass.css";

export type Engine = "chromium" | "webkit";

export function engineOf(userAgent: string): Engine {
  return /\bChrom(e|ium)\/|\bEdg\//.test(userAgent) ? "chromium" : "webkit";
}

export function applyDesign(design: Design, root: HTMLElement = document.documentElement): void {
  const changed = root.dataset.design !== design;
  if (changed) {
    root.dataset.design = design;
    designChanged();
  }
  if (!root.dataset.engine) root.dataset.engine = engineOf(navigator.userAgent);
  if (design === "glass") {
    followPointer(root.ownerDocument);
    // Asked again on each switch to glass: glass.rs looks again then too.
    // A browser preview (`?glass`) keeps its own "css".
    if (inTauri && changed && root.dataset.glassBackdrop !== "css") {
      void askBackdrop(root);
      followBackdrop(root);
    }
  }
}

const following = new WeakSet<HTMLElement>();

/** Transparency effects turned on or off while the window is open (glass.rs `BACKDROP_EVENT`). */
function followBackdrop(root: HTMLElement): void {
  if (following.has(root)) return;
  following.add(root);
  void listen("glass://backdrop", () => {
    void askBackdrop(root).then(resendGlass);
  }).catch(() => following.delete(root));
}

/** Who draws what is behind the glass in this window (glass.rs): the compositor, or nobody. */
async function askBackdrop(root: HTMLElement): Promise<void> {
  root.dataset.glassBackdrop ??= "none";
  try {
    root.dataset.glassBackdrop = await invoke<"native" | "none">("glass_backdrop");
  } catch {
    root.dataset.glassBackdrop = "none";
  }
}
