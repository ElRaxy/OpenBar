// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// The words of the team views (#311), from the catalogs.

import { t, tf } from "../../i18n";

/** A format split around its one name, so the name can be drawn apart. */
function around(key: "windows.sessions.teamAsker"): [string, string] {
  const [before = "", after = ""] = tf(key, "\u0000").split("\u0000");
  return [before, after];
}

export const TS = {
  get team() {
    return t("windows.sessions.teamTitle");
  },
  get tasks() {
    return t("windows.sessions.teamTasksTitle");
  },
  get working() {
    return t("windows.sessions.teamWorking");
  },
  get idle() {
    return t("windows.sessions.teamIdle");
  },
  get waiting() {
    return t("windows.sessions.teamWaiting");
  },
  get failed() {
    return t("windows.sessions.teamFailed");
  },
  get shutDown() {
    return t("windows.sessions.teamShutDown");
  },
  teamTasks: (done: number, total: number) => tf("windows.sessions.teamTasks", String(done), String(total)),
  teamMembers: (n: number) => (n === 1 ? t("windows.sessions.teamOne") : tf("windows.sessions.teamMany", String(n))),
  asks: (tool: string) => tf("windows.sessions.teamAsks", tool),
  get failedDetail() {
    return t("windows.sessions.teamFailedDetail");
  },
  get shutDownDetail() {
    return t("windows.sessions.teamShutDownDetail");
  },
  get free() {
    return t("windows.sessions.teamFree");
  },
  get onIt() {
    return t("windows.sessions.teamBusy");
  },
  /** "researcher asks": the words before and after the name. */
  asker: () => around("windows.sessions.teamAsker"),
  wantsToRun: (name: string, what: string) => tf("windows.sessions.teamWantsToRun", name, what),
  get answerInLead() {
    return t("windows.sessions.teamAnswerInLead");
  },
  get replyLeadOnly() {
    return t("windows.sessions.teamReplyLeadOnly");
  },
  replyTo: (name: string) => tf("windows.sessions.teamReplyTo", name),
  openPane: (name: string) => tf("windows.sessions.teamOpenPane", name),
  get replyFailed() {
    return t("windows.sessions.teamReplyFailed");
  },
  get send() {
    return t("windows.sessions.teamSend");
  },
  get unowned() {
    return t("windows.sessions.teamUnowned");
  },
};
