// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { renderToStaticMarkup } from "react-dom/server";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { demoSnapshot } from "./demo";
import { activityText } from "./format";
import { CompactControl, createHold, HOLD_MS, StopButton, StopNote, StoppedMark, useHold } from "./StopCompact";
import type { Session } from "./types";

const session = (over: Partial<Session> = {}): Session => ({
  ...demoSnapshot().sessions[0]!,
  permission: undefined,
  phase: "generating",
  provider: "claude",
  ...over,
});

beforeEach(() => vi.useFakeTimers());
afterEach(() => vi.useRealTimers());

describe("holding to stop", () => {
  it("fires only after the hold, and never on a click or an early release", () => {
    const done = vi.fn();
    const held: boolean[] = [];
    const hold = createHold(HOLD_MS, (on) => held.push(on), done);
    hold.start();
    vi.advanceTimersByTime(HOLD_MS - 1);
    expect(done).not.toHaveBeenCalled();
    hold.cancel();
    vi.advanceTimersByTime(HOLD_MS * 2);
    expect(done).not.toHaveBeenCalled();
    expect(held).toEqual([true, false]);
    hold.start();
    vi.advanceTimersByTime(HOLD_MS);
    expect(done).toHaveBeenCalledTimes(1);
    expect(held.at(-1)).toBe(false);
  });

  it("stops at once on a screen reader's Invoke, never on a pointer's click", () => {
    const done = vi.fn();
    let bind: ReturnType<typeof useHold>["bind"] | undefined;
    function Probe() {
      bind = useHold(done).bind;
      return null;
    }
    renderToStaticMarkup(<Probe />);
    const stop = { stopPropagation: vi.fn() };
    bind!.onClick({ ...stop, detail: 1 });
    expect(done).not.toHaveBeenCalled();
    bind!.onClick({ ...stop, detail: 0 });
    expect(done).toHaveBeenCalledTimes(1);
    expect(stop.stopPropagation).toHaveBeenCalledTimes(2);
  });

  it("starts once however often the key repeats", () => {
    const done = vi.fn();
    const hold = createHold(HOLD_MS, () => {}, done);
    hold.start();
    hold.start();
    hold.start();
    vi.advanceTimersByTime(HOLD_MS * 3);
    expect(done).toHaveBeenCalledTimes(1);
  });
});

describe("what the page and the row show", () => {
  it("offers Stop only on a working session the island can stop", () => {
    for (const variant of ["row", "page"] as const) {
      expect(renderToStaticMarkup(<StopButton session={session({ canStop: true })} variant={variant} />)).toContain(
        `s-stop is-${variant}`,
      );
      expect(renderToStaticMarkup(<StopButton session={session()} variant={variant} />)).toBe("");
      expect(
        renderToStaticMarkup(<StopButton session={session({ canStop: true, phase: "idle" })} variant={variant} />),
      ).toBe("");
    }
    expect(renderToStaticMarkup(<StopButton session={session({ canStop: true })} variant="page" />)).toContain(
      "Hold to stop this turn",
    );
  });

  it("says to stop it in its terminal where the island can't press a key", () => {
    expect(renderToStaticMarkup(<StopNote session={session()} />)).toContain("Stop it in its terminal");
    expect(renderToStaticMarkup(<StopNote session={session({ canStop: true })} />)).toBe("");
    expect(renderToStaticMarkup(<StopNote session={session({ phase: "idle" })} />)).toBe("");
    expect(renderToStaticMarkup(<StopNote session={session({ provider: "codex" })} />)).toBe("");
  });

  it("says Stopped by you until the next turn", () => {
    const stopped = session({ phase: "idle", stoppedAt: 100 });
    expect(renderToStaticMarkup(<StoppedMark session={stopped} />)).toContain("Stopped by you");
    expect(activityText(stopped, "other")).toContain("Stopped by you");
    expect(renderToStaticMarkup(<StoppedMark session={session({ stoppedAt: 100 })} />)).toBe("");
    expect(activityText(session({ phase: "idle" }), "other")).not.toContain("Stopped by you");
  });

  it("offers Compact only where the island can type it", () => {
    expect(renderToStaticMarkup(<CompactControl session={session({ canCompact: true, phase: "idle" })} />)).toContain(
      "Compact",
    );
    expect(renderToStaticMarkup(<CompactControl session={session({ phase: "idle" })} />)).toBe("");
  });
});
