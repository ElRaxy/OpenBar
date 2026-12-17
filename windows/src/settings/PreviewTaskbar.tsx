// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// The taskbars and panels in Settings › Layout's desktop preview: whatever
// the system keeps out of the work area (the screen's avail* rectangle) is
// drawn as a bar, so the preview shows where the island can and cannot go.
// A Windows taskbar is drawn as Windows 11 draws it, to scale: Start, Search,
// pinned apps, the tray and the clock with the real time.

import { useEffect, useState } from "react";
import { dateTimeFormat, getRegionalSettings, t, useLocale } from "../i18n";
import type { Size } from "../island/motion";
import type { IslandEdge } from "../island/placement";
import type { TaskbarSearch } from "./desktopLook";
import openbarIcon from "../../src-tauri/icons/64x64.png";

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

/** How a Windows taskbar shows: its buttons' place, its mode and Search. */
export interface TaskbarLook {
  align: "center" | "left";
  light: boolean;
  search: TaskbarSearch;
  /** Windows' regional format, for the clock. */
  locale?: string;
}

export const DEFAULT_TASKBAR: TaskbarLook = { align: "center", light: false, search: "box" };

type App = "start" | "search" | "taskView" | "files" | "browser" | "terminal" | "openbar" | "grid";

/** One app's icon in a 24 × 24 box at (x, y), scaled to `s`. */
function AppIcon(props: { app: App; x: number; y: number; s: number; ink: string }) {
  const { app, x, y, s, ink } = props;
  const k = s / 24;
  const at = `translate(${x} ${y}) scale(${k})`;
  switch (app) {
    case "start":
      return (
        <g transform={at}>
          {[
            [1.5, 1.5],
            [12.5, 1.5],
            [1.5, 12.5],
            [12.5, 12.5],
          ].map(([sx, sy]) => (
            <rect key={`${sx}-${sy}`} x={sx} y={sy} width={10} height={10} rx={1} fill="url(#st-tb-start)" />
          ))}
        </g>
      );
    case "search":
      return (
        <g transform={at} fill="none" stroke={ink} strokeWidth={2} strokeLinecap="round">
          <circle cx={10} cy={10} r={6.5} />
          <path d="M15 15 L20.5 20.5" />
        </g>
      );
    case "taskView":
      return (
        <g transform={at}>
          <rect x={2} y={7} width={13} height={13} rx={2.5} fill={ink} opacity={0.5} />
          <rect x={9} y={3.5} width={13} height={13} rx={2.5} fill="none" stroke={ink} strokeWidth={1.6} />
        </g>
      );
    case "files":
      return (
        <g transform={at}>
          <path d="M2 6a2 2 0 0 1 2-2h5.2l2.2 2.2H20a2 2 0 0 1 2 2V18a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2Z" fill="#e3a21a" />
          <rect x={2} y={8.6} width={20} height={11.4} rx={2} fill="#ffcf48" />
          <rect x={2} y={8.6} width={20} height={2.2} rx={1} fill="#ffe08a" />
        </g>
      );
    case "browser":
      return (
        <g transform={at}>
          <circle cx={12} cy={12} r={10} fill="url(#st-tb-browser)" />
          <g fill="none" stroke="#fff" strokeOpacity={0.85} strokeWidth={1.3}>
            <ellipse cx={12} cy={12} rx={4.2} ry={10} />
            <path d="M2.4 9h19.2M2.4 15h19.2" />
          </g>
        </g>
      );
    case "terminal":
      return (
        <g transform={at}>
          <rect x={2} y={3} width={20} height={18} rx={3} fill="#2c2c2c" stroke="#5c5c5c" strokeWidth={1} />
          <path d="M6.5 9.5l3 2.5-3 2.5M11.5 15.5h6" fill="none" stroke="#f2f2f2" strokeWidth={1.6} />
        </g>
      );
    case "openbar":
      return <image href={openbarIcon} x={x} y={y} width={s} height={s} />;
    case "grid":
      return (
        <g transform={at} fill={ink}>
          {[0, 1, 2].flatMap((row) =>
            [0, 1, 2].map((column) => (
              <circle key={`${row}-${column}`} cx={4.8 + 7.2 * column} cy={4.8 + 7.2 * row} r={2} />
            )),
          )}
        </g>
      );
  }
}

