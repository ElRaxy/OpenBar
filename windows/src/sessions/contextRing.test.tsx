// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { renderToStaticMarkup } from "react-dom/server";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { DEFAULT_SESSION_PREFS } from "../shared/prefs";
import { demoSnapshot } from "./demo";
import { useSessions } from "./store";
import { ContextNote, ContextRing, contextFigures, contextLevel, contextShare } from "./progress/ContextRing";
import type { ContextUse, Session } from "./types";

// Server rendering asks Zustand for its initial snapshot; hand it the test state.
vi.mock("./store", async (importOriginal) => {
  const actual = await importOriginal<typeof import("./store")>();
  const store = actual.useSessions;
  return {
    ...actual,
    useSessions: Object.assign(
      (select: (state: ReturnType<typeof store.getState>) => unknown) => select(store.getState()),
      store,
    ),
  };
});

const withContext = (context?: ContextUse): Session => ({ ...demoSnapshot().sessions[0]!, context });

beforeEach(() => {
  useSessions.setState({ prefs: { ...DEFAULT_SESSION_PREFS } });
});

describe("context use", () => {
  it("measures against where it compacts, else the window, and never guesses", () => {
    expect(contextShare({ used: 142_000, limit: 200_000, window: 200_000 })).toBeCloseTo(0.71);
    expect(contextShare({ used: 142_000 })).toBeNull();
    expect(contextShare({ used: 0, limit: 200_000 })).toBeNull();
    expect(contextShare(undefined)).toBeNull();
    expect(contextShare({ used: 250_000, limit: 200_000 })).toBe(1);
  });

  it("turns amber, then red, before the agent compacts", () => {
    expect(contextLevel(0.5)).toBe("ok");
    expect(contextLevel(0.75)).toBe("warn");
    expect(contextLevel(0.89)).toBe("warn");
    expect(contextLevel(0.9)).toBe("danger");
  });

  it("writes the figures as the page shows them", () => {
    expect(contextFigures({ used: 142_000, limit: 200_000 })).toBe("142K / 200K · 71%");
    expect(contextFigures({ used: 16_800, limit: 1_000_000 })).toBe("16K / 1M · 2%");
    expect(contextFigures({ used: 5 })).toBeNull();
  });

  it("draws a ring on the row only where there is a figure and a limit", () => {
    const ring = renderToStaticMarkup(<ContextRing session={withContext({ used: 150_000, limit: 200_000 })} />);
    expect(ring).toContain("p-context is-warn");
    expect(ring).toContain('aria-label="Context 75% full"');
    expect(ring).toContain('stroke-dasharray="0.75 1"');
    expect(renderToStaticMarkup(<ContextRing session={withContext()} />)).toBe("");
    expect(renderToStaticMarkup(<ContextRing session={withContext({ used: 150_000 })} />)).toBe("");
  });

  it("stays out of the way when the switch is off", () => {
    useSessions.setState({ prefs: { ...DEFAULT_SESSION_PREFS, contextUse: false } });
    const session = withContext({ used: 190_000, limit: 200_000 });
    expect(renderToStaticMarkup(<ContextRing session={session} />)).toBe("");
    expect(renderToStaticMarkup(<ContextNote session={session} />)).toBe("");
  });

  it("warns on the page near the limit and says when it last compacted", () => {
    const quiet = renderToStaticMarkup(<ContextNote session={withContext({ used: 100_000, limit: 200_000 })} />);
    expect(quiet).toContain("100K / 200K · 50%");
    expect(quiet).not.toContain("will compact");
    const near = renderToStaticMarkup(
      <ContextNote session={withContext({ used: 190_000, limit: 200_000, compactedAt: Date.now() / 1000 })} />,
    );
    expect(near).toContain("Claude Code will compact this conversation soon");
    expect(near).toContain("Compacted ");
    expect(near).toContain("is-danger");
  });
});
