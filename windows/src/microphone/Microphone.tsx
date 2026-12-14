// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { useLocale, t } from "../i18n";

import { create } from "zustand";
import { HeadphoneOff, Mic, MicOff } from "lucide-react";
import { bridge } from "../shared/bridge";
import { useIsland } from "../island/store";
import { reactMascot } from "../mascot/service";
import { edgeInset, sideFrame, type Geometry } from "../island/geometry";
import type { ActivityViewProps } from "../island/views/Activity";
import { sideStackSize } from "../island/views/SideStack";
import { audioState, EMPTY_MICROPHONE, type MicrophoneSnapshot } from "./model";
import "./microphone.css";

const useMicrophone = create<MicrophoneSnapshot>(() => EMPTY_MICROPHONE);
const ICON_SIZE = 16;
const DOT_SIZE = 5;

export function AudioIcons({
  muted,
  deafened,
  size = ICON_SIZE,
}: {
  muted: boolean;
  deafened: boolean;
  size?: number;
}) {
  useLocale();
  return (
    <span className={`mic-icons${muted || deafened ? " is-muted" : ""}`}>
      {deafened ? <HeadphoneOff size={size} aria-hidden="true" /> : null}
      {muted ? <MicOff size={size} aria-hidden="true" /> : <Mic size={size} aria-hidden="true" />}
    </span>
  );
}

function label(muted: boolean, deafened: boolean) {
  return deafened ? t("notchVoice.deafened") : muted ? t("s.micMutedHUD") : t("notchVoice.unmuted");
}

function syncActivity() {
  const island = useIsland.getState();
  const state = audioState(useMicrophone.getState());
  const enabled = island.settings.enabled && island.settings.microphoneStatus;
  island.setActivity(
    "microphone",
    enabled && state.active ? { wing: 54, capsuleContent: 84, opens: "sessions" } : null,
  );
  if (!enabled && island.notice?.kind === "microphone") island.dismissNotice();
}

export async function subscribeMicrophone() {
  let version = 0;
  const receive = (snapshot: MicrophoneSnapshot, initial = false) => {
    const previous = useMicrophone.getState();
    const before = audioState(previous);
    const next = audioState(snapshot);
    useMicrophone.setState(snapshot);
    syncActivity();
    const island = useIsland.getState();
    // Losing access to Discord is unknown, not an unmute event.
    const sourceLost = previous.discord !== null && snapshot.discord === null;
    if (
      !initial &&
      !sourceLost &&
      (snapshot.recording || snapshot.discord !== null) &&
      island.settings.microphoneStatus &&
      island.settings.enabled &&
      (before.muted !== next.muted || before.deafened !== next.deafened)
    ) {
      island.showNotice({
        id: `microphone:${Date.now()}`,
        kind: "microphone",
        title: t("windows.microphone.title"),
        detail: label(next.muted, next.deafened),
        priority: 1,
        duration: 3,
        audio: next,
        mascot: next.muted ? "hush" : "perk",
      });
      reactMascot(next.muted ? "hush" : "perk", undefined, 0, next.muted ? "micOff" : "mic");
    }
  };
  await bridge.microphone.onSnapshot((snapshot) => {
    version++;
    receive(snapshot);
  });
  const at = version;
  const first = await bridge.microphone.snapshot();
  if (first && at === version) receive(first, true);
}

useIsland.subscribe((state, previous) => {
  if (state.settings !== previous.settings) syncActivity();
});

// Reserve room for both icons so mute/deafen changes leave the island's size stable.
export const microphoneSideSize = (geometry: Geometry) => sideStackSize(geometry, [ICON_SIZE, ICON_SIZE, DOT_SIZE]);

export function MicrophoneStrip({ geometry, size }: ActivityViewProps) {
  useLocale();
  const state = audioState(useMicrophone());
  const text = label(state.muted, state.deafened);
  const vertical = size.height > size.width;
  const frame = vertical ? sideFrame(geometry, size) : null;
  const padding = frame
    ? frame.end
    : geometry.floatingGap === null
      ? edgeInset(size, ICON_SIZE, 3, 5, geometry.input)
      : 14;
  const length = Math.max(0, (vertical ? size.height : size.width) - 2 * padding);
  const across = frame?.inner ?? Math.max(0, size.height - 6);
  const count = state.deafened ? 2 : 1;
  const dot = Math.min(DOT_SIZE, across, length / (count + 1));
  const gap = Math.min(frame?.gap ?? 7, (length - dot) / (2 * count));
  const icon = Math.min(ICON_SIZE, across, (length - dot) / count - gap);
  return (
    <button
      type="button"
      className={`mic-strip${vertical ? " is-vertical" : ""}${state.muted ? " is-muted" : ""}`}
      style={{
        width: size.width,
        height: size.height,
        paddingBlock: vertical ? padding : 0,
        paddingInline: vertical ? 0 : padding,
        gap,
      }}
      aria-label={text}
      title={text}
      onClick={() => useIsland.getState().clickClosed()}
    >
      <AudioIcons muted={state.muted} deafened={state.deafened} size={icon} />
      <span className="mic-muted-dot" style={{ width: dot, height: dot }} aria-hidden="true" />
    </button>
  );
}