/** The tray's system icons, in a 16 × 16 box. */
function TrayIcon(props: {
  icon: "chevron" | "wifi" | "volume" | "battery" | "bell";
  x: number;
  y: number;
  s: number;
  ink: string;
}) {
  const { icon, x, y, s, ink } = props;
  const common = {
    fill: "none",
    stroke: ink,
    strokeWidth: 1.3,
    strokeLinecap: "round" as const,
    strokeLinejoin: "round" as const,
  };
  const at = `translate(${x} ${y}) scale(${s / 16})`;
  switch (icon) {
    case "chevron":
      return <path transform={at} d="M4 10l4-4 4 4" {...common} />;
    case "wifi":
      return (
        <g transform={at} {...common}>
          <path d="M1.5 6.5a9.5 9.5 0 0 1 13 0M3.8 9a6.2 6.2 0 0 1 8.4 0M6 11.4a3 3 0 0 1 4 0" />
          <circle cx={8} cy={13.6} r={0.9} fill={ink} stroke="none" />
        </g>
      );
    case "volume":
      return (
        <g transform={at} {...common}>
          <path d="M2 6h2.6L8 3v10L4.6 10H2Z" />
          <path d="M10.5 5.5a3.5 3.5 0 0 1 0 5M12.4 3.6a6.2 6.2 0 0 1 0 8.8" />
        </g>
      );
    case "battery":
      return (
        <g transform={at}>
          <rect x={1} y={4.5} width={12.5} height={7} rx={1.6} fill="none" stroke={ink} strokeWidth={1.2} />
          <rect x={2.6} y={6.1} width={7.4} height={3.8} rx={0.6} fill={ink} />
          <rect x={14.2} y={6.6} width={1.4} height={2.8} rx={0.5} fill={ink} />
        </g>
      );
    case "bell":
      return (
        <g transform={at} {...common}>
          <path d="M4 11.5V7.2a4 4 0 0 1 8 0v4.3l1.2 1.5H2.8Z" />
          <path d="M6.6 14.6a1.6 1.6 0 0 0 2.8 0" />
        </g>
      );
  }
}

/** The minute, kept current, and the locale's time and date for it. */
/** The time and date, as the taskbar writes them: in Windows' regional format when it is known. */
function useClock(locale?: string) {
  useLocale();
  const [now, setNow] = useState(() => new Date());
  useEffect(() => {
    const timer = window.setInterval(() => setNow(new Date()), 15_000);
    return () => window.clearInterval(timer);
  }, []);
  const format = (options: Intl.DateTimeFormatOptions) =>
    (locale
      ? dateTimeFormat({ hourCycle: getRegionalSettings().hourCycle, ...options }, locale)
      : dateTimeFormat(options)
    ).format(now);
  return {
    time: format({ hour: "numeric", minute: "2-digit" }),
    date: format({ year: "numeric", month: "numeric", day: "numeric" }),
    weekdayTime: format({ weekday: "short", hour: "numeric", minute: "2-digit" }),
  };
}

const FONT = '"Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif';

