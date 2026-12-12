// SPDX-License-Identifier: GPL-3.0-or-later

import { create } from "zustand";
import { useEffect } from "react";
import { CloudSun } from "lucide-react";
import { t, useLocale } from "../i18n";
import { modulesOf, useIsland } from "../island/store";
import { EmptyState } from "../island/views/Controls";
import { pages, type PageProps } from "../island/views/Expanded";
import { forecast, placeFrom, type Forecast } from "./api";
import { WeatherDashboard } from "./WeatherDashboard";
import "./weather.css";

type Cache = { at: number; data: Forecast; schema?: 1 };
const interval = 30 * 60 * 1000;
const useForecast = create<{ cache?: Cache; loading: boolean }>(() => ({ loading: false }));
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
  if (!place) {
    useForecast.setState({ cache: undefined, loading: false });
    return;
  }

  const cacheKey = "openbar.weather." + JSON.stringify([place.latitude, place.longitude]);
  let cache: Cache | undefined;
  try {
    cache = JSON.parse(localStorage.getItem(cacheKey) ?? "null") ?? undefined;
  } catch {
    // Storage is optional.
  }
  useForecast.setState({ cache, loading: !cache && !attempts.has(cacheKey) });
  const controller = new AbortController();
  let timer: ReturnType<typeof setTimeout>;
  function schedule() {
    // Older caches still render while the first detailed forecast is fetched.
    const last = Math.max(attempts.get(cacheKey) ?? 0, cache?.schema === 1 ? cache.at : 0);
    timer = setTimeout(refresh, Math.max(0, last + interval - Date.now()));
  }
  async function refresh() {
    if (!place || controller.signal.aborted) return;
    attempts.set(cacheKey, Date.now());
    useForecast.setState({ loading: true });
    try {
      const data = await forecast(place, controller.signal);
      if (controller.signal.aborted) return;
      cache = { at: Date.now(), data, schema: 1 };
      useForecast.setState({ cache });
      localStorage.setItem(cacheKey, JSON.stringify(cache));
    } catch {
      // Keep the last forecast and retry at the next scheduled refresh.
    } finally {
      if (!controller.signal.aborted) {
        useForecast.setState({ loading: false });
        schedule();
      }
    }
  }
  stop = () => {
    controller.abort();
    clearTimeout(timer);
  };
  schedule();
}

function WeatherPage({ height }: PageProps) {
  useLocale();
  const setPageContent = useIsland((state) => state.setPageContent);
  const { cache, loading } = useForecast();
  const place = useIsland((state) => placeFrom(state.settings.weatherPlace)?.name);
  const unit = useIsland((state) => state.settings.weatherUnit);
  const clock = useIsland((state) => state.settings.weatherClock);
  const ready = Boolean(cache && place);
  useEffect(() => setPageContent("weather", ready ? 356 : 152), [ready, setPageContent]);

  if (!cache || !place) {
    const detail = !place ? "choosePlace" : loading ? "loading" : "unavailable";
    return (
      <EmptyState icon={CloudSun} title={place ?? t("windows.weather.title")} detail={t(`windows.weather.${detail}`)} />
    );
  }
  return (
    <WeatherDashboard
      key={place}
      place={place}
      at={cache.at}
      data={cache.data}
      unit={unit}
      clock={clock}
      height={height}
    />
  );
}

pages.weather = { Page: WeatherPage, responsive: true };
useIsland.subscribe((state, previous) => {
  if (state.settings !== previous.settings) syncWeather();
});
syncWeather();
