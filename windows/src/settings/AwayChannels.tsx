// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

// The channels besides Telegram (#214): Discord, which only tells. The same
// as the Mac's AwayChannelsSettings.swift; its webhook address goes to the
// system's credential store through phone/ in Rust, never into the prefs.

import { invoke } from "@tauri-apps/api/core";
import { useEffect, useState } from "react";
import { t, tf, useLocale } from "../i18n";
import { inTauri } from "../shared/bridge";
import { AWAY_KINDS, type AwayChannel, type AwayKind } from "../shared/prefs";
import { AwayEventPicker, GUIDE, open } from "./awayShared";
import { useSettings } from "./state";
import { Button, SubRow, Toggle } from "./ui";

export interface AwayChannelStatus {
  kind: AwayKind;
  hasSecret: boolean;
  problem: string | null;
  busy: boolean;
}

export interface AwayStatus {
  channels: AwayChannelStatus[];
}

/** What reaches a channel, as it is saved. */
export interface AwaySecret {
  url?: string;
}

export const KIND_TITLES: Record<AwayKind, string> = {
  discord: "Discord",
};

/** An http or https address with a host. */
export function webAddress(text: string): boolean {
  try {
    const url = new URL(text.trim());
    return (url.protocol === "https:" || url.protocol === "http:") && url.host.length > 0;
  } catch {
    return false;
  }
}

/** Everything the kind needs is there and reads, as phone/ checks it too. */
export function complete(kind: AwayKind, secret: AwaySecret): boolean {
  switch (kind) {
    case "discord":
      return webAddress(secret.url ?? "");
  }
}

export function hintText(kind: AwayKind): string {
  switch (kind) {
    case "discord":
      return t("windows.settings.sessions.awayHintDiscord");
  }
}

export function incompleteText(kind: AwayKind): string {
  switch (kind) {
    case "discord":
      return t("windows.settings.sessions.awayIncompleteDiscord");
  }
}

/** A problem code from the app (phone/channels.rs) in the user's words; anything else as it came. */
export function problemText(kind: AwayKind, problem: string): string {
  switch (problem) {
    case "incomplete":
      return incompleteText(kind);
    case "failed":
      return tf("windows.settings.sessions.awayFailed", KIND_TITLES[kind]);
    case "storeFailed":
      return t("windows.settings.sessions.awayStoreFailed");
    case "noKeyring":
      return t("windows.settings.sessions.awayNoKeyring");
    default:
      return problem;
  }
}

const EMPTY: AwayStatus = {
  channels: AWAY_KINDS.map((kind) => ({
    kind,
    hasSecret: false,
    problem: null,
    busy: false,
  })),
};

