// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// The closed island while music plays (NotchMusicStrip.swift; spec 04
// §1.3): the cover in the left wing, seven bars in the right, which turn
// into play/pause under the pointer. Anywhere else opens the Music page.

import { useLocale, t } from "../i18n";

import { Pause, Play } from "lucide-react";
import { useState } from "react";
import { capsuleBody, COMPACT_EDGE_GAP, edgeInset, type Geometry, sideFrame } from "../island/geometry";
import { SideStack, sideFrameOf, sideStackSize } from "../island/views/SideStack";
import type { Size } from "../island/motion";
import { useIsland } from "../island/store";
import { EqualizerBars } from "./EqualizerBars";
import { Cover } from "./MusicPage";
import { isPlaying, useMusic } from "./store";

const BARS = 7;
const BAR_WIDTH = 1.8;
export const BARS_WIDTH = BAR_WIDTH * (BARS + (BARS - 1) * 0.85);

/** The cover takes the strip's height less an even gap above and below (max 26). */
export const artworkSide = (stripHeight: number) => Math.max(0, Math.min(26, stripHeight - COMPACT_EDGE_GAP * 2));
export const barHeight = (stripHeight: number) => Math.min(16, Math.max(6, stripHeight - COMPACT_EDGE_GAP * 2));

/** Music wants 44 pt wings and uses up to 56 (NotchGeometry.compactMusicGeometry). */
export const MUSIC_WING = 56;

/** Upright on a side edge: the cover, then four bars. */
const SIDE_BARS = 14;
const sideCover = (inner: number) => Math.min(28, inner);
export const musicSideSize = (geometry: Geometry) =>
  sideStackSize(geometry, [sideCover(sideFrameOf(geometry).inner), SIDE_BARS]);

function MusicSide({ geometry, size }: { geometry: Geometry; size: Size }) {
  useLocale();
  const playback = useMusic((s) => s.playback);
  const playing = useMusic(isPlaying);
  const tint = useMusic((s) => s.tint) ?? "#fff";
  const frame = sideFrame(geometry, size);
  const cover = sideCover(frame.inner);
  return (
    <SideStack
      geometry={geometry}
      size={size}
      frame={frame}
      className="m-side"
      label={playback ? `${playback.title}, ${playback.artist}` : t("notch.music")}
      onClick={() => useIsland.getState().activateActivity("music")}
      items={[
        { key: "cover", length: cover, node: <Cover src={playback?.artwork} size={cover} radius={cover * 0.27} /> },
        {
          key: "bars",
          length: SIDE_BARS,
          node: <EqualizerBars count={4} width={2.5} height={SIDE_BARS} color={tint} moving={playing} />,
        },
      ]}
    />
  );
}

export function MusicStrip({ geometry, size }: { geometry: Geometry; size: Size }) {
  useLocale();
  if (size.height > size.width) return <MusicSide geometry={geometry} size={size} />;
  return <MusicLandscape geometry={geometry} size={size} />;
}

function MusicLandscape({ geometry, size }: { geometry: Geometry; size: Size }) {
  useLocale();
  const playback = useMusic((s) => s.playback);
  const playing = useMusic(isPlaying);
  const tint = useMusic((s) => s.tint) ?? "#fff";
  const [overBars, setOverBars] = useState(false);
  const capsule = geometry.floatingGap !== null;
  const side = artworkSide(capsule ? geometry.stripHeight - 2 * (geometry.floatingGap ?? 0) + 4 : geometry.stripHeight);
  const bars = barHeight(geometry.stripHeight);
  // Capsule activity sizing reserves 8px inside each painted end, beyond the transparent shoulders.
  const capsuleInset = capsule ? capsuleBody(size.width, size.height, geometry.floatingGap ?? 0).x + 8 : 0;
  const coverInset = capsule ? capsuleInset : edgeInset(size, side, side * 0.28, COMPACT_EDGE_GAP, geometry.input);
  const barsInset = capsule ? capsuleInset : edgeInset(size, bars, BAR_WIDTH / 2, COMPACT_EDGE_GAP, geometry.input);
  const wing = capsule ? undefined : (size.width - geometry.cameraWidth) / 2;

  return (
    <div
      role="button"
      tabIndex={0}
      className="m-strip"
      style={{ width: size.width, height: size.height }}
      aria-label={playback ? `${playback.title}, ${playback.artist}` : t("notch.music")}
      onClick={() => useIsland.getState().activateActivity("music")}
    >
      <span className="m-strip-wing" style={{ width: wing, paddingLeft: coverInset }}>
        <Cover src={playback?.artwork} size={side} radius={side * 0.28} />
      </span>
      {capsule ? <span style={{ flex: 1 }} /> : <span style={{ width: geometry.cameraWidth, flex: "none" }} />}
      <span
        className="m-strip-wing is-end"
        style={{ width: wing, paddingRight: barsInset }}
        onMouseEnter={() => setOverBars(true)}
        onMouseLeave={() => setOverBars(false)}
        onClick={(e) => {
          e.stopPropagation();
          void useMusic.getState().command("toggle");
        }}
      >
        <span className="m-strip-swap" style={{ opacity: overBars ? 0 : 1 }}>
          <EqualizerBars count={BARS} width={BAR_WIDTH} height={bars} color={tint} moving={playing} />
        </span>
        <span className="m-strip-swap is-over" style={{ opacity: overBars ? 1 : 0, color: tint }}>
          {playing ? (
            <Pause size={Math.min(13, Math.max(8, bars - 3))} fill="currentColor" strokeWidth={0} />
          ) : (
            <Play size={Math.min(13, Math.max(8, bars - 3))} fill="currentColor" strokeWidth={0} />
          )}
        </span>
      </span>
    </div>
  );
}
