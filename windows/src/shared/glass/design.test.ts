// SPDX-License-Identifier: GPL-3.0-or-later
import { describe, expect, it } from "vitest";
import { engineOf } from "./design";
import { pointerSpot } from "./pointer";

describe("engineOf", () => {
  it("tells WebView2 (Chromium) from WebKitGTK", () => {
    expect(
      engineOf(
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0",
      ),
    ).toBe("chromium");
    expect(
      engineOf("Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"),
    ).toBe("webkit");
  });
});

describe("pointerSpot", () => {
  const rect = { left: 100, top: 50, width: 200, height: 100 };
  it("puts the bloom where the pointer is, in percent of the pane", () => {
    expect(pointerSpot(rect, 150, 75)).toEqual({ px: "25%", py: "25%" });
  });
  it("keeps a pointer just outside the pane near its edge", () => {
    expect(pointerSpot(rect, 0, 500)).toEqual({ px: "-20%", py: "120%" });
  });
  it("centres on a pane with no size", () => {
    expect(pointerSpot({ left: 0, top: 0, width: 0, height: 0 }, 10, 10)).toEqual({ px: "50%", py: "50%" });
  });
});