/** Windows 11's taskbar along the top or bottom, sized from its 48 px default. */
function WindowsBar(props: { bar: PreviewBar; look: TaskbarLook; clock: ReturnType<typeof useClock> }) {
  const { bar, look, clock } = props;
  const u = bar.height / 48;
  const ink = look.light ? "#1b1b1b" : "#ffffff";
  const slot = 44 * u;
  const icon = 24 * u;
  const middle = bar.y + bar.height / 2;
  const searchWidth =
    look.search === "box" ? 214 * u : look.search === "label" ? 104 * u : look.search === "icon" ? slot : 0;
  const apps: App[] = ["files", "browser", "terminal", "openbar"];
  const run = slot * (2 + apps.length) + searchWidth + (searchWidth > slot ? 8 * u : 0);
  const start = look.align === "left" ? bar.x + 12 * u : bar.x + (bar.width - run) / 2;
  const slotAt = (index: number, extra = 0) => start + index * slot + extra;
  const afterSearch = searchWidth + (searchWidth > slot ? 8 * u : 0);
  const iconTop = middle - icon / 2;
  const indicator = (x: number, active: boolean) => (
    <rect
      x={x + (slot - (active ? 16 : 6) * u) / 2}
      y={bar.y + bar.height - 5 * u}
      width={(active ? 16 : 6) * u}
      height={3 * u}
      rx={1.5 * u}
      fill={active ? (look.light ? "#005fb8" : "#4cc2ff") : ink}
      opacity={active ? 1 : 0.55}
    />
  );
  // The tray, from the right: show-desktop sliver, bell, clock, system icons, overflow.
  const right = bar.x + bar.width - 8 * u;
  const tray = 16 * u;
  const clockRight = right - 40 * u;
  const systemRight = clockRight - 78 * u;
  return (
    <>
      <AppIcon app="start" x={slotAt(0) + (slot - icon) / 2} y={iconTop} s={icon} ink={ink} />
      {look.search === "box" || look.search === "label" ? (
        <g>
          <rect
            x={slotAt(1) + 4 * u}
            y={middle - 16 * u}
            width={searchWidth}
            height={32 * u}
            rx={16 * u}
            fill="#ffffff"
            opacity={look.light ? 0.85 : 0.08}
            stroke={ink}
            strokeOpacity={0.08}
            strokeWidth={u}
          />
          <AppIcon app="search" x={slotAt(1) + 16 * u} y={middle - 8 * u} s={16 * u} ink={ink} />
          <text
            x={slotAt(1) + 40 * u}
            y={middle + 4.6 * u}
            fontFamily={FONT}
            fontSize={13 * u}
            fill={ink}
            opacity={0.72}
          >
            {t("s.actionSearch")}
          </text>
        </g>
      ) : look.search === "icon" ? (
        <AppIcon app="search" x={slotAt(1) + (slot - 20 * u) / 2} y={middle - 10 * u} s={20 * u} ink={ink} />
      ) : null}
      <AppIcon app="taskView" x={slotAt(1, afterSearch) + (slot - icon) / 2} y={iconTop} s={icon} ink={ink} />
      {apps.map((app, index) => {
        const x = slotAt(2 + index, afterSearch);
        const active = app === "openbar";
        return (
          <g key={app}>
            {active ? (
              <rect
                x={x + 2 * u}
                y={middle - 20 * u}
                width={40 * u}
                height={40 * u}
                rx={4 * u}
                fill={ink}
                opacity={0.08}
              />
            ) : null}
            <AppIcon app={app} x={x + (slot - icon) / 2} y={iconTop} s={icon} ink={ink} />
            {app === "browser" || active ? indicator(x, active) : null}
          </g>
        );
      })}
      <TrayIcon icon="chevron" x={systemRight - 104 * u} y={middle - tray / 2} s={tray} ink={ink} />
      <TrayIcon icon="wifi" x={systemRight - 72 * u} y={middle - tray / 2} s={tray} ink={ink} />
      <TrayIcon icon="volume" x={systemRight - 48 * u} y={middle - tray / 2} s={tray} ink={ink} />
      <TrayIcon icon="battery" x={systemRight - 24 * u} y={middle - tray / 2} s={tray} ink={ink} />
      <g fontFamily={FONT} fontSize={12 * u} fill={ink} textAnchor="end">
        <text x={clockRight} y={middle - 3 * u}>
          {clock.time}
        </text>
        <text x={clockRight} y={middle + 13 * u}>
          {clock.date}
        </text>
      </g>
      <TrayIcon icon="bell" x={right - 28 * u} y={middle - tray / 2} s={tray} ink={ink} />
    </>
  );
}

/** GNOME's top bar: Activities, the clock in the middle, the system menu. */
function GnomeTopBar(props: { bar: PreviewBar; clock: ReturnType<typeof useClock> }) {
  const { bar, clock } = props;
  const u = bar.height / 32;
  const middle = bar.y + bar.height / 2;
  const tray = 15 * u;
  return (
    <>
      <rect
        x={bar.x + 10 * u}
        y={middle - 7 * u}
        width={40 * u}
        height={14 * u}
        rx={7 * u}
        fill="rgba(255, 255, 255, 0.22)"
      />
      <text
        x={bar.x + bar.width / 2}
        y={middle + 4.6 * u}
        fontFamily="Cantarell, Ubuntu, system-ui, sans-serif"
        fontSize={13 * u}
        fontWeight={700}
        fill="#ffffff"
        textAnchor="middle"
      >
        {clock.weekdayTime}
      </text>
      <TrayIcon icon="wifi" x={bar.x + bar.width - 76 * u} y={middle - tray / 2} s={tray} ink="#ffffff" />
      <TrayIcon icon="volume" x={bar.x + bar.width - 54 * u} y={middle - tray / 2} s={tray} ink="#ffffff" />
      <TrayIcon icon="battery" x={bar.x + bar.width - 32 * u} y={middle - tray / 2} s={tray} ink="#ffffff" />
    </>
  );
}

