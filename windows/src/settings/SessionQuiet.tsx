// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// Folders whose sessions are muted or hidden, and quiet hours (#310).

import { MinusCircle } from "lucide-react";
import { useState } from "react";
import { getLanguage, useLocale } from "../i18n";
import type { QuietFolder, SessionPrefs } from "../shared/prefs";
import { withFolder } from "../sessions/quiet";
import { S as SessionStrings } from "../sessions/strings";
import { Select } from "./Select";
import { T } from "./strings";
import { Button, SubRow, Toggle } from "./ui";

/** Every half hour, plus a time typed into the file by hand. */
function timeOptions(current: string) {
  const times: string[] = [];
  for (let minutes = 0; minutes < 24 * 60; minutes += 30) {
    times.push(`${String(Math.floor(minutes / 60)).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`);
  }
  if (!times.includes(current)) times.push(current);
  return times.sort().map((value) => ({ value, label: value }));
}

/** Monday first, as a week reads; the numbers are `Date.getDay()`'s. */
const WEEK = [1, 2, 3, 4, 5, 6, 0];

function dayName(day: number) {
  // 2024-01-07 was a Sunday.
  return new Date(2024, 0, 7 + day).toLocaleDateString(getLanguage(), { weekday: "short" });
}

export function SessionQuiet({
  prefs,
  set,
}: {
  prefs: SessionPrefs;
  set: <K extends keyof SessionPrefs>(key: K, value: SessionPrefs[K]) => void;
}) {
  useLocale();
  const S = T.sessions;
  const [draft, setDraft] = useState("");
  const folders = prefs.quietFolders;
  const modes = [
    { value: "mute", label: SessionStrings.quietMute },
    { value: "hide", label: SessionStrings.quietHide },
  ];
  const add = () => {
    const path = draft.trim();
    if (!path) return;
    set("quietFolders", withFolder(folders, { path, mode: "mute" }));
    setDraft("");
  };
  const change = (folder: QuietFolder, patch: Partial<QuietFolder> | null) =>
    set(
      "quietFolders",
      patch ? folders.map((f) => (f === folder ? { ...f, ...patch } : f)) : folders.filter((f) => f !== folder),
    );
  const toggleDay = (day: number) =>
    set(
      "quietDays",
      (prefs.quietDays.includes(day) ? prefs.quietDays.filter((d) => d !== day) : [...prefs.quietDays, day]).sort(),
    );
  return (
    <>
      <section className="st-session-sounds" aria-label={S.quietFolders}>
        <h3 className="st-group-title">{S.quietFolders}</h3>
        <p className="st-card-caption">{S.quietFoldersCaption}</p>
        {folders.length === 0 ? <p className="st-card-caption">{S.quietFoldersEmpty}</p> : null}
        {folders.map((folder) => (
          <div key={`${folder.remote ?? ""}\n${folder.path}`} className="st-quiet-folder">
            <span className="st-quiet-path" title={folder.path}>
              {folder.remote ? <b>{folder.remote}</b> : null}
              {folder.path}
            </span>
            <Select<string>
              label={`${S.quietFolders}: ${folder.path}`}
              value={folder.mode}
              options={modes}
              onChange={(mode) => change(folder, { mode: mode === "hide" ? "hide" : "mute" })}
            />
            <button
              type="button"
              className="st-account-icon"
              title={S.quietRemove}
              aria-label={`${S.quietRemove}: ${folder.path}`}
              onClick={() => change(folder, null)}
            >
              <MinusCircle size={14} />
            </button>
          </div>
        ))}
        <SubRow title={S.quietAddFolder}>
          <input
            className="ag-st-input st-remote-input"
            type="text"
            value={draft}
            placeholder={S.quietFolderPlaceholder}
            aria-label={S.quietFolderPlaceholder}
            spellCheck={false}
            onChange={(e) => setDraft(e.target.value)}
            onKeyDown={(e) => e.key === "Enter" && add()}
          />
          <Button onClick={add} disabled={!draft.trim()}>
            {S.quietAddFolder}
          </Button>
        </SubRow>
      </section>
      <section className="st-session-sounds" aria-label={S.quietHours}>
        <h3 className="st-group-title">{S.quietHours}</h3>
        <p className="st-card-caption">{S.quietHoursCaption}</p>
        <SubRow title={S.quietHours}>
          <Toggle label={S.quietHours} checked={prefs.quietHours} onChange={(value) => set("quietHours", value)} />
        </SubRow>
        {prefs.quietHours ? (
          <>
            <SubRow title={S.quietFrom}>
              <Select<string>
                label={S.quietFrom}
                value={prefs.quietFrom}
                options={timeOptions(prefs.quietFrom)}
                onChange={(value) => set("quietFrom", value)}
              />
            </SubRow>
            <SubRow title={S.quietTo}>
              <Select<string>
                label={S.quietTo}
                value={prefs.quietTo}
                options={timeOptions(prefs.quietTo)}
                onChange={(value) => set("quietTo", value)}
              />
            </SubRow>
            <SubRow title={S.quietDays}>
              <div className="st-quiet-days" role="group" aria-label={S.quietDays}>
                {WEEK.map((day) => (
                  <button
                    key={day}
                    type="button"
                    aria-pressed={prefs.quietDays.includes(day)}
                    onClick={() => toggleDay(day)}
                  >
                    {dayName(day)}
                  </button>
                ))}
              </div>
            </SubRow>
            <SubRow title={S.quietAsksThrough} caption={S.quietAsksThroughCaption}>
              <Toggle
                label={S.quietAsksThrough}
                checked={prefs.quietAsksThrough}
                onChange={(value) => set("quietAsksThrough", value)}
              />
            </SubRow>
            <SubRow title={S.quietFocus} caption={S.quietFocusCaption}>
              <Toggle label={S.quietFocus} checked={prefs.quietFocus} onChange={(value) => set("quietFocus", value)} />
            </SubRow>
          </>
        ) : null}
      </section>
    </>
  );
}
