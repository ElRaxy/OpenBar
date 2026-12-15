// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

// Settings › Sessions › Notifications away from the computer, #214: what
// leaves the PC and where to, when messages go out, the two bots (Telegram's,
// with a token from BotFather and the one-time code that links the phone, and
// Discord's the same way, #497; BotChannel.tsx) and a Discord webhook set up
// before the bot. The same as the Mac's PhoneApprovalsSettings.swift and
// AwayChannelsSettings.swift; the bridges are phone/ in the Rust side.

import { t, tf, useLocale } from "../i18n";
import { AwayChannels } from "./AwayChannels";
import { GUIDE, open } from "./awayShared";
import { BotChannel, useBotStatus } from "./BotChannel";
import { Select } from "./Select";
import { useSettings } from "./state";
import { SubRow, Toggle } from "./ui";

const AWAY_CHOICES = [1, 2, 5, 10, 15, 30];

export function PhoneApprovals() {
  useLocale();
  const prefs = useSettings((s) => s.prefs.sessions);
  const set = useSettings((s) => s.sessions);
  const [telegram, setTelegram] = useBotStatus("telegram");
  const [discord, setDiscord] = useBotStatus("discord");

  // The app answers in a moment. Its title and caption are there from the start,
  // so a search for the section (search.ts) has somewhere to land.
  if (!telegram?.supported) {
    return (
      <section className="st-session-sounds st-phone" aria-label={t("windows.settings.sessions.phoneTitle")}>
        <h3 className="st-group-title">{t("windows.settings.sessions.phoneTitle")}</h3>
        <p className="st-card-caption">{t("windows.settings.sessions.phoneCaption")}</p>
      </section>
    );
  }

  return (
    <section className="st-session-sounds st-phone" aria-label={t("windows.settings.sessions.phoneTitle")}>
      <h3 className="st-group-title">{t("windows.settings.sessions.phoneTitle")}</h3>
      <p className="st-card-caption">{t("windows.settings.sessions.phoneCaption")}</p>
      <p className="st-card-caption st-phone-privacy">{t("windows.settings.sessions.phonePrivacy")}</p>
      <p className="st-card-caption">
        <button type="button" className="st-link" onClick={() => void open(GUIDE)}>
          {t("windows.settings.sessions.phoneHowTo")}
        </button>
      </p>

      <h4 className="st-phone-subtitle">{t("windows.settings.sessions.phoneWhenTitle")}</h4>
      <SubRow
        title={t("windows.settings.sessions.phoneAwayAfter")}
        caption={t("windows.settings.sessions.phoneAwayHint")}
      >
        <Select<string>
          label={t("windows.settings.sessions.phoneAwayAfter")}
          value={String(prefs.phoneAwayMinutes)}
          disabled={prefs.phoneSendAlways}
          options={AWAY_CHOICES.map((m) => ({
            value: String(m),
            label: tf("windows.settings.sessions.phoneMinutes", m),
          }))}
          onChange={(value) => set("phoneAwayMinutes", Number(value))}
        />
      </SubRow>
      <SubRow
        title={t("windows.settings.sessions.phoneSendAlways")}
        caption={t("windows.settings.sessions.phoneQuietHint")}
      >
        <Toggle
          label={t("windows.settings.sessions.phoneSendAlways")}
          checked={prefs.phoneSendAlways}
          onChange={(on) => set("phoneSendAlways", on)}
        />
      </SubRow>

      <BotChannel channel="telegram" status={telegram} onStatus={setTelegram} />
      {discord?.supported ? <BotChannel channel="discord" status={discord} onStatus={setDiscord} /> : null}
      <AwayChannels />
    </section>
  );
}
