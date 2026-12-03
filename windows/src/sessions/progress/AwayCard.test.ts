// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// #382: Click to open means a click alone once the island may not open by
// itself for the sessions; the away card then comes as a notice.

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { useIsland } from "../../island/store";
import { useSessions } from "../store";
import { CLOSE_AFTER, presentAway } from "./AwayCard";

const island = useIsland.getState();
const sessions = useSessions.getState();
const line = { id: "s", outcome: "finished" as const, files: 1, added: 3, removed: 0 };

function arrange(autoExpand: boolean, shellMode: "island" | "taskbar" = "island", openOnAsk = false) {
  useIsland.setState(
    { ...island, settings: { ...island.settings, opening: "click", shellMode, taskbarOpenOnSessionAsk: openOnAsk } },
    true,
  );
  useSessions.setState(
    {
      ...sessions,
      prefs: { ...sessions.prefs, autoExpand },
      snapshot: {
        ...sessions.snapshot,
        sessions: [{ id: "s", provider: "claude", project: "app", name: "app" } as never],
      },
    },
    true,
  );
}

describe("away card arrival (#382)", () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  it("opens the island on the card while sessions may open it by themselves", () => {
    arrange(true);
    presentAway([line], 100);
    expect(useIsland.getState()).toMatchObject({ expanded: true, selected: "sessions" });
    expect(useSessions.getState().away).toMatchObject({ since: 100 });
  });

  it("set not to, leaves the island closed and says so in a notice", () => {
    arrange(false);
    presentAway([line], 100);
    const state = useIsland.getState();
    expect(state.expanded).toBe(false);
    expect(state.notice).toMatchObject({ kind: "sessions", opens: "sessions", detail: "app" });
    expect(useSessions.getState().away).toMatchObject({ since: 100 });
  });

  it("a click on the notice opens the island on the waiting card", () => {
    arrange(false);
    presentAway([line], 100);
    useIsland.getState().clickClosed();
    expect(useIsland.getState()).toMatchObject({ expanded: true, selected: "sessions" });
    vi.advanceTimersByTime(CLOSE_AFTER * 1000);
    expect(useSessions.getState().away).toMatchObject({ since: 100 });
  });

  it("an unseen card goes when it would have closed on screen", () => {
    arrange(false);
    presentAway([line], 100);
    vi.advanceTimersByTime(CLOSE_AFTER * 1000 - 1);
    expect(useSessions.getState().away).not.toBeNull();
    vi.advanceTimersByTime(1);
    expect(useSessions.getState().away).toBeNull();
    expect(useIsland.getState().expanded).toBe(false);
  });

  it("the taskbar widget follows its own switch", () => {
    arrange(true, "taskbar", false);
    presentAway([line], 100);
    expect(useIsland.getState().expanded).toBe(false);
    arrange(false, "taskbar", true);
    presentAway([line], 200);
    expect(useIsland.getState()).toMatchObject({ expanded: true, selected: "sessions" });
  });
});
