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
  const icon = (
    <Icon
      className="n-tile-icon"
      size={size}
      strokeWidth={props.classic ? 1.75 : 1.85}
      style={props.classic ? { color: props.info.tint ?? "rgba(255,255,255,0.85)" } : undefined}
      aria-hidden
    />
  );
  return (
    <span className={`n-tile-face${props.showLabels ? " has-labels" : ""}`}>
      {props.classic ? (
        <>
          {props.current ? <Check className="n-tile-check" size={10} strokeWidth={3} /> : null}
          {icon}
        </>
      ) : (
        // Glass rounds its corners too far for a corner mark: the mark is the
        // icon's badge, so it stays inside the glass with or without labels.
        <span className="n-tile-icon-wrap">
          {icon}
          {props.current ? (
            <span className="n-tile-badge" aria-hidden>
              <Check size={7} strokeWidth={3.5} />
            </span>
          ) : null}
        </span>
      )}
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
