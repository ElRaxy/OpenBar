// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { Check } from "lucide-react";
import { t } from "../../i18n";
import type { ModuleInfo } from "../modules";
import "./section-tiles.css";

export function SectionTileFace(props: {
  info: ModuleInfo;
  name: string;
  showLabels: boolean;
  classic: boolean;
  current?: boolean;
  large?: boolean;
}) {
  const Icon = props.info.icon;
  const size = (props.large ? 28 : 22) + (props.showLabels ? 0 : 6);
  return (
    <span className={`n-tile-face${props.showLabels ? " has-labels" : ""}`}>
      {props.current ? (
        props.classic ? (
          <Check className="n-tile-check" size={10} strokeWidth={3} />
        ) : (
          // Glass curves its corners away, so it marks the open section with a
          // short bar on the glass's bottom edge, below names and shortcuts.
          <span className="n-tile-mark" aria-hidden />
        )
      ) : null}
      <Icon
        className="n-tile-icon"
        size={size}
        strokeWidth={props.classic ? 1.75 : 1.85}
        style={props.classic ? { color: props.info.tint ?? "rgba(255,255,255,0.85)" } : undefined}
        aria-hidden
      />
      {props.showLabels && (
        <>
          <span className="n-tile-title">{props.name}</span>
          <span className="n-tile-shortcut">
            {t("windows.island.ctrlAlt")}
            {props.info.shortcutKey.toUpperCase()}
          </span>
        </>
      )}
    </span>
  );
}
