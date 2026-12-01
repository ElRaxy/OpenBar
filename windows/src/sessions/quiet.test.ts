// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

import { describe, expect, it } from "vitest";
import { DEFAULT_SESSION_PREFS, type QuietFolder } from "../shared/prefs";
import { presentedSnapshot } from "./presentation";
import { folderOf, inQuietHours, mayInterrupt, minutesOf, quietNow, ruleFor, withFolder, withoutFolder } from "./quiet";
import type { Session, Snapshot } from "./types";

const night = {
  ...DEFAULT_SESSION_PREFS,
  quietHours: true,
  quietFrom: "22:00",
  quietTo: "08:00",
  quietDays: [0, 1, 2, 3, 4, 5, 6],
};
// Local wall-clock times: 2026-03-27 is a Friday, the 28th a Saturday.
const at = (day: number, hour: number, minute = 0, month = 2) => new Date(2026, month, day, hour, minute);

describe("quiet hours", () => {
  it("reads HH:MM and nothing else", () => {
    expect(minutesOf("22:30")).toBe(1350);
    expect(minutesOf("8:05")).toBe(485);
    for (const bad of ["", "24:00", "12:60", "noon", "12", "12:5"]) expect(minutesOf(bad)).toBeNull();
  });

  it("is off unless switched on", () => {
    expect(inQuietHours({ ...night, quietHours: false }, at(27, 23))).toBe(false);
  });

  it("runs across midnight", () => {
    expect(inQuietHours(night, at(27, 21, 59))).toBe(false);
    expect(inQuietHours(night, at(27, 22))).toBe(true);
    expect(inQuietHours(night, at(27, 23, 59))).toBe(true);
    expect(inQuietHours(night, at(28, 0))).toBe(true);
    expect(inQuietHours(night, at(28, 7, 59))).toBe(true);
    expect(inQuietHours(night, at(28, 8))).toBe(false);
  });

  it("stays within a day when it does not cross midnight", () => {
    const nap = { ...night, quietFrom: "13:00", quietTo: "15:30" };
    expect(inQuietHours(nap, at(27, 12, 59))).toBe(false);
    expect(inQuietHours(nap, at(27, 13))).toBe(true);
    expect(inQuietHours(nap, at(27, 15, 29))).toBe(true);
    expect(inQuietHours(nap, at(27, 15, 30))).toBe(false);
  });

  it("belongs to the day it starts: Friday night runs into Saturday morning", () => {
    const fridays = { ...night, quietDays: [5] };
    expect(inQuietHours(fridays, at(27, 23))).toBe(true);
    expect(inQuietHours(fridays, at(28, 3))).toBe(true);
    expect(inQuietHours(fridays, at(28, 23))).toBe(false);
    expect(inQuietHours(fridays, at(27, 3))).toBe(false);
    // Thursday night does not count, Friday's morning is its end.
    expect(inQuietHours(fridays, at(26, 23))).toBe(false);
  });

  it("no days chosen means never", () => {
    expect(inQuietHours({ ...night, quietDays: [] }, at(27, 23))).toBe(false);
  });

  it("equal times are no period at all", () => {
    expect(inQuietHours({ ...night, quietFrom: "10:00", quietTo: "10:00" }, at(27, 10))).toBe(false);
  });

  it("follows the wall clock over the night clocks change", () => {
    // Europe's change falls on the last Sunday of March and October: the
    // clock reads the same hours whether that night has 23 or 25 of them.
    for (const [month, day] of [
      [2, 29],
      [9, 25],
    ]) {
      expect(inQuietHours(night, new Date(2026, month, day, 1, 30))).toBe(true);
      expect(inQuietHours(night, new Date(2026, month, day, 7, 59))).toBe(true);
      expect(inQuietHours(night, new Date(2026, month, day, 8, 0))).toBe(false);
      expect(inQuietHours(night, new Date(2026, month, day, 21, 59))).toBe(false);
      expect(inQuietHours(night, new Date(2026, month, day, 22, 0))).toBe(true);
    }
  });

  it("Focus counts only where asked and only while quiet hours are on", () => {
    const day = at(27, 12);
    expect(quietNow(night, day, true)).toBe(false);
    expect(quietNow({ ...night, quietFocus: true }, day, true)).toBe(true);
    expect(quietNow({ ...night, quietFocus: true }, day, false)).toBe(false);
    expect(quietNow({ ...night, quietFocus: true }, day, null)).toBe(false);
    expect(quietNow({ ...night, quietHours: false, quietFocus: true }, day, true)).toBe(false);
  });

  it("lets a permission ask through while the option is on, nothing else", () => {
    const late = at(27, 23);
    const kinds = ["permission", "question", "finished", "error", "limit", "started"] as const;
    for (const kind of kinds) {
      expect(mayInterrupt({ ...night, quietAsksThrough: true }, late, null, kind)).toBe(kind === "permission");
      expect(mayInterrupt({ ...night, quietAsksThrough: false }, late, null, kind)).toBe(false);
      expect(mayInterrupt(night, at(27, 12), null, kind)).toBe(true);
    }
  });
});

describe("folders", () => {
  it("names a session's project, a worktree as its repository", () => {
    expect(folderOf({ cwd: "/work/app/src" })).toEqual({ path: "/work/app/src", mode: "mute" });
    expect(folderOf({ cwd: "/work/app/.claude/worktrees/fix-login/src" }).path).toBe("/work/app");
    expect(folderOf({ cwd: "C:\\Code\\App\\.openbar\\worktrees\\x" }).path).toBe("C:/Code/App");
    expect(folderOf({ cwd: "/work/app/", remote: "devbox" })).toEqual({
      path: "/work/app",
      remote: "devbox",
      mode: "mute",
    });
  });

  it("keeps one rule for a folder and a host", () => {
    const a: QuietFolder = { path: "/work/app", mode: "mute" };
    const list = withFolder([], a);
    expect(withFolder(list, { path: "/work/app/", mode: "hide" })).toEqual([{ path: "/work/app", mode: "hide" }]);
    expect(withFolder(list, { path: "/work/app", remote: "devbox", mode: "mute" })).toHaveLength(2);
    expect(ruleFor(list, { path: "/WORK/app/", mode: "mute" })).toBeDefined();
    expect(ruleFor(list, { path: "/work/app", remote: "devbox", mode: "mute" })).toBeUndefined();
    expect(withoutFolder(list, a)).toEqual([]);
  });
});

describe("hidden sessions", () => {
  const row = (id: string, quiet?: Session["quiet"]) => ({ id, phase: "idle", quiet }) as unknown as Session;
  const snapshot = (sessions: Session[]) =>
    ({ sessions, counts: { working: 0, workingCodex: 0, waiting: 0, finished: 0 } }) as unknown as Snapshot;

  it("leave the list unless asked for, and keep the same snapshot when none is hidden", () => {
    const plain = snapshot([row("a"), row("b", { mode: "mute", byFolder: false })]);
    expect(presentedSnapshot({ snapshot: plain, autoAllow: {} })).toBe(plain);
    const some = snapshot([row("a"), row("b", { mode: "hide", byFolder: true })]);
    const auto = {};
    const listed = presentedSnapshot({ snapshot: some, autoAllow: auto });
    expect(listed.sessions.map((s) => s.id)).toEqual(["a"]);
    expect(presentedSnapshot({ snapshot: some, autoAllow: auto })).toBe(listed);
    expect(presentedSnapshot({ snapshot: some, autoAllow: auto, showHidden: true }).sessions).toHaveLength(2);
  });
});
