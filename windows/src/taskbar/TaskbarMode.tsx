// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import { BatteryLow, Bot, CircleAlert, Music2, Pause, Play, Sparkles, Timer } from "lucide-react";
import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { useLocale, t } from "../i18n";
import { bridge } from "../shared/bridge";
import {
  useIsland,
  geometryOf,
  galleryColumns,
  modulesOf,
  compactActivities,
  showsTaskbarActivityPicker,
} from "../island/store";
import { headerMetrics, activityPickerLayout, activitySize } from "../island/geometry";
import { moduleInfo } from "../island/modules";
import { AgentFace } from "../shared/ui/AgentFace";
import { Expanded } from "../island/views/Expanded";
import { ActivityPicker } from "../island/views/ActivityPicker";
import { useSessions } from "../sessions/store";
import { presentedSnapshot } from "../sessions/presentation";
import { useMusic } from "../music/store";
import { Cover } from "../music/MusicPage";
import { useBattery } from "../island/battery";
import { batteryWarning } from "../island/lowBattery";
import { clearAreas } from "../island/surface/hits";
import { pageStyles } from "../island/MirrorSource";
import { probeTaskbar, unsupportedLayout, type TaskbarLayout } from "./probe";
import "./taskbar.css";

/** Room above the chooser's strip, which on the island sits against the screen edge. */
const PICKER_TOP = 8;
/** The chooser strip's thickness in the panel, the Mac's compact strip. */
const PICKER_STRIP = 32;

