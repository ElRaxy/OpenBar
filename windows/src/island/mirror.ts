// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// A mirror window: draws what the island page sends, using the page's own
// styles, and passes on a click (NotchMirrorView.swift; spec 01-shell §6.1).
// The island's stores stay in one page, so this one holds no state of its own.

import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import type { MirrorFrame } from "../shared/bridge";
import { insetUsableEdge, islandEdge, placeIsland, usableDisplayArea } from "./placement";
import { placeWidget, TASKBAR_MIN_ROOM, type TaskbarLayout } from "../taskbar/probe";

const root = document.getElementById("root")!;
const inline = document.head.appendChild(document.createElement("style"));
let drawn: string | null = null;
let sheets = "";
let currentFrame: MirrorFrame | null = null;

async function placeTaskbar() {
  const frame = currentFrame;
  if (!frame?.taskbar) return;
  const element = root.querySelector<HTMLElement>(".tb-widget");
  if (!element) return;
  const layout = await invoke<TaskbarLayout>("taskbar_probe").catch(() => null);
  if (frame !== currentFrame) return;
  const scale = devicePixelRatio || 1;
  const room = layout ? placeWidget(layout, scale, frame.taskbarSide ?? "left", "apps", 0, 0).room : 0;
  const availableWidth = Math.min(frame.width, room - 12);
  const width = availableWidth < 90 ? 40 : availableWidth;
  const placed = layout
    ? placeWidget(
        layout,
        scale,
        frame.taskbarSide ?? "left",
        frame.taskbarAlign ?? "apps",
        frame.taskbarOffset ?? 0,
        width,
      )
    : null;
  const y = (layout?.y ?? 0) / scale;
  const height = (layout?.height ?? 0) / scale - 8;
  const visible =
    !!layout?.supported &&
    !!placed &&
    room >= TASKBAR_MIN_ROOM &&
    width >= 40 &&
    height >= 24 &&
    y >= 0 &&
    y + height <= innerHeight;
  element.style.display = visible ? "flex" : "none";
  const hit = visible
    ? {
        x: placed!.left,
        y: y + 4,
        width,
        height,
        topRadius: 8,
        bottomRadius: 8,
      }
    : null;
  if (hit) {
    element.style.left = `${hit.x}px`;
    element.style.top = `${hit.y}px`;
    element.style.width = `${hit.width}px`;
    element.style.height = `${hit.height}px`;
  }
  void invoke("island_mirror_taskbar_hit", { hit });
}

function draw(frame: MirrorFrame | null) {
  currentFrame = frame;
  const key = frame?.styles.join("\n") ?? sheets;
  if (key !== sheets) {
    sheets = key;
    document.head.querySelectorAll("link[data-mirror]").forEach((link) => link.remove());
    for (const href of frame!.styles) {
      const link = document.head.appendChild(document.createElement("link"));
      link.rel = "stylesheet";
      link.href = href;
      link.dataset["mirror"] = "";
    }
  }
  if (frame && inline.textContent !== frame.css) inline.textContent = frame.css;
  const html = frame?.html ?? "";
  // Unchanged markup is left alone, so its CSS animations keep running.
  if (html !== drawn) {
    drawn = html;
    root.innerHTML = html;
  }
  const element = root.querySelector<HTMLElement>(".island-frame");
  if (frame?.taskbar) {
    void placeTaskbar();
    return;
  }
  void invoke("island_mirror_taskbar_hit", { hit: null });
  if (element && frame?.position) {
    const screen = { width: innerWidth, height: innerHeight };
    const usable = usableDisplayArea(screen);
    const edge = islandEdge(frame.position, screen, usable);
    const place = placeIsland(
      frame.position,
      screen,
      { width: frame.width, height: frame.height ?? element.getBoundingClientRect().height },
      insetUsableEdge(usable, edge, frame.edgeGap ?? 0, screen),
    );
    element.style.left = `${place.left}px`;
    element.style.top = `${place.top + (frame.height ?? 0) - element.getBoundingClientRect().height}px`;
    element.style.transform = "none";
  }
}

window.setInterval(() => {
  if (currentFrame?.taskbar) void placeTaskbar();
}, 1000);

document.addEventListener("click", (event) => {
  const control = (event.target as Element).closest<HTMLElement>("[data-music-command]");
  if (currentFrame?.taskbar && control) {
    void invoke("music_command", { command: control.dataset.musicCommand, source: control.dataset.source });
  } else {
    void invoke("island_mirror_open");
  }
});
void listen<MirrorFrame | null>("island://mirror-frame", (event) => draw(event.payload));
void invoke<MirrorFrame | null>("island_mirror_frame").then((frame) => {
  if (drawn === null) draw(frame);
});
