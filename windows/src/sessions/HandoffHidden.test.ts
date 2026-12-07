// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { expect, it } from "vitest";
import { demoSnapshot } from "./demo";
import { presentedSnapshot } from "./presentation";
import { countItems } from "./SessionsStrip";

it("leaves a hidden session's open items out of the strip, as its finished count is (#310, #404)", () => {
  const snapshot = demoSnapshot();
  const d4 = snapshot.sessions.find((s) => s.id === "d4")!;
  const hidden = {
    ...d4,
    phase: "finished" as const,
    quiet: { mode: "hide" as const, byFolder: false },
    handoff: {
      changed: [],
      changedCount: 0,
      added: 0,
      removed: 0,
      checks: [],
      open: [],
      openCount: 2,
      replyRead: false,
    },
  };
  // The service leaves the hidden session out of its counts (models.rs counts, Mode::Hide).
  const counts = { ...snapshot.counts, finished: 0, working: 0, waiting: 0, limited: 0 };
  const presented = presentedSnapshot({ snapshot: { ...snapshot, sessions: [hidden], counts }, autoAllow: {} });
  expect(presented.sessions).toHaveLength(0);
  expect(presented.counts.open ?? 0).toBe(0);
  expect(countItems(presented.counts)).toEqual([]);
});
