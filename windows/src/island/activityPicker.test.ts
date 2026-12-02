// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
import { beforeEach, describe, expect, it, vi } from "vitest";
import { activityPickerLayout, activitySize } from "./geometry";
import {
  compactActivities,
  geometryOf,
  presentation,
  showsTaskbarActivityPicker,
  useIsland,
  visibleActivity,
} from "./store";

const initial = useIsland.getState();
beforeEach(() => useIsland.setState(initial, true));
const simultaneous = () => {
  const state = useIsland.getState();
  state.setActivity("sessions", { wing: 44, opens: "sessions" });
  state.setActivity("music", { wing: 56, capsuleContent: 56, opens: "music" });
  return useIsland.getState();
};

describe("compact activity picker", () => {
  it("keeps an explicitly opened taskbar picker through permission notices and foreground changes", () => {
    simultaneous().selectCompactActivity("sessions");
    useIsland
      .getState()
      .showNotice({ id: "permission", kind: "sessions", title: "Permission", priority: 2, duration: 6 });
    useIsland.setState({ attentionFullscreen: true, hoverSuppressed: true });
    expect(showsTaskbarActivityPicker(useIsland.getState())).toBe(true);
    useIsland.getState().selectCompactActivity("music");
    expect(showsTaskbarActivityPicker(useIsland.getState())).toBe(true);
    useIsland.getState().open("music");
    expect(showsTaskbarActivityPicker(useIsland.getState())).toBe(false);
    expect(useIsland.getState()).toMatchObject({ expanded: true, selected: "music", notice: null });
  });
  it("opens the picker first when music and sessions coexist, then opens the chosen full page", () => {
    simultaneous();
    expect(useIsland.getState().activateActivity("sessions")).toBe(false);
    let state = useIsland.getState();
    expect(state.expanded).toBe(false);
    const before = presentation(state, geometryOf(state));
    expect(before.kind).toBe("picker");
    state.selectCompactActivity("music");
    state = useIsland.getState();
    expect(presentation(state, geometryOf(state)).size).toEqual(before.size);
    expect(state.pickedActivity).toBe("music");
    expect(state.activateActivity("music")).toBe(true);
    expect(useIsland.getState()).toMatchObject({ expanded: true, selected: "music", activityPickerOpen: false });
  });
  it("shows the choices as soon as the pointer is on the island, as on the Mac", () => {
    vi.useFakeTimers();
    simultaneous();
    useIsland.setState((s) => ({ autoPresentAllowed: true, settings: { ...s.settings, opening: "hoverExpand" } }));
    useIsland.getState().pointerEnter();
    let state = useIsland.getState();
    expect(presentation(state, geometryOf(state)).kind).toBe("picker");
    vi.advanceTimersByTime(1000);
    state = useIsland.getState();
    // Hovering never opens a page while there is a choice to make.
    expect(presentation(state, geometryOf(state)).kind).toBe("picker");
    expect(state.expanded).toBe(false);
    state.pointerExit();
    expect(presentation(useIsland.getState(), geometryOf(state)).kind).toBe("activity");
    vi.useRealTimers();
  });
  it("switches the strip from a choice and opens only from the strip", () => {
    simultaneous();
    useIsland.getState().pointerEnter();
    const shown = visibleActivity(useIsland.getState());
    const other = compactActivities(useIsland.getState()).find((id) => id !== shown)!;
    useIsland.getState().selectCompactActivity(other);
    let state = useIsland.getState();
    expect(visibleActivity(state)).toBe(other);
    expect(state.expanded).toBe(false);
    expect(presentation(state, geometryOf(state)).kind).toBe("picker");
    // The strip opens what it shows.
    expect(state.activateActivity(other)).toBe(true);
    state = useIsland.getState();
    expect(state.expanded).toBe(true);
    expect(state.selected).toBe(state.activities[other]!.opens);
  });
  it("keeps ordinary opening with a single activity and ignores the microphone as a choice", () => {
    const state = useIsland.getState();
    state.setActivity("microphone", { wing: 54, opens: "sessions" });
    state.setActivity("sessions", { wing: 44, opens: "sessions" });
    expect(compactActivities(useIsland.getState())).toEqual(["sessions"]);
    expect(state.activateActivity("sessions")).toBe(true);
    expect(useIsland.getState().selected).toBe("sessions");
  });
  it("cancels automatic opening when a second activity arrives during the hover delay", () => {
    vi.useFakeTimers();
    useIsland.setState((s) => ({ autoPresentAllowed: true, settings: { ...s.settings, opening: "hoverExpand" } }));
    const state = useIsland.getState();
    state.setActivity("sessions", { wing: 44, opens: "sessions" });
    state.pointerEnter();
    state.setActivity("music", { wing: 56, opens: "music" });
    vi.advanceTimersByTime(1000);
    const current = useIsland.getState();
    // The second activity turns the hover into a choice instead of opening the first one's page.
    expect(presentation(current, geometryOf(current)).kind).toBe("picker");
    expect(current.expanded).toBe(false);
    state.pointerExit();
    vi.useRealTimers();
  });
  it("hides when an activity ends and never retains a vanished selection", () => {
    simultaneous().selectCompactActivity("music");
    useIsland.getState().setActivity("music", null);
    const state = useIsland.getState();
    expect(state.pickedActivity).toBeNull();
    expect(state.activityPickerOpen).toBe(false);
    expect(presentation(state, geometryOf(state)).kind).toBe("activity");
  });
  it("omits disabled sections and stays dismissed until the pointer leaves", () => {
    simultaneous().activateActivity("sessions");
    useIsland.setState({ inside: true });
    useIsland.getState().dismissActivityPicker();
    let state = useIsland.getState();
    expect(presentation(state, geometryOf(state)).kind).toBe("activity");
    state.pointerExit();
    useIsland.setState((s) => ({ settings: { ...s.settings, hiddenModules: ["music"] } }));
    state = useIsland.getState();
    expect(compactActivities(state)).toEqual(["sessions"]);
  });
  it("keeps all rows inside both silhouettes, including the widest contour settings", () => {
    simultaneous();
    for (const silhouette of ["notch", "capsule"] as const)
      for (const roundness of [0, 100, 200])
        for (const shoulderWidth of [0, 100, 300]) {
          const state = useIsland.getState();
          const geometry = geometryOf({
            ...state,
            settings: { ...state.settings, silhouette, roundness, shoulderWidth },
          });
          const strips = compactActivities(state).map((id) =>
            activitySize(geometry, state.activities[id]!.wing, state.activities[id]!.capsuleContent),
          );
          const layout = activityPickerLayout(geometry, strips);
          expect(layout.size.width - 2 * layout.horizontal).toBeGreaterThanOrEqual(
            Math.max(...strips.map((s) => s.width)),
          );
          expect(layout.size.height - layout.headerHeight).toBeGreaterThanOrEqual(56);
          expect(layout.columns).toBe(2);
        }
  });
});

describe("the hover pulse in click-to-open mode", () => {
  it("swells the sessions strip under the pointer even while the island may not open by itself", () => {
    const state = useIsland.getState();
    state.setActivity("sessions", { wing: 44, opens: "sessions" });
    // Windows holds automatic opening back while the agent's terminal is in front (canAutoPresent).
    useIsland.setState((s) => ({ autoPresentAllowed: false, settings: { ...s.settings, opening: "click" } }));
    useIsland.getState().pointerEnter();
    const after = useIsland.getState();
    expect(after.hoverEmphasized).toBe(true);
    expect(after.expanded).toBe(false);
    const g = geometryOf(after);
    expect(presentation(after, g).size.width).toBeGreaterThan(activitySize(g, 44).width);
  });
});