/** Any other bar, a side taskbar or a Linux dock: its buttons in a row from its start (Windows centres them). */
function IconRow(props: { bar: PreviewBar; linux: boolean; ink: string }) {
  const { bar, linux, ink } = props;
  const vertical = bar.edge === "left" || bar.edge === "right";
  const thickness = vertical ? bar.width : bar.height;
  const length = vertical ? bar.height : bar.width;
  const s = Math.max(4, Math.min(thickness * 0.5, 28));
  const step = s * 1.75;
  const apps: App[] = linux
    ? ["grid", "files", "browser", "terminal", "openbar"]
    : ["start", "search", "files", "browser", "terminal", "openbar"];
  const run = apps.length * step;
  const first = !linux ? (length - run) / 2 : step * 0.4;
  const at = (along: number) =>
    vertical
      ? { x: bar.x + (bar.width - s) / 2, y: bar.y + along }
      : { x: bar.x + along, y: bar.y + (bar.height - s) / 2 };
  return (
    <>
      {apps.map((app, index) => {
        const p = at(first + index * step + (step - s) / 2);
        return <AppIcon key={app} app={app} x={p.x} y={p.y} s={s} ink={ink} />;
      })}
    </>
  );
}

/**
 * One bar. Windows 11 centres its buttons (Start first) with the clock at the
 * far end; a Linux top bar is GNOME's (clock in the middle), any other Linux
 * panel or dock lines its launchers up from the start.
 */
function Bar(props: { bar: PreviewBar; linux: boolean; look: TaskbarLook; clock: ReturnType<typeof useClock> }) {
  const { bar, linux, look, clock } = props;
  const vertical = bar.edge === "left" || bar.edge === "right";
  const gnomeTop = linux && bar.edge === "top";
  const light = !linux && look.light;
  return (
    <g className={`st-preview-bar is-${bar.edge}`}>
      <rect
        x={bar.x}
        y={bar.y}
        width={bar.width}
        height={bar.height}
        fill={gnomeTop ? "#000" : light ? "rgba(243, 243, 243, 0.82)" : "rgba(32, 32, 32, 0.78)"}
      />
      <rect
        x={vertical ? (bar.edge === "left" ? bar.x + bar.width - 1 : bar.x) : bar.x}
        y={vertical ? bar.y : bar.edge === "top" ? bar.y + bar.height - 1 : bar.y}
        width={vertical ? 1 : bar.width}
        height={vertical ? bar.height : 1}
        fill={light ? "rgba(0, 0, 0, 0.08)" : "rgba(255, 255, 255, 0.1)"}
      />
      {gnomeTop ? (
        <GnomeTopBar bar={bar} clock={clock} />
      ) : !linux && !vertical ? (
        <WindowsBar bar={bar} look={look} clock={clock} />
      ) : (
        <IconRow bar={bar} linux={linux} ink={light ? "#1b1b1b" : "#e6e6e6"} />
      )}
    </g>
  );
}

export function PreviewTaskbars(props: { screen: Size; usable: Usable; linux: boolean; look?: TaskbarLook }) {
  const clock = useClock(props.look?.locale);
  const bars = previewBars(props.screen, props.usable);
  if (bars.length === 0) return null;
  const look = props.look ?? DEFAULT_TASKBAR;
  const percent = (value: number, of: number) => `${(100 * value) / of}%`;
  return (
    <>
      {bars.map((bar) =>
        props.linux && bar.edge === "top" ? null : (
          <span
            key={bar.edge}
            className="st-preview-bar-glass"
            style={{
              left: percent(bar.x, props.screen.width),
              top: percent(bar.y, props.screen.height),
              width: percent(bar.width, props.screen.width),
              height: percent(bar.height, props.screen.height),
            }}
          />
        ),
      )}
      <svg
        className="st-island-taskbars"
        viewBox={`0 0 ${props.screen.width} ${props.screen.height}`}
        preserveAspectRatio="none"
        aria-hidden="true"
      >
        <defs>
          <linearGradient id="st-tb-start" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0" stopColor="#6ad1ff" />
            <stop offset="1" stopColor="#0a74da" />
          </linearGradient>
          <linearGradient id="st-tb-browser" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0" stopColor="#38c6f4" />
            <stop offset="1" stopColor="#1559c9" />
          </linearGradient>
        </defs>
        {bars.map((bar) => (
          <Bar key={bar.edge} bar={bar} linux={props.linux} look={look} clock={clock} />
        ))}
      </svg>
    </>
  );
}
