// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { renderToStaticMarkup } from "react-dom/server";
import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("../shared/bridge", () => ({
  inTauri: false,
  bridge: { timer: { now: async () => undefined, wake: async () => {}, onDue: async () => () => {} } },
}));

// Server rendering asks Zustand for its initial snapshot; hand it the test state.
vi.mock("./store", async (importOriginal) => {
  const actual = await importOriginal<typeof import("./store")>();
  const store = actual.useTimer;
  return {
    ...actual,
    useTimer: Object.assign(
      (select: (state: ReturnType<typeof store.getState>) => unknown) => select(store.getState()),
      store,
    ),
  };
});

import * as model from "./model";
import { useTimer } from "./store";
import { timerPage } from "./TimerPage";

const Page = timerPage.Page;
const render = (session: model.TimerSession, now: number) => {
  useTimer.setState({ session, now });
  return renderToStaticMarkup(<Page width={344} height={82} />);
};

beforeEach(() => useTimer.setState({ session: model.IDLE, now: 0 }));

describe("the timer page's ring", () => {
  it("wears a countdown's time left around its button", () => {
    const html = render(model.start(model.IDLE, "timer", 10, 1000), 1300);
    expect(html).toContain('class="tm-round-slot"');
    expect(html).toContain('class="tm-countdown"');
    expect(html).toContain('stroke-dasharray="0.5 1"');
    // A reading it can't use leaves the track alone, with no round-capped dot.
    const empty = render(model.start(model.IDLE, "timer", 10, 0), NaN);
    expect(empty).toContain("tm-countdown-track");
    expect(empty).not.toContain("tm-countdown-left");
  });

  it("keeps the button in its slot with no ring for a stopwatch or a finished phase", () => {
    const watch = render(model.start(model.IDLE, "stopwatch", 1, 0), 30);
    expect(watch).toContain('class="tm-round-slot"');
    expect(watch).not.toContain("tm-countdown");
    const focus = model.start(model.IDLE, "pomodoro", 25, 0);
    const done = model.finishIfDue(focus, 1500)!;
    const next = render(done, 1500);
    expect(next).toContain('class="tm-round"');
    expect(next).not.toContain("tm-countdown");
  });
});