export function TaskbarMode() {
  useLocale();
  const state = useIsland();
  const widget = useRef<HTMLDivElement>(null);
  const [layout, setLayout] = useState<TaskbarLayout>(unsupportedLayout);
  const sessions = useSessions((s) => presentedSnapshot(s));
  const sessionsLive = useSessions((s) => s.prefs.live);
  const sessionGrouping = useSessions((s) => s.prefs.grouping);
  const focusedSession = useSessions((s) => s.focused);
  const composingSession = useSessions((s) => s.composing);
  const awaySession = useSessions((s) => s.away !== null);
  const playback = useMusic((s) => s.playback);
  const battery = useBattery((s) => s.battery);
  // Notices and foreground changes may arrive while a permission is waiting.
  // They must not replace a chooser the person explicitly opened on the taskbar.
  const pickerVisible = showsTaskbarActivityPicker(state);
  const [panelMounted, setPanelMounted] = useState(false);
  const [panelOpen, setPanelOpen] = useState(false);
  const [showTooltip, setShowTooltip] = useState(false);
  const lastPanelWasPicker = useRef(false);
  const previousPanelHit = useRef<{
    x: number;
    y: number;
    width: number;
    height: number;
    topRadius: number;
    bottomRadius: number;
  } | null>(null);
  if (state.expanded || pickerVisible) lastPanelWasPicker.current = pickerVisible;
  const displayPicker = pickerVisible || (!state.expanded && panelMounted && lastPanelWasPicker.current);

  useEffect(() => {
    if (state.expanded || pickerVisible) {
      setPanelMounted(true);
      const frame = requestAnimationFrame(() => setPanelOpen(true));
      return () => cancelAnimationFrame(frame);
    }
    setPanelOpen(false);
    const timeout = window.setTimeout(() => setPanelMounted(false), 170);
    return () => window.clearTimeout(timeout);
  }, [state.expanded, pickerVisible]);

  useEffect(() => {
    clearAreas();
    let live = true;
    let busy = false;
    const update = () => {
      if (busy) return;
      busy = true;
      void probeTaskbar()
        .then((next) => {
          if (live) setLayout((old) => (JSON.stringify(old) === JSON.stringify(next) ? old : next));
        })
        .finally(() => {
          busy = false;
        });
    };
    update();
    const timer = window.setInterval(update, 1000);
    return () => {
      live = false;
      window.clearInterval(timer);
    };
  }, []);

  const scale = state.devicePixelRatio || 1;
  const side = layout.leftAligned ? "right" : state.settings.taskbarSide;
  const start = (side === "left" ? layout.leftStart : layout.rightStart) / scale;
  const end = (side === "left" ? layout.leftEnd : layout.rightEnd) / scale;
  const room = end - start;
  const y = layout.y / scale;
  const barHeight = layout.height / scale;
  const height = Math.max(24, barHeight - 8);
  const showSessions = sessionsLive && modulesOf(state).includes("sessions");
  const waiting = showSessions ? sessions.counts.waiting : 0;
  const working = showSessions ? sessions.counts.working : 0;
  const agentsWorking = !!state.activities.agents;
  const hasMusic = !!playback?.isPlaying;
  const timerActive = !!state.activities.timer;
  const batteryLow = batteryWarning(battery, state.settings) === "low";
  const musicTop = hasMusic && !waiting && !working && !agentsWorking;
  const label = waiting
    ? `${waiting} ${t("windows.taskbar.waiting")}`
    : working
      ? `${working} ${t("windows.taskbar.working")}`
      : agentsWorking
        ? t("notchAgents.title")
        : hasMusic
          ? (playback?.title ?? t("windows.taskbar.brand"))
          : timerActive
            ? t("notchActivities.timer")
            : batteryLow
              ? t("notch.lowBattery")
              : t("windows.taskbar.brand");
  const textWidth = Array.from(label).reduce((sum, char) => sum + (char.codePointAt(0)! > 0x2e80 ? 12 : 7), 0);
  const artist = playback?.artist || playback?.album || playback?.sourceName || "";
  const artistWidth = Array.from(artist).reduce((sum, char) => sum + (char.codePointAt(0)! > 0x2e80 ? 11 : 6), 0);
  const preferred = Math.min(320, musicTop ? 104 + Math.max(textWidth, artistWidth) : 46 + textWidth);
  const availableWidth = Math.min(320, preferred, Math.max(0, room - 12));
  const compact = availableWidth < 90;
  const width = compact ? 40 : availableWidth;
  const visible =
    state.settings.enabled &&
    layout.supported &&
    room >= 52 &&
    width >= 40 &&
    y >= 0 &&
    y + barHeight <= state.screen.height;
  const left = side === "left" ? end - width - 6 : start + 6;
  const top = y + Math.max(2, (barHeight - height) / 2);
  const naturalWidth = moduleInfo(state.selected).naturalWidth;
  // The chooser floats in the panel with no capsule outline around its strip:
  // give the strip the Mac's 32 pt thickness with no outline inset, so marks
  // reach the Mac's share of it (20 of 32) beside the counts.
  const pickerGeometry = {
    ...geometryOf({
      ...state,
      settings: { ...state.settings, silhouette: "capsule", layout: "custom", customWidth: 500 },
    }),
    stripHeight: PICKER_STRIP,
    floatingGap: 0,
  };
  const pickerLayout = activityPickerLayout(
    pickerGeometry,
    compactActivities(state).map((id) => {
      const activity = state.activities[id]!;
      return activitySize(pickerGeometry, activity.wing, activity.capsuleContent);
    }),
  );
  const preferredPanelWidth =
    state.selected === "music" && !state.showingSections
      ? 440
      : state.sessionsEnlarged && state.selected === "sessions"
        ? 920
        : Math.max(500, naturalWidth ? naturalWidth + 56 : 500);
  const panelWidth = Math.min(
    displayPicker ? pickerLayout.size.width : preferredPanelWidth + (state.showingSections ? 24 : 0),
    state.screen.width - 24,
  );
  const geometry = useMemo(
    () =>
      geometryOf({
        ...state,
        settings: { ...state.settings, silhouette: "capsule", layout: "custom", customWidth: panelWidth },
      }),
    [state.settings, state.screen, state.devicePixelRatio, panelWidth],
  );
  const groupCount =
    sessionGrouping === "none"
      ? 0
      : new Set(sessions.sessions.map((s) => (sessionGrouping === "agent" ? s.provider : s.project))).size;
  const compactSessionList =
    state.selected === "sessions" && !focusedSession && !composingSession && !awaySession && waiting === 0;
  const listHeight = Math.min(264, Math.max(82, sessions.sessions.length * 52 + groupCount * 30 + 10));
  const galleryRows = Math.min(3, Math.max(1, Math.ceil(modulesOf(state).length / galleryColumns(panelWidth - 56))));
  const contentHeight = state.showingSections
    ? galleryRows * 100 + (galleryRows - 1) * 10
    : compactSessionList
      ? listHeight
      : (state.pageContent[state.selected] ?? (state.selected === "sessions" ? 300 : 220));
  const header = headerMetrics(geometry, true);
  const panelHeight = Math.min(
    displayPicker
      ? pickerLayout.size.height + PICKER_TOP
      : header.headerTopInset + header.headerChromeHeight + contentHeight,
    Math.max(120, y - 20),
  );
  const fittedContentHeight = Math.min(
    contentHeight,
    Math.max(72, panelHeight - header.headerTopInset - header.headerChromeHeight),
  );
  const panelLeft = Math.max(12, Math.min(state.screen.width - panelWidth - 12, left + width / 2 - panelWidth / 2));
  const panelTop = Math.max(8, y - panelHeight - 8);
  const panelVisible = visible && panelMounted && panelHeight >= (displayPicker ? 80 : 120);
  const tooltipText = musicTop ? `${label} — ${artist}` : label;
  const tooltipWidth = Math.min(320, Math.max(80, Array.from(tooltipText).length * 7 + 24));
  const tooltipLeft = Math.max(8, Math.min(state.screen.width - tooltipWidth - 8, left + width / 2 - tooltipWidth / 2));
  const activeModule =
    waiting || working
      ? "sessions"
      : agentsWorking
        ? "agents"
        : musicTop
          ? "music"
          : timerActive
            ? "timer"
            : batteryLow
              ? "system"
              : undefined;

  const mirrorInfo = useRef({ enabled: false, width: 0, height: 0, side: state.settings.taskbarSide });
  mirrorInfo.current = {
    enabled: visible && state.settings.taskbarDisplay === "all",
    width,
    height,
    side: state.settings.taskbarSide,
  };
  useEffect(() => {
    let last = "";
    const send = () => {
      const info = mirrorInfo.current;
      const frame =
        info.enabled && widget.current
          ? {
              html: widget.current.outerHTML,
              ...pageStyles(),
              width: info.width,
              height: info.height,
              hit: {
                x: 0,
                y: 0,
                width: info.width,
                height: info.height,
                topRadius: 8,
                bottomRadius: 8,
              },
              taskbar: true,
              taskbarSide: info.side,
            }
          : null;
      const key = JSON.stringify(frame);
      if (key !== last) {
        last = key;
        void bridge.setMirrorFrame(frame);
      }
    };
    send();
    const timer = window.setInterval(send, 250);
    return () => {
      window.clearInterval(timer);
      void bridge.setMirrorFrame(null);
    };
  }, []);

  useLayoutEffect(() => {
    const rects = visible ? [{ x: left, y: top, width, height, topRadius: 8, bottomRadius: 8 }] : [];
    if (panelVisible) {
      const panelHit = {
        x: panelLeft,
        y: panelTop,
        width: panelWidth,
        height: panelHeight,
        topRadius: 24,
        bottomRadius: 24,
      };
      rects.push(panelHit);
      const previous = previousPanelHit.current;
      if (
        previous &&
        (previous.x !== panelHit.x ||
          previous.y !== panelHit.y ||
          previous.width !== panelHit.width ||
          previous.height !== panelHit.height)
      ) {
        // CSS animates the old and new bounds for 200ms. Keep both interactive
        // until the drawn panel catches up with its final hit rectangle.
        rects.push(previous);
      }
      previousPanelHit.current = panelHit;
      // The visible 8px gap belongs to the same interaction. Crossing it must
      // not briefly hand pointer input to the window behind the panel.
      rects.push({
        x: left,
        y: panelTop + panelHeight,
        width,
        height: Math.max(0, top - panelTop - panelHeight),
        topRadius: 0,
        bottomRadius: 0,
      });
    } else previousPanelHit.current = null;
    void bridge.setHitRects(rects, rects);
    if (rects.length < 4) return;
    const settled = window.setTimeout(
      () => void bridge.setHitRects([rects[0]!, rects[1]!, rects[3]!], [rects[0]!, rects[1]!, rects[3]!]),
      220,
    );
    return () => window.clearTimeout(settled);
  }, [visible, left, top, width, height, panelVisible, panelLeft, panelTop, panelWidth, panelHeight]);

  if (!visible) return null;
  return (
    <div className="tb-root">
      <div
        ref={widget}
        className="tb-widget"
        style={{ left, top, width, height }}
        onMouseEnter={() => setShowTooltip(true)}
        onMouseLeave={() => setShowTooltip(false)}
        onFocus={() => setShowTooltip(true)}
        onBlur={(event) => {
          if (!event.currentTarget.contains(event.relatedTarget)) setShowTooltip(false);
        }}
      >
        <button
          type="button"
          className="tb-open"
          aria-label={`${t("windows.taskbar.openPanel")}: ${tooltipText}`}
          onClick={() => {
            if (state.expanded) state.collapse();
            else {
              const choices = compactActivities(state);
              if (choices.length > 1)
                state.selectCompactActivity(
                  state.pickedActivity && choices.includes(state.pickedActivity) ? state.pickedActivity : choices[0]!,
                );
              else state.open(activeModule);
            }
          }}
        >
          {waiting ? (
            <CircleAlert size={18} className="tb-waiting" aria-hidden />
          ) : working ? (
            <AgentFace size={18} aria-hidden />
          ) : agentsWorking ? (
            <Bot size={18} aria-hidden />
          ) : musicTop ? (
            <Cover src={playback?.artwork} size={compact ? 18 : Math.min(28, height - 8)} radius={5} />
          ) : hasMusic ? (
            <Music2 size={18} aria-hidden />
          ) : timerActive ? (
            <Timer size={18} aria-hidden />
          ) : batteryLow ? (
            <BatteryLow size={18} aria-hidden />
          ) : (
            <Sparkles size={18} aria-hidden />
          )}
          {!compact ? (
            musicTop ? (
              <span className="tb-music-meta">
                <span className="tb-music-title">{label}</span>
                {width >= 170 ? <span className="tb-music-artist">{artist}</span> : null}
              </span>
            ) : (
              <span className="tb-label">{label}</span>
            )
          ) : null}
        </button>
        {musicTop && width >= 130 ? (
          <button
            type="button"
            className="tb-play"
            data-source={playback?.source}
            aria-label={playback?.isPlaying ? t("windows.taskbar.pause") : t("windows.taskbar.play")}
            onClick={() => void useMusic.getState().command("toggle")}
          >
            {playback?.isPlaying ? (
              <Pause size={15} fill="currentColor" aria-hidden />
            ) : (
              <Play size={15} fill="currentColor" aria-hidden />
            )}
          </button>
        ) : null}
      </div>
      {showTooltip && !state.expanded && !state.activityPickerOpen && !panelMounted ? (
        <div className="tb-tooltip" role="tooltip" style={{ left: tooltipLeft, top: top - 42, width: tooltipWidth }}>
          {tooltipText}
        </div>
      ) : null}
      {panelVisible ? (
        <div
          className={`tb-panel${panelOpen ? " tb-panel-open" : ""}`}
          style={{ left: panelLeft, top: panelTop, width: panelWidth, height: panelHeight }}
        >
          <div
            className="tb-panel-content"
            key={displayPicker ? "picker" : state.showingSections ? "sections" : state.selected}
          >
            {displayPicker ? (
              <ActivityPicker
                geometry={pickerGeometry}
                size={{ width: panelWidth, height: panelHeight }}
                visible
                openOnReselect
              />
            ) : (
              <Expanded
                geometry={geometry}
                size={{ width: panelWidth, height: panelHeight }}
                hasRow
                contentHeightOverride={fittedContentHeight}
              />
            )}
          </div>
        </div>
      ) : null}
    </div>
  );
}
