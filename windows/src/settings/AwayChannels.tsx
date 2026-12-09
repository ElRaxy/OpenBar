// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

// The channels besides Telegram (#214): ntfy, Bark, Slack, Discord and a
// webhook. The same as the Mac's AwayChannelsSettings.swift; their keys and
// addresses go to the system's credential store through phone/ in Rust,
// never into the prefs.

import { invoke } from "@tauri-apps/api/core";
import { useEffect, useState } from "react";
import { t, tf, useLocale } from "../i18n";
import { inTauri } from "../shared/bridge";
import { AWAY_KINDS, type AwayChannel, type AwayKind } from "../shared/prefs";
import { AwayEventPicker, GUIDE, open } from "./awayShared";
import { Select } from "./Select";
import { useSettings } from "./state";
import { Button, SubRow, Toggle } from "./ui";

export interface AwayChannelStatus {
  kind: AwayKind;
  hasSecret: boolean;
  problem: string | null;
  busy: boolean;
  topic: string | null;
  server: string | null;
  subscribe: string | null;
  qr: string | null;
}

export interface AwayStatus {
  channels: AwayChannelStatus[];
}

/** What reaches a channel, as it is saved. */
export interface AwaySecret {
  topic?: string;
  token?: string;
  server?: string;
  key?: string;
  url?: string;
}

export const KIND_TITLES: Record<AwayKind, string> = {
  ntfy: "ntfy",
  bark: "Bark",
  slack: "Slack",
  discord: "Discord",
  webhook: "Webhook",
};

const DEFAULT_SERVERS: Partial<Record<AwayKind, string>> = { ntfy: "https://ntfy.sh", bark: "https://api.day.app" };

/** A long random topic: an ntfy topic is only as private as its name. */
export function makeTopic(random: (n: number) => number = (n) => Math.floor(Math.random() * n)): string {
  const letters = "abcdefghijkmnopqrstuvwxyz23456789";
  let topic = "openbar-";
  const bytes = new Uint32Array(24);
  if (typeof crypto !== "undefined" && crypto.getRandomValues) crypto.getRandomValues(bytes);
  for (let i = 0; i < 24; i++) topic += letters[(bytes[i] || random(1 << 30)) % letters.length];
  return topic;
}

export function validTopic(topic: string): boolean {
  return /^[A-Za-z0-9_-]{12,64}$/.test(topic);
}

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
  const server = secret.server?.trim() || DEFAULT_SERVERS[kind] || "";
  switch (kind) {
    case "ntfy":
      return webAddress(server) && validTopic(secret.topic ?? "");
    case "bark":
      return webAddress(server) && !!secret.key?.trim();
    default:
      return webAddress(secret.url ?? "");
  }
}

export function hintText(kind: AwayKind): string {
  switch (kind) {
    case "ntfy":
      return t("windows.settings.sessions.awayHintNtfy");
    case "bark":
      return t("windows.settings.sessions.awayHintBark");
    case "slack":
      return t("windows.settings.sessions.awayHintSlack");
    case "discord":
      return t("windows.settings.sessions.awayHintDiscord");
    case "webhook":
      return t("windows.settings.sessions.awayHintWebhook");
  }
}

export function incompleteText(kind: AwayKind): string {
  switch (kind) {
    case "ntfy":
      return t("windows.settings.sessions.awayIncompleteNtfy");
    case "bark":
      return t("windows.settings.sessions.awayIncompleteBark");
    case "slack":
      return t("windows.settings.sessions.awayIncompleteSlack");
    case "discord":
      return t("windows.settings.sessions.awayIncompleteDiscord");
    case "webhook":
      return t("windows.settings.sessions.awayIncompleteWebhook");
  }
}

const EMPTY: AwayStatus = {
  channels: AWAY_KINDS.map((kind) => ({
    kind,
    hasSecret: false,
    problem: null,
    busy: false,
    topic: null,
    server: null,
    subscribe: null,
    qr: null,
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
  const [showCode, setShowCode] = useState(false);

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
    setDraft(kind === "ntfy" ? { topic: makeTopic() } : {});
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
      if (adding === "ntfy") setShowCode(true);
      setAdding(null);
      setDraft({});
    } catch (error) {
      // The credential store's own words; anything else means the fields didn't read.
      const text = String(error);
      setProblem(/keyring|credential|keychain/i.test(text) ? text : incompleteText(adding));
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

  const field = (label: string, key: keyof AwaySecret, secret: boolean, placeholder?: string) => (
    <label className="st-away-field">
      <span>{label}</span>
      <input
        className="ag-st-input"
        type={secret ? "password" : "text"}
        value={draft[key] ?? ""}
        placeholder={placeholder ?? label}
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
            {live && !live.hasSecret && inTauri ? <div className="st-error">{incompleteText(channel.kind)}</div> : null}
            {live?.problem ? (
              <div className="st-error">{tf("windows.settings.sessions.awayFailed", KIND_TITLES[channel.kind])}</div>
            ) : null}
            {channel.kind === "ntfy" && showCode && live?.topic ? (
              <div className="st-phone-link">
                {live.qr ? (
                  <div
                    className="st-phone-qr"
                    role="img"
                    aria-label={t("windows.settings.sessions.awayConnectPhone")}
                    dangerouslySetInnerHTML={{ __html: live.qr }}
                  />
                ) : null}
                <div className="st-phone-code-side">
                  <p className="st-card-caption">{t("windows.settings.sessions.awayNtfyScan")}</p>
                  <div className="st-away-topic">{live.topic}</div>
                  {live.server && live.server !== DEFAULT_SERVERS.ntfy ? (
                    <p className="st-card-caption">{live.server}</p>
                  ) : null}
                  <div className="st-phone-actions">
                    <Button onClick={() => void navigator.clipboard?.writeText(live.topic ?? "")}>
                      {t("windows.settings.sessions.awayCopyTopic")}
                    </Button>
                  </div>
                </div>
              </div>
            ) : null}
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
                {channel.kind === "ntfy" ? (
                  <Button onClick={() => setShowCode(!showCode)}>
                    {showCode
                      ? t("windows.settings.sessions.awayHideCode")
                      : t("windows.settings.sessions.awayConnectPhone")}
                  </Button>
                ) : null}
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
          {adding === "ntfy" ? (
            <>
              {field(t("windows.settings.sessions.awayTopic"), "topic", false)}
              {field(t("windows.settings.sessions.awayServer"), "server", false, DEFAULT_SERVERS.ntfy)}
              {field(t("windows.settings.sessions.awayToken"), "token", true)}
            </>
          ) : adding === "bark" ? (
            <>
              {field(t("windows.settings.sessions.awayDeviceKey"), "key", true)}
              {field(t("windows.settings.sessions.awayServer"), "server", false, DEFAULT_SERVERS.bark)}
            </>
          ) : adding === "webhook" ? (
            field(t("windows.settings.sessions.awayAddress"), "url", true)
          ) : (
            field(t("windows.settings.sessions.awayWebhook"), "url", true)
          )}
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
          <Select<string>
            label={t("windows.settings.sessions.awayAdd")}
            value=""
            options={[
              { value: "", label: t("windows.settings.sessions.awayAddPick") },
              ...left.map((kind) => ({ value: kind, label: KIND_TITLES[kind] })),
            ]}
            onChange={(value) => value && startAdding(value as AwayKind)}
          />
        </SubRow>
      ) : null}
    </div>
  );
}
