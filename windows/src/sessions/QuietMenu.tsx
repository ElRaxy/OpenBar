// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// Mute or hide a session or its folder (#310): the entries of its menu on the
// row and on the page, the marks that say so, and the list's "3 hidden".

import { Bell, BellOff, Eye, EyeOff, FolderX, Folder, MoreHorizontal } from "lucide-react";
import { useLocale } from "../i18n";
import { bridge } from "../shared/bridge";
import { MenuButton, type MenuEntry } from "../shared/ui/Menu";
import { setPrefs, type QuietFolder } from "../shared/prefs";
import { folderOf, isHidden, isMuted, ruleFor, withFolder, withoutFolder } from "./quiet";
import { S } from "./strings";
import { useSessions } from "./store";
import type { Session } from "./types";

/** Sets or clears the folder's rule, here and in the prefs file. */
export function setFolderRule(session: Session, mode: QuietFolder["mode"] | null) {
  const target = folderOf(session);
  const current = useSessions.getState().prefs.quietFolders;
  const quietFolders = mode ? withFolder(current, { ...target, mode }) : withoutFolder(current, target);
  useSessions.setState((s) => ({ prefs: { ...s.prefs, quietFolders } }));
  void setPrefs({ sessions: { quietFolders } });
}

/** What the menu of a session offers, by what already holds for it. */
export function quietEntries(session: Session, onHidden?: () => void): MenuEntry[] {
  const rule = ruleFor(useSessions.getState().prefs.quietFolders, folderOf(session))?.mode;
  const own = session.quiet && !session.quiet.byFolder ? session.quiet.mode : null;
  const set = (mode: "mute" | "hide" | null) => {
    void bridge.sessions.quiet(session.id, mode);
    if (mode === "hide") onHidden?.();
  };
  const folder = (mode: QuietFolder["mode"] | null) => {
    setFolderRule(session, mode);
    if (mode === "hide") onHidden?.();
  };
  return [
    own === "mute"
      ? { label: S.quietUnmute, icon: Bell, onSelect: () => set(null) }
      : { label: S.quietMute, icon: BellOff, onSelect: () => set("mute") },
    own === "hide"
      ? { label: S.quietUnhide, icon: Eye, onSelect: () => set(null) }
      : { label: S.quietHide, icon: EyeOff, onSelect: () => set("hide") },
    { kind: "separator" },
    rule === "mute"
      ? { label: S.quietUnmuteFolder, icon: Folder, onSelect: () => folder(null) }
      : { label: S.quietMuteFolder, icon: BellOff, onSelect: () => folder("mute") },
    rule === "hide"
      ? { label: S.quietUnhideFolder, icon: Folder, onSelect: () => folder(null) }
      : { label: S.quietHideFolder, icon: FolderX, onSelect: () => folder("hide") },
  ];
}

/** The button of the row's and the page's menu. */
export function QuietButton({
  session,
  className,
  iconSize = 14,
  onHidden,
}: {
  session: Session;
  className?: string;
  iconSize?: number;
  onHidden?: () => void;
}) {
  useLocale();
  return (
    <MenuButton label={S.quietMenu} className={className ?? "s-more"} entries={() => quietEntries(session, onHidden)}>
      <MoreHorizontal size={iconSize} strokeWidth={2.4} />
    </MenuButton>
  );
}

/** A small mark on a muted or hidden session. */
export function QuietMark({ session }: { session: Session }) {
  useLocale();
  if (!session.quiet) return null;
  const hidden = isHidden(session);
  const label = hidden ? S.quietHidden : session.quiet.byFolder ? S.quietMutedByFolder : S.quietMuted;
  const Icon = hidden ? EyeOff : BellOff;
  return (
    <span
      className="s-quiet-mark"
      title={label}
      role="img"
      aria-label={label}
      data-muted={isMuted(session) || undefined}
    >
      <Icon size={11} strokeWidth={2.4} />
    </span>
  );
}

/** The list's last line: how many sessions are hidden, and the button that shows them. */
export function HiddenFooter() {
  useLocale();
  const count = useSessions((s) => s.snapshot.sessions.filter(isHidden).length);
  const shown = useSessions((s) => s.showHidden);
  if (count === 0) return null;
  return (
    <div className="s-hidden-footer">
      <EyeOff size={12} strokeWidth={2.4} aria-hidden="true" />
      <span>{S.quietHiddenCount(count)}</span>
      <button type="button" className="s-hidden-toggle" onClick={() => useSessions.setState({ showHidden: !shown })}>
        {shown ? S.quietHideAgain : S.quietShowHidden}
      </button>
    </div>
  );
}
