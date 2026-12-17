// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// How the person's desktop looks (desktop_look.rs): their wallpaper and how
// Windows lays it out, and their taskbar's alignment, mode and search. The
// Layout preview draws it so the island is shown on their own screen. Away
// from the app (a browser, a failed read) there is nothing, and the preview
// draws a stand-in desktop.

import { invoke } from "@tauri-apps/api/core";
import { create } from "zustand";
import { inTauri } from "../shared/bridge";

/** Windows' "Choose a fit for your desktop image". */
export type WallpaperFit = "fill" | "fit" | "stretch" | "tile" | "center" | "span";
export type TaskbarSearch = "hidden" | "icon" | "box" | "label";

export interface DesktopLook {
  /** The picture, as a data URL; null for a solid colour. */
  wallpaper: string | null;
  fit: WallpaperFit;
  /** The desktop colour, "#rrggbb", around a fitted or centred picture, or alone. */
  color: string | null;
  taskbarAlign: "center" | "left";
  lightTaskbar: boolean;
  search: TaskbarSearch;
  /** Windows' regional format ("pl-PL"), which the taskbar's clock follows; null when unknown. */
  locale: string | null;
}

const FITS: readonly WallpaperFit[] = ["fill", "fit", "stretch", "tile", "center", "span"];
const SEARCH: readonly TaskbarSearch[] = ["hidden", "icon", "box", "label"];

/** Only what the preview can draw safely; anything else reads as no look at all. */
export function desktopLookFrom(raw: unknown): DesktopLook | null {
  if (!raw || typeof raw !== "object") return null;
  const look = raw as Record<string, unknown>;
  const wallpaper =
    typeof look.wallpaper === "string" && /^data:image\/(jpeg|png|bmp|gif|webp);base64,/.test(look.wallpaper)
      ? look.wallpaper
      : null;
  const color = typeof look.color === "string" && /^#[0-9a-f]{6}$/i.test(look.color) ? look.color : null;
  if (!wallpaper && !color) return null;
  return {
    wallpaper,
    fit: FITS.includes(look.fit as WallpaperFit) ? (look.fit as WallpaperFit) : "fill",
    color,
    taskbarAlign: look.taskbarAlign === "left" ? "left" : "center",
    lightTaskbar: look.lightTaskbar === true,
    search: SEARCH.includes(look.search as TaskbarSearch) ? (look.search as TaskbarSearch) : "box",
    locale: localeFrom(look.locale),
  };
}

/** A locale Intl understands, in its canonical spelling, or null. */
function localeFrom(raw: unknown): string | null {
  if (typeof raw !== "string" || !raw) return null;
  try {
    return Intl.getCanonicalLocales(raw)[0] ?? null;
  } catch {
    return null;
  }
}

export const useDesktopLook = create<{ look: DesktopLook | null }>(() => ({ look: null }));

/** Reads the desktop again; the page asks each time it opens, so a new wallpaper shows. */
export function refreshDesktopLook() {
  if (!inTauri) return;
  invoke<unknown>("desktop_look")
    .then((raw) => useDesktopLook.setState({ look: desktopLookFrom(raw) }))
    .catch(() => {
      /* The stand-in desktop stays. */
    });
}

/**
 * The CSS that lays the picture out as Windows does, in the preview's own
 * size. Tiled and centred pictures keep their pixel size against the screen's.
 */
export function wallpaperLayout(
  fit: WallpaperFit,
  picture: { width: number; height: number } | null,
  screen: { width: number; height: number },
  devicePixelRatio: number,
): { size: string; repeat: string; position: string } {
  const natural = () =>
    picture
      ? `${(100 * picture.width) / (screen.width * devicePixelRatio)}% ${(100 * picture.height) / (screen.height * devicePixelRatio)}%`
      : "auto";
  switch (fit) {
    case "fit":
      return { size: "contain", repeat: "no-repeat", position: "center" };
    case "stretch":
      return { size: "100% 100%", repeat: "no-repeat", position: "center" };
    case "tile":
      return { size: natural(), repeat: "repeat", position: "left top" };
    case "center":
      return { size: natural(), repeat: "no-repeat", position: "center" };
    default:
      return { size: "cover", repeat: "no-repeat", position: "center" };
  }
}
