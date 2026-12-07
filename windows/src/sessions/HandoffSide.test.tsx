// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { renderToStaticMarkup } from "react-dom/server";
import { expect, it, vi } from "vitest";
import { edgeLayoutGeometry, makeGeometry, sideThickness } from "../island/geometry";
import { demoSnapshot } from "./demo";
import { FINISHED_TINT, WAITING_TINT } from "./format";
import { SessionsSide } from "./SessionsSide";
import { useSessions } from "./store";
import type { Session } from "./types";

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

const hex = (tint: string) => tint.toLowerCase();

it("gives a finished figure an amber dot when its turn left work open (#404)", () => {
  const geometry = edgeLayoutGeometry(
    makeGeometry({ screen: { width: 1920, height: 1080 }, devicePixelRatio: 1, silhouette: "notch", layout: "compact" })
      .input,
    "right",
  );
  const size = { width: sideThickness(geometry.input.notchHeight ?? 32, 1), height: 300 };
  const finished = { ...demoSnapshot().sessions.find((s) => s.id === "d4")!, phase: "finished" as const };
  const render = (session: Session) => {
    useSessions.setState({ snapshot: { ...demoSnapshot(), sessions: [session] }, autoAllow: {} });
    return renderToStaticMarkup(<SessionsSide geometry={geometry} size={size} />).toLowerCase();
  };
  const open = {
    changed: [],
    changedCount: 0,
    added: 0,
    removed: 0,
    checks: [],
    open: [{ source: "reply" as const }],
    openCount: 1,
    replyRead: false,
  };
  expect(render({ ...finished, handoff: open })).toMatch(
    new RegExp(`side-figure-dot" style="background:${hex(WAITING_TINT)}`),
  );
  expect(render({ ...finished, handoff: undefined })).toMatch(
    new RegExp(`side-figure-dot" style="background:${hex(FINISHED_TINT)}`),
  );
});
