// SPDX-License-Identifier: GPL-3.0-or-later

import { CalendarArrowDown, FileUp, LoaderCircle, Trash2 } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { t, tf, useLocale } from "../i18n";
import { usePageLayer } from "../island/pageLayer";
import { bridge } from "../shared/bridge";
import { calendarView, receive, useCalendar } from "./store";
import type { ImportedCalendar } from "./types";

const close = () => useCalendar.setState({ importing: false });

async function fileKey(text: string) {
  const contents = new TextEncoder().encode(text.replace(/\r\n/g, "\n"));
  const hash = await crypto.subtle.digest("SHA-256", contents);
  return Array.from(new Uint8Array(hash), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

export function CalendarImport() {
  useLocale();
  const [address, setAddress] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [calendars, setCalendars] = useState<ImportedCalendar[]>([]);
  const [confirm, setConfirm] = useState<string | null>(null);
  const pending = useRef(false);
  const fileInput = useRef<HTMLInputElement>(null);
  usePageLayer(true, () => {
    if (!pending.current) close();
  });
  useEffect(() => {
    let active = true;
    void bridge.calendar.listImports().then(
      (items) => {
        if (active && items) setCalendars(items);
      },
      () => {
        if (active) setError(t("windows.calendar.listImportsFailed"));
      },
    );
    return () => {
      active = false;
    };
  }, []);

  async function run(file?: File) {
    if (pending.current) return;
    pending.current = true;
    setBusy(true);
    setError("");
    try {
      const { importIcalendar, ImportTooLarge, MAX_ICS_BYTES } = await import("./icalImport");
      if (file && file.size > MAX_ICS_BYTES) throw new Error(t("windows.calendar.importTooLarge"));
      const link = address.trim();
      const text = file ? await file.text() : await bridge.calendar.downloadGoogle(link);
      if (text === undefined) throw new Error(t("windows.calendar.importFailed"));
      let parsed;
      try {
        parsed = importIcalendar(text, t("notchCalendar.untitled"));
      } catch (reason) {
        throw new Error(
          t(reason instanceof ImportTooLarge ? "windows.calendar.importTooLarge" : "windows.calendar.importInvalid"),
        );
      }
      const { events, title, uid } = parsed;
      if (!events.length) throw new Error(t("windows.calendar.importEmpty"));
      const sourceKey = file
        ? `file:${uid || (await fileKey(text))}`
        : `google:${new URL(link).pathname.split("/")[3]}`;
      const sourceName = title || file?.name.replace(/\.ics$/i, "").trim() || t("windows.calendar.importAddressName");
      const snapshot = await bridge.calendar.importEvents(events, {
        key: sourceKey,
        title: Array.from(sourceName).slice(0, 200).join(""),
      });
      if (!snapshot) throw new Error(t("windows.calendar.importFailed"));
      receive(snapshot);
      if (useCalendar.getState().importing) {
        const now = Date.now();
        const first = events.find((event) => event.end > now) ?? events.at(-1)!;
        calendarView.select(first.start);
        useCalendar.setState({ showingMonth: false });
        close();
      }
    } catch (reason) {
      setError(
        typeof reason === "string"
          ? reason
          : reason instanceof Error
            ? reason.message
            : t("windows.calendar.importFailed"),
      );
    } finally {
      pending.current = false;
      setBusy(false);
    }
  }

  async function remove(id: string) {
    if (pending.current) return;
    pending.current = true;
    setBusy(true);
    setError("");
    try {
      const snapshot = await bridge.calendar.deleteImport(id);
      if (!snapshot) throw new Error(t("windows.calendar.removeImportFailed"));
      receive(snapshot);
      setCalendars((items) => items.filter((item) => item.id !== id));
      setConfirm(null);
    } catch (reason) {
      setError(
        typeof reason === "string"
          ? reason
          : reason instanceof Error
            ? reason.message
            : t("windows.calendar.removeImportFailed"),
      );
    } finally {
      pending.current = false;
      setBusy(false);
    }
  }

  return (
    <form
      className="cal-editor cal-import"
      aria-label={t("windows.calendar.import")}
      onSubmit={(event) => {
        event.preventDefault();
        if (address.trim()) void run();
      }}
    >
      <fieldset className="cal-editor-fields" disabled={busy}>
        <label className="cal-editor-title">
          <span className="cal-field-label">{t("windows.calendar.importAddress")}</span>
          <input
            type="password"
            inputMode="url"
            autoComplete="off"
            spellCheck={false}
            autoFocus
            maxLength={4096}
            value={address}
            onChange={(event) => {
              setAddress(event.target.value);
              setError("");
            }}
          />
        </label>
        <p className="cal-import-hint">{t("windows.calendar.importHint")}</p>
        <input
          ref={fileInput}
          type="file"
          accept=".ics,text/calendar"
          hidden
          onChange={(event) => {
            const file = event.currentTarget.files?.[0];
            event.currentTarget.value = "";
            if (file) void run(file);
          }}
        />
        {calendars.length > 0 && (
          <section className="cal-import-list" aria-labelledby="cal-import-list-title">
            <h3 id="cal-import-list-title">{t("windows.calendar.importedCalendars")}</h3>
            <ul>
              {calendars.map((calendar) => {
                const title = calendar.title ?? t("windows.calendar.earlierImports");
                return (
                  <li key={calendar.id} className="cal-import-row">
                    <div className="cal-import-row-name">
                      <strong>{title}</strong>
                      <span>{tf("windows.calendar.importEventCount", calendar.count)}</span>
                    </div>
                    {confirm === calendar.id ? (
                      <div className="cal-import-confirm">
                        <span>{t("windows.calendar.removeImportConfirm")}</span>
                        <button type="button" className="n-pill-button" onClick={() => setConfirm(null)}>
                          {t("windows.calendar.cancel")}
                        </button>
                        <button
                          type="button"
                          className="n-pill-button cal-import-delete"
                          onClick={() => void remove(calendar.id)}
                        >
                          {t("windows.calendar.removeImport")}
                        </button>
                      </div>
                    ) : (
                      <button
                        type="button"
                        className="n-icon-button"
                        title={t("windows.calendar.removeImport")}
                        aria-label={tf("windows.calendar.removeImportLabel", title)}
                        onClick={() => setConfirm(calendar.id)}
                      >
                        <Trash2 size={15} aria-hidden />
                      </button>
                    )}
                  </li>
                );
              })}
            </ul>
          </section>
        )}
      </fieldset>
      {error && (
        <p className="cal-editor-error" role="alert">
          {error}
        </p>
      )}
      <div className="cal-import-actions">
        <button type="button" className="n-pill-button" onClick={close} disabled={busy}>
          {t("windows.calendar.cancel")}
        </button>
        <button type="button" className="n-pill-button" onClick={() => fileInput.current?.click()} disabled={busy}>
          <FileUp size={14} aria-hidden /> {t("windows.calendar.importFile")}
        </button>
        <button type="submit" className="n-pill-button is-prominent" disabled={busy || !address.trim()}>
          {busy ? (
            <LoaderCircle className="cal-spinner" size={14} aria-hidden />
          ) : (
            <CalendarArrowDown size={14} aria-hidden />
          )}
          {t(busy ? "windows.calendar.importing" : "windows.calendar.importGoogle")}
        </button>
      </div>
    </form>
  );
}
