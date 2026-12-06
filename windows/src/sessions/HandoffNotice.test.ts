// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { expect, it } from "vitest";
import { demoSnapshot } from "./demo";
import { finishedDetail } from "./format";
import type { Session } from "./types";

it("says what a finished turn left open after how long it took (#404)", () => {
  const session: Session = { ...demoSnapshot().sessions.find((s) => s.id === "d4")!, phase: "finished" };
  const open = {
    changed: [],
    changedCount: 0,
    added: 0,
    removed: 0,
    checks: [],
    open: [],
    openCount: 2,
    replyRead: false,
  };
  expect(finishedDetail({ ...session, handoff: open }, 240)).toBe("Done after 4m 0s · 2 open");
  expect(finishedDetail({ ...session, handoff: open })).toMatch(/ · 2 open$/);
  expect(finishedDetail({ ...session, handoff: { ...open, openCount: 0 } }, 240)).toBe("Done after 4m 0s");
  expect(finishedDetail({ ...session, handoff: undefined }, 240)).toBe("Done after 4m 0s");
});
