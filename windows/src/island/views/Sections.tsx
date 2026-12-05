// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// The sections gallery (NotchSectionsView.swift; spec 01-shell §5): tiles
// 92 × 86 at least, 8 apart, radius 16, three rows in view, whole-row paging
// with a dot column on the right.

import { useLocale, t } from "../../i18n";

import { Check } from "lucide-react";
import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { moduleInfo, type ModuleId } from "../modules";
import { galleryColumns, modulesOf, useIsland } from "../store";

const ROW = 86;
const GAP = 8;

export function SectionsGallery(props: { width: number; height: number; large?: boolean }) {
  const rowHeight = props.large ? 100 : ROW;
  const gap = props.large ? 10 : GAP;
  const language = useLocale();
  const settings = useIsland((s) => s.settings);
  const selected = useIsland((s) => s.selected);
  const query = useIsland((s) => s.sectionQuery);
  const select = useIsland((s) => s.select);
  const modules = useMemo(() => modulesOf({ settings }), [settings]);
  const shown = useMemo(() => {
    const q = query.trim().toLocaleLowerCase(language);
    return q ? modules.filter((id) => t(`module.${id}`).toLocaleLowerCase(language).includes(q)) : modules;
  }, [modules, query, language]);
  const columns = galleryColumns(props.width - (props.large ? 24 : 0));
  const visibleRows = Math.max(1, Math.min(3, Math.floor((props.height + gap) / (rowHeight + gap))));
  const rows = Math.ceil(shown.length / columns);
  const [row, setRow] = useState(0);
  const [highlight, setHighlight] = useState(0);
  const pages = Math.max(1, rows - visibleRows + 1);
  const viewport = useRef<HTMLDivElement>(null);

  useEffect(() => {
    setHighlight(0);
    setRow(0);
  }, [query]);

  useEffect(() => setRow((current) => Math.min(current, pages - 1)), [pages]);

  useLayoutEffect(() => {
    viewport.current?.scrollTo({ top: row * (rowHeight + gap) });
  }, [row, rowHeight, gap]);

  // Arrows move the highlight in grid order, Return opens it (spec §2.6).
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.ctrlKey || e.altKey || e.metaKey) return;
      let next = highlight;
      if (e.key === "ArrowRight" || (e.key === "Tab" && !e.shiftKey)) next += 1;
      else if (e.key === "ArrowLeft" || (e.key === "Tab" && e.shiftKey)) next -= 1;
      else if (e.key === "ArrowDown") next += columns;
      else if (e.key === "ArrowUp") next -= columns;
      else if (e.key === "Enter") {
        const id = shown[highlight];
        if (id) select(id);
        e.preventDefault();
        return;
      } else return;
      e.preventDefault();
      next = Math.max(0, Math.min(shown.length - 1, next));
      setHighlight(next);
      const r = Math.floor(next / columns);
      setRow((current) => (r < current ? r : r >= current + visibleRows ? r - visibleRows + 1 : current));
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [highlight, columns, shown, select, visibleRows]);

  // A wheel notch steps one whole row.
  const onWheel = (e: React.WheelEvent) => {
    if (Math.abs(e.deltaY) < 4) return;
    setRow((r) => Math.max(0, Math.min(pages - 1, r + (e.deltaY > 0 ? 1 : -1))));
  };

  return (
    <div className="n-gallery" onWheel={onWheel}>
      <div
        ref={viewport}
        className="n-gallery-viewport"
        style={{ height: Math.min(props.height, Math.max(0, Math.min(rows, visibleRows) * (rowHeight + gap) - gap)) }}
      >
        <div
          className="n-gallery-grid"
          style={{
            gridTemplateColumns: `repeat(${columns}, minmax(0, 1fr))`,
            gridAutoRows: rowHeight,
            gap,
          }}
        >
          {shown.map((id, index) => (
            <Tile
              key={id}
              id={id}
              current={id === selected}
              highlighted={index === highlight}
              onSelect={select}
              showLabels={settings.showSectionTileLabels}
              large={props.large}
            />
          ))}
        </div>
      </div>
      {pages > 1 ? (
        <div className="n-gallery-dots">
          {Array.from({ length: pages }, (_, i) => (
            <button
              key={i}
              type="button"
              className={`n-gallery-dot${i === row ? " is-current" : ""}`}
              aria-label={`${i + 1}`}
              onClick={() => setRow(i)}
            />
          ))}
        </div>
      ) : null}
    </div>
  );
}

function Tile(props: {
  id: ModuleId;
  current: boolean;
  highlighted: boolean;
  onSelect: (id: ModuleId) => void;
  showLabels: boolean;
  large?: boolean;
}) {
  useLocale();
  const info = moduleInfo(props.id);
  const Icon = info.icon;
  const name = t(`module.${props.id}`);
  const shortcut = info.shortcutKey.toUpperCase();
  const iconSize = (props.large ? 28 : 22) + (props.showLabels ? 0 : 6);
  return (
    <button
      type="button"
      className={`n-tile${props.highlighted ? " is-highlighted" : ""}`}
      aria-label={name}
      aria-keyshortcuts={`Control+Alt+${shortcut}`}
      onClick={() => props.onSelect(props.id)}
    >
      <span className="n-tile-face">
        {props.current ? <Check className="n-tile-check" size={10} strokeWidth={3} /> : null}
        <Icon className="n-tile-icon" size={iconSize} strokeWidth={1.85} aria-hidden />
        {props.showLabels && (
          <>
            <span className="n-tile-title">{name}</span>
            <span className="n-tile-shortcut">
              {t("windows.island.ctrlAlt")}
              {shortcut}
            </span>
          </>
        )}
      </span>
    </button>
  );
}
