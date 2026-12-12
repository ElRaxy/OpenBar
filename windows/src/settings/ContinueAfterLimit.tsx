// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// Settings › Sessions › Continue after the limit resets (#511), as
// SessionLimitResumeSettings.swift on the Mac: Off, Ask on each session or
// Always, and the reply Openbar types into the session.

import { useEffect, useState } from "react";
import { t, useLocale } from "../i18n";
import type { ContinueAfterLimit, SessionPrefs } from "../shared/prefs";
import { Select } from "./Select";
import { SubRow } from "./ui";

export function ContinueAfterLimitRows({
  prefs,
  set,
}: {
  prefs: SessionPrefs;
  set: <K extends keyof SessionPrefs>(key: K, value: SessionPrefs[K]) => void;
}) {
  useLocale();
  const title = t("windows.settings.sessions.continueAfterLimit");
  const reply = t("windows.settings.sessions.continueAfterLimitText");
  // Kept as typed while blank; an empty reply saves as "continue".
  const [draft, setDraft] = useState(prefs.continueAfterLimitText);
  useEffect(() => setDraft(prefs.continueAfterLimitText), [prefs.continueAfterLimitText]);
  const save = () => {
    const text = draft.trim() || "continue";
    setDraft(text);
    if (text !== prefs.continueAfterLimitText) set("continueAfterLimitText", text);
  };
  return (
    <>
      <SubRow title={title} caption={t("windows.settings.sessions.continueAfterLimitCaption")}>
        <Select<ContinueAfterLimit>
          label={title}
          value={prefs.continueAfterLimit}
          options={[
            { value: "off", label: t("windows.settings.sessions.continueAfterLimitOff") },
            { value: "ask", label: t("windows.settings.sessions.continueAfterLimitAsk") },
            { value: "always", label: t("windows.settings.sessions.continueAfterLimitAlways") },
          ]}
          onChange={(v) => set("continueAfterLimit", v)}
        />
      </SubRow>
      {prefs.continueAfterLimit !== "off" ? (
        <SubRow title={reply} caption={t("windows.settings.sessions.continueAfterLimitTextCaption")}>
          <input
            className="ag-st-input st-continue-text"
            type="text"
            value={draft}
            placeholder="continue"
            aria-label={reply}
            spellCheck={false}
            maxLength={4000}
            onChange={(e) => setDraft(e.target.value)}
            onBlur={save}
            onKeyDown={(e) => e.key === "Enter" && save()}
          />
        </SubRow>
      ) : null}
    </>
  );
}
