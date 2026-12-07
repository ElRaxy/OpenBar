// SPDX-License-Identifier: GPL-3.0-or-later
// What the windows tell the compositor (glass.rs): outlines only in the glass
// design, again when the scale or the backdrop changes, and the backdrop asked
// again on each switch to glass.
import { beforeEach, describe, expect, it, vi } from "vitest";

const tauri = vi.hoisted(() => ({
  invoke: vi.fn((command: string, _args?: unknown) =>
    Promise.resolve(command === "glass_backdrop" ? "native" : undefined),
  ),
  listen: vi.fn(() => Promise.resolve(() => {})),
}));
vi.mock("@tauri-apps/api/core", () => ({ invoke: tauri.invoke }));
vi.mock("@tauri-apps/api/event", () => ({ listen: tauri.listen }));
vi.mock("../bridge", () => ({ inTauri: true }));

const root = {
  dataset: {} as DOMStringMap,
  ownerDocument: { addEventListener: () => {}, documentElement: null as unknown },
};
root.ownerDocument.documentElement = root;
vi.stubGlobal("document", root.ownerDocument);
vi.stubGlobal("navigator", { userAgent: "Mozilla/5.0 Chrome/140.0 Edg/140.0" });
vi.stubGlobal("devicePixelRatio", 1);

const { resendGlass, roundedRectPath, setGlassShapes } = await import("./native");
const { applyDesign } = await import("./design");
const el = root as unknown as HTMLElement;

const sent = () =>
  tauri.invoke.mock.calls
    .filter(([command]) => command === "glass_set_shapes")
    .map(([, args]) => (args as { shapes: unknown[] }).shapes.length);
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));
const panel = { d: roundedRectPath(100, 60, 18), x: 10, y: 20 };

describe("glass outlines sent to the compositor", () => {
  beforeEach(async () => {
    applyDesign("classic", el);
    await settle();
    setGlassShapes("panel", []);
    await settle();
    tauri.invoke.mockClear();
    vi.stubGlobal("devicePixelRatio", 1);
  });

  it("sends an outline once in glass and takes it away in classic", async () => {
    setGlassShapes("panel", [panel]);
    await settle();
    expect(sent()).toEqual([]);
    applyDesign("glass", el);
    await settle();
    // The window follows Transparency effects turned on or off from now on.
    expect(tauri.listen).toHaveBeenCalledWith("glass://backdrop", expect.any(Function));
    setGlassShapes("panel", [panel]);
    await settle();
    expect(sent()).toEqual([1]);
    applyDesign("classic", el);
    await settle();
    expect(sent()).toEqual([1, 0]);
  });

  it("sends the same outlines again on a display of another scale, and when asked to", async () => {
    applyDesign("glass", el);
    setGlassShapes("panel", [panel]);
    await settle();
    expect(sent()).toEqual([1]);
    vi.stubGlobal("devicePixelRatio", 2);
    setGlassShapes("panel", [panel]);
    await settle();
    expect(sent()).toEqual([1, 1]);
    resendGlass();
    await settle();
    expect(sent()).toEqual([1, 1, 1]);
  });

  it("asks who draws the backdrop on each switch to glass", async () => {
    applyDesign("glass", el);
    await settle();
    applyDesign("glass", el);
    await settle();
    applyDesign("classic", el);
    applyDesign("glass", el);
    await settle();
    const asks = tauri.invoke.mock.calls.filter(([command]) => command === "glass_backdrop");
    expect(asks).toHaveLength(2);
    expect(root.dataset.glassBackdrop).toBe("native");
  });

  it("leaves a browser preview's own backdrop alone", async () => {
    root.dataset.glassBackdrop = "css";
    applyDesign("glass", el);
    await settle();
    expect(tauri.invoke.mock.calls.some(([command]) => command === "glass_backdrop")).toBe(false);
    expect(root.dataset.glassBackdrop).toBe("css");
    delete root.dataset.glassBackdrop;
  });
});
