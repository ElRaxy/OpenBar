// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

// What Telegram's and the other channels' settings share (#214).

import { t, useLocale } from "../i18n";
import { inTauri } from "../shared/bridge";
import { AWAY_EVENTS, type AwayEvent } from "../shared/prefs";
import { SubRow } from "./ui";

export const GUIDE = "https://openbar.run/phone";

/** An event's name in the checkboxes. */
export function eventText(event: AwayEvent): string {
  switch (event) {
    case "permission":
      return t("windows.settings.sessions.phoneEventPermission");
    case "question":
      return t("windows.settings.sessions.phoneEventQuestion");
    case "finished":
      return t("windows.settings.sessions.phoneEventFinished");
    case "error":
      return t("windows.settings.sessions.phoneEventError");
    case "limit":
      return t("windows.settings.sessions.phoneEventLimit");
    case "continued":
      return t("windows.settings.sessions.phoneEventContinued");
  }
}

/** Which events a channel is told of, one pressed button each. */
export function AwayEventPicker(props: {
  events: readonly AwayEvent[];
  onChange: (events: AwayEvent[]) => void;
  disabled?: boolean;
}) {
  useLocale();
  const title = t("windows.settings.sessions.phoneEventsTitle");
  return (
    <SubRow title={title} disabled={props.disabled}>
      <div className="st-quiet-days st-away-events" role="group" aria-label={title}>
        {AWAY_EVENTS.map((event) => (
          <button
            key={event}
            type="button"
            disabled={props.disabled}
            aria-pressed={props.events.includes(event)}
            onClick={() =>
              props.onChange(
                AWAY_EVENTS.filter((e) => (e === event ? !props.events.includes(e) : props.events.includes(e))),
              )
            }
          >
            {eventText(event)}
          </button>
        ))}
      </div>
    </SubRow>
  );
}

export async function open(url: string) {
  if (!inTauri) {
    window.open(url);
    return;
  }
  const { openUrl } = await import("@tauri-apps/plugin-opener");
  void openUrl(url);
}
