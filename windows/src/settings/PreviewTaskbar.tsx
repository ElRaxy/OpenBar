// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// The taskbars and panels in Settings › Layout's desktop preview: whatever
// the system keeps out of the work area (the screen's avail* rectangle) is
// drawn as a bar, so the preview shows where the island can and cannot go.

import type { Size } from "../island/motion";
import type { IslandEdge } from "../island/placement";

interface Usable {
  left: number;
  right: number;
  top: number;
  bottom: number;
}

export interface PreviewBar {
  edge: IslandEdge;
  x: number;
  y: number;
  width: number;
  height: number;
}

/** The bars around the work area, in screen pixels; none when the system reserves nothing (an auto-hiding taskbar). */
export function previewBars(screen: Size, usable: Usable): PreviewBar[] {
  const bars: PreviewBar[] = [];
  if (usable.bottom < screen.height)
    bars.push({ edge: "bottom", x: 0, y: usable.bottom, width: screen.width, height: screen.height - usable.bottom });
  if (usable.top > 0) bars.push({ edge: "top", x: 0, y: 0, width: screen.width, height: usable.top });
  if (usable.left > 0)
    bars.push({ edge: "left", x: 0, y: usable.top, width: usable.left, height: usable.bottom - usable.top });
  if (usable.right < screen.width)
    bars.push({
      edge: "right",
      x: usable.right,
      y: usable.top,
      width: screen.width - usable.right,
      height: usable.bottom - usable.top,
    });
  return bars.filter((bar) => bar.width >= 1 && bar.height >= 1);
}

type Icon = "start" | "search" | "folder" | "browser" | "terminal" | "app" | "grid";

const ICON_COLORS: Record<Exclude<Icon, "start" | "search" | "grid">, string> = {
  folder: "#f5c443",
  browser: "#2fa3e6",
  terminal: "#3a3a40",
  app: "#7a5cf0",
};

function IconShape(props: { icon: Icon; x: number; y: number; s: number }) {
  const { icon, x, y, s } = props;
  switch (icon) {
    case "start": {
      const q = s * 0.46;
      const g = s - 2 * q;
      return (
        <g fill="#4cc2ff">
          <rect x={x} y={y} width={q} height={q} rx={s * 0.04} />
          <rect x={x + q + g} y={y} width={q} height={q} rx={s * 0.04} />
          <rect x={x} y={y + q + g} width={q} height={q} rx={s * 0.04} />
          <rect x={x + q + g} y={y + q + g} width={q} height={q} rx={s * 0.04} />
        </g>
      );
    }
    case "search":
      return (
        <g fill="none" stroke="#e6e6e6" strokeWidth={s * 0.11} strokeLinecap="round">
          <circle cx={x + s * 0.42} cy={y + s * 0.42} r={s * 0.28} />
          <path d={`M${x + s * 0.63} ${y + s * 0.63} L${x + s * 0.88} ${y + s * 0.88}`} />
        </g>
      );
    case "grid":
      return (
        <g fill="#d8d8d8">
          {[0, 1, 2].flatMap((row) =>
            [0, 1, 2].map((column) => (
              <circle
                key={`${row}-${column}`}
                cx={x + s * (0.2 + 0.3 * column)}
                cy={y + s * (0.2 + 0.3 * row)}
                r={s * 0.085}
              />
            )),
          )}
        </g>
      );
    default:
      return <rect x={x} y={y} width={s} height={s} rx={s * 0.24} fill={ICON_COLORS[icon]} />;
  }
}

/**
 * One bar. Windows centres its buttons (Start first) with the clock at the
 * far end; a Linux top bar is GNOME's (clock in the middle), any other Linux
 * panel or dock lines its launchers up from the start.
 */
function Bar(props: { bar: PreviewBar; linux: boolean }) {
  const { bar, linux } = props;
  const vertical = bar.edge === "left" || bar.edge === "right";
  const thickness = vertical ? bar.width : bar.height;
  const length = vertical ? bar.height : bar.width;
  const s = Math.max(4, Math.min(thickness * 0.5, 28));
  const step = s * 1.75;
  const icons: Icon[] = linux
    ? bar.edge === "top"
      ? []
      : ["grid", "folder", "browser", "terminal", "app"]
    : ["start", "search", "folder", "browser", "terminal", "app"];
  const run = icons.length * step;
  const start = !linux ? (length - run) / 2 : step * 0.4;
  // Along the bar, then across it, to screen pixels.
  const at = (along: number, size: number) =>
    vertical
      ? { x: bar.x + (bar.width - size) / 2, y: bar.y + along }
      : { x: bar.x + along, y: bar.y + (bar.height - size) / 2 };
  const clockWidth = Math.min(thickness * 1.3, 64);
  const clock = !vertical
    ? linux && bar.edge === "top"
      ? { x: bar.x + (bar.width - clockWidth) / 2, y: bar.y + bar.height / 2 }
      : { x: bar.x + bar.width - clockWidth - thickness * 0.4, y: bar.y + bar.height / 2 }
    : null;
  const line = Math.max(1.5, thickness * 0.08);
  return (
    <g className={`st-preview-bar is-${bar.edge}`}>
      <rect
        x={bar.x}
        y={bar.y}
        width={bar.width}
        height={bar.height}
        fill={linux && bar.edge === "top" ? "#000" : "rgba(28, 28, 32, 0.92)"}
      />
      <rect
        x={vertical ? (bar.edge === "left" ? bar.x + bar.width - 1 : bar.x) : bar.x}
        y={vertical ? bar.y : bar.edge === "top" ? bar.y + bar.height - 1 : bar.y}
        width={vertical ? 1 : bar.width}
        height={vertical ? bar.height : 1}
        fill="rgba(255, 255, 255, 0.12)"
      />
      {linux && bar.edge === "top" ? (
        <rect
          x={bar.x + thickness * 0.4}
          y={bar.y + bar.height * 0.28}
          width={thickness * 1.6}
          height={bar.height * 0.44}
          rx={bar.height * 0.22}
          fill="rgba(255, 255, 255, 0.22)"
        />
      ) : null}
      {icons.map((icon, index) => {
        const p = at(start + index * step + (step - s) / 2, s);
        return <IconShape key={icon} icon={icon} x={p.x} y={p.y} s={s} />;
      })}
      {clock ? (
        <g fill="rgba(255, 255, 255, 0.78)">
          <rect x={clock.x} y={clock.y - line * (linux ? 0.5 : 1.6)} width={clockWidth} height={line} rx={line / 2} />
          {linux && bar.edge === "top" ? null : (
            <rect
              x={clock.x + clockWidth * 0.12}
              y={clock.y + line * 0.6}
              width={clockWidth * 0.76}
              height={line}
              rx={line / 2}
              opacity={0.7}
            />
          )}
        </g>
      ) : null}
    </g>
  );
}

export function PreviewTaskbars(props: { screen: Size; usable: Usable; linux: boolean }) {
  const bars = previewBars(props.screen, props.usable);
  if (bars.length === 0) return null;
  return (
    <svg
      className="st-island-taskbars"
      viewBox={`0 0 ${props.screen.width} ${props.screen.height}`}
      preserveAspectRatio="none"
      aria-hidden="true"
    >
      {bars.map((bar) => (
        <Bar key={bar.edge} bar={bar} linux={props.linux} />
      ))}
    </svg>
  );
}
