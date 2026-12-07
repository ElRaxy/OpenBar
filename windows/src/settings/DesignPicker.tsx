// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

// Settings › General › Design: the classic island or Liquid Glass, each shown
// as a small island over a wallpaper so the choice is made by looking. The
// glass one really blurs the wallpaper behind it, as the island does with the
// desktop. The same choice is on the Mac (GeneralSettings.swift).

import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { Palette } from "lucide-react";
import { useEffect, useState } from "react";
import { t, useLocale } from "../i18n";
import type { Design } from "../island/settings";
import { inTauri } from "../shared/bridge";
import { onLinux } from "../shared/platform";
import { useSettings } from "./state";
import { Row } from "./ui";

const DESIGNS: Design[] = ["classic", "glass"];

function Preview({ design }: { design: Design }) {
  return (
    <span className={`st-design-preview is-${design}`} aria-hidden>
      <span className="st-design-wallpaper" />
      {/* A window behind the island: hidden by the classic black, blurred through the glass. */}
      <span className="st-design-window">
        <span />
        <span />
        <span />
        <span />
      </span>
      <span className="st-design-island">
        {Array.from({ length: 6 }, (_, i) => (
          <span key={i} className="st-design-tile" />
        ))}
      </span>
      <span className="st-design-bubble is-left" />
      <span className="st-design-bubble is-right" />
    </span>
  );
}

export function DesignPicker() {
  useLocale();
  const design = useSettings((s) => s.prefs.island.design);
  const set = useSettings((s) => s.island);
  const [solid, setSolid] = useState<"effects" | "hardware" | null>(null);

  // Liquid Glass picked where nothing behind a window can show (transparency
  // effects off, no graphics card): say why the glass looks solid.
  useEffect(() => {
    if (!inTauri || design !== "glass") {
      setSolid(null);
      return;
    }
    let live = true;
    const ask = () =>
      void invoke<"effects" | "hardware" | null>("glass_solid_reason")
        .then((reason) => {
          if (live) setSolid(reason);
        })
        .catch(() => {});
    ask();
    // Transparency effects turned on or off while Settings is open.
    const stop = listen("glass://backdrop", ask);
    return () => {
      live = false;
      void stop.then((unlisten) => unlisten()).catch(() => {});
    };
  }, [design]);

  const label = (d: Design) =>
    d === "glass" ? t("windows.settings.general.designGlass") : t("windows.settings.general.designClassic");

  return (
    <div className="st-design">
      <Row
        icon={Palette}
        title={t("windows.settings.general.design")}
        caption={
          !solid
            ? t("windows.settings.general.designCaption")
            : onLinux()
              ? t("windows.settings.general.designSolidLinux")
              : solid === "effects"
                ? t("windows.settings.general.designSolid")
                : t("windows.settings.general.designSolidHardware")
        }
      />
      <div className="st-design-choices" role="radiogroup" aria-label={t("windows.settings.general.design")}>
        {DESIGNS.map((d) => (
          <button
            key={d}
            type="button"
            role="radio"
            aria-checked={design === d}
            className={`st-design-choice${design === d ? " is-selected" : ""}`}
            onClick={() => set("design", d)}
          >
            <Preview design={d} />
            <span className="st-design-label">{label(d)}</span>
          </button>
        ))}
      </div>
    </div>
  );
}
