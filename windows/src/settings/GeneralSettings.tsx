// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// The island on or off (the Mac's header switch), starting with Windows and update checks.

import { useLocale, t, LANGUAGES, applyLanguage, type LanguagePreference } from "../i18n";

import { Power, RectangleHorizontal, Languages, PanelBottom } from "lucide-react";
import { useEffect, useState } from "react";
import { launchAtLogin } from "../shared/prefs";
import { useSettings } from "./state";
import { T } from "./strings";
import { UpdateRows } from "./UpdateRows";
import { Group, Page, Row, Toggle, Select } from "./ui";
import { probeTaskbar, type TaskbarLayout } from "../taskbar/probe";
import type { ShellMode, TaskbarDisplay, TaskbarSide } from "../island/settings";

export function GeneralSettings() {
  useLocale();
  const enabled = useSettings((s) => s.prefs.island.enabled);
  const language = useSettings((s) => s.prefs.island.language);
  const mode = useSettings((s) => s.prefs.island.shellMode);
  const side = useSettings((s) => s.prefs.island.taskbarSide);
  const display = useSettings((s) => s.prefs.island.taskbarDisplay);
  const openOnAsk = useSettings((s) => s.prefs.island.taskbarOpenOnSessionAsk);
  const [taskbar, setTaskbar] = useState<TaskbarLayout | null>(null);
  const loaded = useSettings((s) => s.loaded);
  const set = useSettings((s) => s.island);
  const [login, setLogin] = useState<boolean | null>(null);
  const [loginError, setLoginError] = useState<string | null>(null);
  useEffect(() => {
    if (loaded) void applyLanguage(language);
  }, [language, loaded]);

  useEffect(() => {
    void launchAtLogin.get().then(setLogin);
  }, []);

  useEffect(() => {
    let live = true;
    let busy = false;
    const update = () => {
      if (busy) return;
      busy = true;
      void probeTaskbar(true)
        .then((layout) => {
          if (live) setTaskbar(layout);
        })
        .finally(() => {
          busy = false;
        });
    };
    update();
    const timer = window.setInterval(update, 2000);
    return () => {
      live = false;
      window.clearInterval(timer);
    };
  }, []);

  return (
    <Page title={T.nav.general}>
      <Group>
        <Row icon={Languages} title={t("s.languageLabel")} caption={t("windows.settings.languageCaption")}>
          <Select<LanguagePreference>
            className="st-language"
            label={t("s.languageLabel")}
            value={language}
            options={[{ value: "auto", label: t("notch.automatic") }, ...LANGUAGES]}
            onChange={(value) => set("language", value)}
          />
        </Row>
        <Row icon={RectangleHorizontal} title={T.general.island} caption={T.general.islandCaption}>
          <Toggle label={T.general.island} checked={enabled} onChange={(on) => set("enabled", on)} />
        </Row>
        <Row
          icon={PanelBottom}
          title={t("windows.taskbar.showAs")}
          caption={
            taskbar && !taskbar.supported
              ? t(
                  taskbar.reason === "wayland"
                    ? "windows.taskbar.waylandUnavailable"
                    : taskbar.reason === "gnome"
                      ? "windows.taskbar.gnomeUnavailable"
                      : taskbar.reason === "position"
                        ? "windows.taskbar.positionUnavailable"
                        : "windows.taskbar.unavailable",
                )
              : undefined
          }
        >
          <Select<ShellMode>
            label={t("windows.taskbar.showAs")}
            value={mode}
            options={[
              { value: "island", label: t("windows.taskbar.island") },
              { value: "taskbar", label: t("windows.taskbar.taskbar"), disabled: !taskbar?.supported },
            ]}
            onChange={(value) => set("shellMode", value)}
          />
        </Row>
        {mode === "taskbar" ? (
          <>
            <Row
              title={t("windows.taskbar.side")}
              caption={taskbar?.leftAligned ? t("windows.taskbar.leftUnavailable") : undefined}
            >
              <Select<TaskbarSide>
                label={t("windows.taskbar.side")}
                value={taskbar?.leftAligned ? "right" : side}
                disabled={!taskbar?.supported}
                options={[
                  { value: "left", label: t("windows.taskbar.left"), disabled: taskbar?.leftAligned },
                  { value: "right", label: t("windows.taskbar.right") },
                ]}
                onChange={(value) => set("taskbarSide", value)}
              />
            </Row>
            <Row title={t("windows.taskbar.display")}>
              <Select<TaskbarDisplay>
                label={t("windows.taskbar.display")}
                value={display}
                disabled={!taskbar?.supported}
                options={[
                  { value: "primary", label: t("windows.taskbar.primary") },
                  { value: "all", label: t("windows.taskbar.all") },
                ]}
                onChange={(value) => set("taskbarDisplay", value)}
              />
            </Row>
            <Row title={t("windows.taskbar.openOnAsk")}>
              <Toggle
                label={t("windows.taskbar.openOnAsk")}
                checked={openOnAsk}
                disabled={!taskbar?.supported}
                onChange={(on) => set("taskbarOpenOnSessionAsk", on)}
              />
            </Row>
          </>
        ) : null}
        <Row
          icon={Power}
          title={T.general.login}
          caption={loginError ? <span className="st-error">{loginError}</span> : T.general.loginCaption}
        >
          <Toggle
            label={T.general.login}
            checked={login ?? false}
            disabled={login === null}
            onChange={(on) => {
              setLogin(on);
              setLoginError(null);
              launchAtLogin
                .set(on)
                .then(setLogin)
                .catch((e: unknown) => {
                  setLogin(!on);
                  setLoginError(String(e));
                });
            }}
          />
        </Row>
      </Group>

      <Group title={t("s.updatesSection")}>
        <UpdateRows />
      </Group>
    </Page>
  );
}