export function AwayChannels() {
  useLocale();
  const channels = useSettings((s) => s.prefs.sessions.awayChannels);
  const set = useSettings((s) => s.sessions);
  const [status, setStatus] = useState<AwayStatus>(EMPTY);
  const [adding, setAdding] = useState<AwayKind | null>(null);
  const [draft, setDraft] = useState<AwaySecret>({});
  const [problem, setProblem] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);
  const [removing, setRemoving] = useState<AwayKind | null>(null);

  useEffect(() => {
    if (!inTauri) return;
    let off: (() => void) | undefined;
    let gone = false;
    void invoke<AwayStatus>("away_status").then((s) => !gone && setStatus(s));
    void import("@tauri-apps/api/event").then(({ listen }) =>
      listen<AwayStatus>("away://status", (e) => setStatus(e.payload)).then((f) => {
        if (gone) f();
        else off = f;
      }),
    );
    return () => {
      gone = true;
      off?.();
    };
  }, []);

  const of = (kind: AwayKind) => status.channels.find((c) => c.kind === kind);
  const change = (kind: AwayKind, next: Partial<AwayChannel>) =>
    set(
      "awayChannels",
      channels.map((c) => (c.kind === kind ? { ...c, ...next } : c)),
    );
  const left = AWAY_KINDS.filter((kind) => !channels.some((c) => c.kind === kind));

  const startAdding = (kind: AwayKind) => {
    setAdding(kind);
    setProblem(null);
    setDraft({});
  };
  const save = async () => {
    if (!adding) return;
    if (!complete(adding, draft)) {
      setProblem(incompleteText(adding));
      return;
    }
    setSaving(true);
    try {
      if (inTauri) setStatus(await invoke<AwayStatus>("away_save", { kind: adding, secret: draft }));
      const existing = channels.find((c) => c.kind === adding);
      set(
        "awayChannels",
        existing
          ? channels.map((c) => (c.kind === adding ? { ...c, enabled: true } : c))
          : [...channels, { kind: adding, enabled: true, events: ["permission", "question"], hideCode: false }],
      );
      setAdding(null);
      setDraft({});
    } catch (error) {
      setProblem(problemText(adding, String(error)));
    } finally {
      setSaving(false);
    }
  };
  const remove = async (kind: AwayKind) => {
    setRemoving(null);
    if (inTauri) setStatus(await invoke<AwayStatus>("away_remove", { kind }));
    set(
      "awayChannels",
      channels.filter((c) => c.kind !== kind),
    );
  };

  const field = (label: string, key: keyof AwaySecret, secret: boolean) => (
    <label className="st-away-field">
      <span>{label}</span>
      <input
        className="ag-st-input"
        type={secret ? "password" : "text"}
        value={draft[key] ?? ""}
        placeholder={label}
        aria-label={label}
        spellCheck={false}
        autoComplete="off"
        onChange={(e) => setDraft({ ...draft, [key]: e.target.value || undefined })}
        onKeyDown={(e) => e.key === "Enter" && void save()}
      />
    </label>
  );

  return (
    <div className="st-away" role="group" aria-label={t("windows.settings.sessions.awayChannelsTitle")}>
      <h4 className="st-phone-subtitle">{t("windows.settings.sessions.awayChannelsTitle")}</h4>
      {channels.map((channel) => {
        const live = of(channel.kind);
        return (
          <div key={channel.kind} className="st-away-channel">
            <SubRow title={KIND_TITLES[channel.kind]} caption={hintText(channel.kind)}>
              <Toggle
                label={KIND_TITLES[channel.kind]}
                checked={channel.enabled}
                onChange={(on) => change(channel.kind, { enabled: on })}
              />
            </SubRow>
            {live && !live.hasSecret && inTauri ? (
              // Added, but its address isn't in the store (another computer's settings, a keyring that said no):
              // it can be pasted again here.
              <div className="st-error st-away-missing">
                {incompleteText(channel.kind)}{" "}
                {adding !== channel.kind ? (
                  <button type="button" className="st-link" onClick={() => startAdding(channel.kind)}>
                    {t("windows.settings.sessions.awayPasteAddress")}
                  </button>
                ) : null}
              </div>
            ) : null}
            {live?.problem ? <div className="st-error">{problemText(channel.kind, live.problem)}</div> : null}
            <AwayEventPicker
              events={channel.events}
              disabled={!channel.enabled}
              onChange={(events) => change(channel.kind, { events })}
            />
            <SubRow title={t("windows.settings.sessions.phoneHideCode")} disabled={!channel.enabled}>
              <Toggle
                label={t("windows.settings.sessions.phoneHideCode")}
                checked={channel.hideCode}
                disabled={!channel.enabled}
                onChange={(on) => change(channel.kind, { hideCode: on })}
              />
            </SubRow>
            {removing === channel.kind ? (
              <div
                className="st-confirm"
                role="alertdialog"
                aria-label={tf("windows.settings.sessions.awayRemoveTitle", KIND_TITLES[channel.kind])}
              >
                <div className="st-card-title">
                  {tf("windows.settings.sessions.awayRemoveTitle", KIND_TITLES[channel.kind])}
                </div>
                <p className="st-card-caption">{t("windows.settings.sessions.awayRemoveMessage")}</p>
                <div className="st-confirm-buttons">
                  <Button onClick={() => setRemoving(null)}>{t("windows.settings.sessions.remoteCancel")}</Button>
                  <Button accent onClick={() => void remove(channel.kind)}>
                    {t("windows.settings.sessions.awayRemove")}
                  </Button>
                </div>
              </div>
            ) : (
              <div className="st-phone-actions">
                <Button
                  busy={live?.busy}
                  disabled={!channel.enabled || (inTauri && !live?.hasSecret)}
                  onClick={() =>
                    void (inTauri ? invoke<AwayStatus>("away_test", { kind: channel.kind }).then(setStatus) : null)
                  }
                >
                  {t("windows.settings.sessions.phoneSendTest")}
                </Button>
                <Button onClick={() => setRemoving(channel.kind)}>{t("windows.settings.sessions.awayRemove")}</Button>
                <button type="button" className="st-link" onClick={() => void open(`${GUIDE}#${channel.kind}`)}>
                  {t("windows.settings.sessions.phoneHowTo")}
                </button>
              </div>
            )}
          </div>
        );
      })}
      {adding ? (
        <div className="st-away-editor" role="group" aria-label={KIND_TITLES[adding]}>
          <div className="st-card-title">{KIND_TITLES[adding]}</div>
          <p className="st-card-caption">{hintText(adding)}</p>
          {field(t("windows.settings.sessions.awayWebhook"), "url", true)}
          {problem ? <div className="st-error">{problem}</div> : null}
          <div className="st-phone-actions">
            <Button accent busy={saving} onClick={() => void save()}>
              {t("windows.settings.sessions.awaySave")}
            </Button>
            <Button onClick={() => setAdding(null)}>{t("windows.settings.sessions.remoteCancel")}</Button>
            <button type="button" className="st-link" onClick={() => void open(`${GUIDE}#${adding}`)}>
              {t("windows.settings.sessions.phoneHowTo")}
            </button>
          </div>
        </div>
      ) : left.length > 0 ? (
        <SubRow title={t("windows.settings.sessions.awayAdd")}>
          {left.map((kind) => (
            <Button key={kind} onClick={() => startAdding(kind)}>
              {KIND_TITLES[kind]}
            </Button>
          ))}
        </SubRow>
      ) : null}
    </div>
  );
}
