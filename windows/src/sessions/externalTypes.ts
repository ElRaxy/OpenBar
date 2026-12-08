// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// What the island is sent of `openbar notify` and `openbar ask` (#410;
// external/island.rs View).

export type ExternalLevel = "info" | "success" | "error";

export interface ExternalItem {
  id: string;
  kind: "notice" | "question";
  /** Who sent it: a script, a tool, an agent. */
  source: string;
  /** Left out with Show previews off. */
  title?: string;
  /** Empty with Show previews off. */
  text: string;
  /** Show previews is off: the row names only its source. */
  private: boolean;
  /** The project folder it was filed under. */
  project?: string;
  /** That folder's project name, as its sessions show it. */
  projectName?: string;
  level: ExternalLevel;
  /** A question's choices. */
  options: string[];
  /** The choices are yes and no. */
  yesNo: boolean;
  /** Epoch seconds. */
  at: number;
  /** A question's end, epoch seconds. */
  deadline?: number;
  /** Muted with its folder. */
  quiet?: { mode: "mute" | "hide"; byFolder: boolean };
}
