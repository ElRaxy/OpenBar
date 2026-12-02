// SPDX-License-Identifier: GPL-3.0-or-later
import { create } from "zustand";
import { useEffect } from "react";
import { Cloud, CloudDrizzle, CloudFog, CloudLightning, CloudRain, CloudSnow, CloudSun, Sun } from "lucide-react";
import { dateTimeFormat } from "../i18n";
import { modulesOf, useIsland } from "../island/store";
import { pages, type PageProps } from "../island/views/Expanded";
import { condition, forecast, placeFrom, type Forecast } from "./api";
import "./weather.css";

type Cache = { at: number; data: Forecast };
const interval = 30 * 60 * 1000;
const useForecast = create<{ cache?: Cache }>(() => ({}));
const attempts = new Map<string, number>();
let key = "";
let stop: (() => void) | undefined;

function syncWeather() {
  const island = useIsland.getState();
  const next = island.settings.enabled && modulesOf(island).includes("weather") ? island.settings.weatherPlace : "";
  if (next === key) return;
  key = next;
  stop?.();
  const place = placeFrom(key);
  useForecast.setState({ cache: undefined });
  if (!place) return;

  const cacheKey = "openbar.weather." + JSON.stringify([place.latitude, place.longitude]);
  let cache: Cache | undefined;
  try {
    cache = JSON.parse(localStorage.getItem(cacheKey) ?? "null") ?? undefined;
  } catch {
    // Storage is optional.
  }
  useForecast.setState({ cache });
  const controller = new AbortController();
  let timer: ReturnType<typeof setTimeout>;
  function schedule() {
    const last = Math.max(attempts.get(cacheKey) ?? 0, cache?.at ?? 0);
    timer = setTimeout(refresh, Math.max(0, last + interval - Date.now()));
  }
  async function refresh() {
    if (!place || controller.signal.aborted) return;
    attempts.set(cacheKey, Date.now());
    try {
      const data = await forecast(place, controller.signal);
      if (controller.signal.aborted) return;
      cache = { at: Date.now(), data };
      useForecast.setState({ cache });
      localStorage.setItem(cacheKey, JSON.stringify(cache));
    } catch {
      // Keep the last forecast and retry at the next scheduled refresh.
    } finally {
      if (!controller.signal.aborted) schedule();
    }
  }
  stop = () => {
    controller.abort();
    clearTimeout(timer);
  };
  schedule();
}

function WeatherPage({ width, height }: PageProps) {
  const taskbar = useIsland((state) => state.settings.shellMode === "taskbar");
  const setPageContent = useIsland((state) => state.setPageContent);
  useEffect(() => setPageContent("weather", 312), [setPageContent]);
  const cache = useForecast((state) => state.cache);
  const place = useIsland((s) => placeFrom(s.settings.weatherPlace)?.name);
  const unit = useIsland((s) => s.settings.weatherUnit);
  const clock = useIsland((s) => s.settings.weatherClock);
  if (!cache) return <p>{place ? "No forecast available." : "Choose a place in Weather settings."}</p>;

  const { current, hourly, daily, timezone } = cache.data;
  const region = new Intl.Locale(dateTimeFormat({}).resolvedOptions().locale).maximize().region ?? "";
  const fahrenheit = unit === "f" || (unit === "system" && ["US", "BS", "BZ", "KY", "PW", "FM", "MH"].includes(region));
  const temp = (value: number | undefined) =>
    typeof value === "number"
      ? Math.round(fahrenheit ? (value * 9) / 5 + 32 : value) + (fahrenheit ? "°F" : "°C")
      : "–";
  const hour = dateTimeFormat({
    timeZone: timezone,
    hour: "numeric",
    minute: "2-digit",
    ...(clock === "system" ? {} : { hour12: clock === "12" }),
  });
  const day = dateTimeFormat({ weekday: "long", timeZone: timezone });
  const [, description] = condition(current.weather_code);
  const next = hourly.time.findIndex((time) => time > current.time);
  const hourLimit = taskbar ? Math.max(1, Math.min(12, Math.floor((width - 2) / 52))) : 12;
  const times = next < 0 ? [] : hourly.time.slice(next, next + hourLimit);
  const mark = (code: number) => {
    const [glyph, label] = condition(code);
    const Icon =
      (
        {
          "☀": Sun,
          "⛅": CloudSun,
          "☁": Cloud,
          "🌫": CloudFog,
          "🌦": CloudDrizzle,
          "🌧": CloudRain,
          "❄": CloudSnow,
          "⛈": CloudLightning,
        } as Record<string, typeof Sun>
      )[glyph] ?? Cloud;
    return (
      <span role="img" aria-label={label}>
        <Icon size={15} strokeWidth={1.75} aria-hidden />
      </span>
    );
  };
  return (
    <div className="weather-page" style={{ maxHeight: height }}>
      <div className="weather-now">
        <strong>
          {mark(current.weather_code)} {temp(current.temperature_2m)}
        </strong>
        <div>
          <b>{place}</b>
          <div>
            {description} · Feels like {temp(current.apparent_temperature)}
          </div>
          <div>
            High {temp(daily.temperature_2m_max[0])} · Low {temp(daily.temperature_2m_min[0])}
          </div>
        </div>
      </div>

      <div
        className={`weather-hours${taskbar ? " is-taskbar" : ""}`}
        tabIndex={taskbar ? undefined : 0}
        aria-label={`Next ${times.length} hours`}
      >
        {times.map((time, index) => (
          <div key={time}>
            <small>{hour.format(time * 1000)}</small>
            {mark(hourly.weather_code[next + index]!)}
            {temp(hourly.temperature_2m[next + index])}
          </div>
        ))}
      </div>
      <ul className="weather-days" aria-label="Next 5 days">
        {daily.time.slice(1, 6).map((time, index) => (
          <li key={time}>
            <span>{day.format(time * 1000)}</span>
            {mark(daily.weather_code[index + 1]!)}
            <span>{temp(daily.temperature_2m_min[index + 1])}</span>
            <b>{temp(daily.temperature_2m_max[index + 1])}</b>
          </li>
        ))}
      </ul>
      <small className="weather-updated">
        Updated {dateTimeFormat({ dateStyle: "short", timeStyle: "short" }).format(cache.at)}
      </small>
    </div>
  );
}

pages.weather = { Page: WeatherPage };
useIsland.subscribe((state, previous) => {
  if (state.settings !== previous.settings) syncWeather();
});
syncWeather();
