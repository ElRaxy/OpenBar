// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors
import { describe, expect, it } from "vitest";
import { desktopLookFrom, wallpaperLayout } from "./desktopLook";

const picture = "data:image/jpeg;base64,/9j/4AAQ";

describe("desktopLookFrom", () => {
  it("keeps what Windows reported", () => {
    expect(
      desktopLookFrom({
        wallpaper: picture,
        fit: "tile",
        color: "#0078D7",
        taskbarAlign: "left",
        lightTaskbar: true,
        search: "label",
        locale: "pl-PL",
      }),
    ).toEqual({
      wallpaper: picture,
      fit: "tile",
      color: "#0078D7",
      taskbarAlign: "left",
      lightTaskbar: true,
      search: "label",
      locale: "pl-PL",
    });
  });

  it("keeps only a locale Intl can read", () => {
    expect(desktopLookFrom({ color: "#000000", locale: "en-gb" })?.locale).toBe("en-GB");
    for (const locale of ["", "not a locale!", 42, null])
      expect(desktopLookFrom({ color: "#000000", locale })?.locale).toBeNull();
  });

  it("draws only pictures, never another kind of URL", () => {
    for (const wallpaper of ["data:text/html;base64,PHNjcmlwdD4=", "javascript:alert(1)", "https://example.com/a.jpg"])
      expect(desktopLookFrom({ wallpaper, color: "#000000" })?.wallpaper).toBeNull();
    expect(desktopLookFrom({ wallpaper: picture, color: "red; background:url(x)" })?.color).toBeNull();
  });

  it("reads unknown values as Windows 11's defaults", () => {
    expect(desktopLookFrom({ wallpaper: picture, fit: "zoom", taskbarAlign: "middle", search: "big" })).toMatchObject({
      fit: "fill",
      taskbarAlign: "center",
      lightTaskbar: false,
      search: "box",
      locale: null,
    });
  });

  it("is nothing when there is neither a picture nor a colour", () => {
    expect(desktopLookFrom(null)).toBeNull();
    expect(desktopLookFrom("wallpaper")).toBeNull();
    expect(desktopLookFrom({ fit: "fill" })).toBeNull();
  });

  it("keeps a solid colour desktop", () => {
    expect(desktopLookFrom({ wallpaper: null, color: "#1e1e1e" })).toMatchObject({ wallpaper: null, color: "#1e1e1e" });
  });
});

describe("wallpaperLayout", () => {
  const screen = { width: 1920, height: 1080 };

  it("fills, fits and stretches as Windows does", () => {
    expect(wallpaperLayout("fill", null, screen, 1).size).toBe("cover");
    expect(wallpaperLayout("span", null, screen, 1).size).toBe("cover");
    expect(wallpaperLayout("fit", null, screen, 1).size).toBe("contain");
    expect(wallpaperLayout("stretch", null, screen, 1).size).toBe("100% 100%");
  });

  it("keeps a tiled or centred picture at its pixel size against the screen's", () => {
    // A 960 × 540 picture on a 1920 × 1080 screen at 100 % covers a quarter of it, at 200 % half as much again.
    expect(wallpaperLayout("tile", { width: 960, height: 540 }, screen, 1)).toEqual({
      size: "50% 50%",
      repeat: "repeat",
      position: "left top",
    });
    expect(wallpaperLayout("center", { width: 960, height: 540 }, screen, 2)).toEqual({
      size: "25% 25%",
      repeat: "no-repeat",
      position: "center",
    });
    expect(wallpaperLayout("tile", null, screen, 1).size).toBe("auto");
  });
});
