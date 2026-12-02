// SPDX-License-Identifier: GPL-3.0-or-later
import { invoke } from "@tauri-apps/api/core";
import { useEffect, useState } from "react";
import { LocateFixed, MapPin, Search } from "lucide-react";
import { sectionEnabled } from "../island/settings";
import { placeFrom, search, type Place } from "../weather/api";
import { useSettings } from "./state";
import { Select, SubRow } from "./ui";
import "../weather/weather.css";

export function WeatherOptions() {
  const settings = useSettings((s) => s.prefs.island);
  const set = useSettings((s) => s.island);
  const active = sectionEnabled(settings, "weather") && !settings.hiddenModules.includes("weather");
  const [query, setQuery] = useState("");
  const [results, setResults] = useState<Place[]>([]);
  const [status, setStatus] = useState("");
  const [locating, setLocating] = useState(false);
  async function locate() {
    setLocating(true);
    setStatus("");
    try {
      const [latitude, longitude] = await invoke<[number, number]>("weather_location");
      const latest = useSettings.getState().prefs.island;
      if (sectionEnabled(latest, "weather") && !latest.hiddenModules.includes("weather")) {
        set("weatherPlace", JSON.stringify({ name: "Current location", latitude, longitude }));
        setQuery("");
      }
    } catch {
      setStatus("Location unavailable. You can still search for a city.");
    } finally {
      setLocating(false);
    }
  }
  useEffect(() => {
    setResults([]);
    setStatus("");
    if (!active || query.trim().length < 2) return;
    const controller = new AbortController();
    const timer = setTimeout(async () => {
      try {
        const places = await search(query.trim(), controller.signal);
        if (controller.signal.aborted) return;
        setResults(places);
        setStatus(places.length ? "" : "No matching cities.");
      } catch {
        if (!controller.signal.aborted) setStatus("City search is unavailable.");
      }
    }, 350);
    return () => {
      clearTimeout(timer);
      controller.abort();
    };
  }, [active, query]);

  return (
    <>
      <p className="st-note">Open-Meteo receives city searches and the coordinates of the selected place.</p>
      {active && (
        <>
          <SubRow title="Place" caption={placeFrom(settings.weatherPlace)?.name ?? "Choose a city"}>
            <div className="weather-search">
              <Search size={16} aria-hidden />
              <input
                aria-label="Search for a city"
                placeholder="Search for a city"
                value={query}
                onChange={(event) => setQuery(event.target.value)}
              />
            </div>
          </SubRow>
          <div className="weather-place-actions">
            <button
              type="button"
              className="st-button weather-locate"
              disabled={locating}
              onClick={() => void locate()}
            >
              <LocateFixed size={15} aria-hidden />
              {locating ? "Locating…" : "Use my location"}
            </button>
          </div>
          {status && (
            <p className="st-note" role="status">
              {status}
            </p>
          )}
          <div className="weather-city-results">
            {results.map((place) => (
              <button
                key={JSON.stringify(place)}
                type="button"
                onClick={() => {
                  set("weatherPlace", JSON.stringify(place));
                  setQuery("");
                }}
              >
                <MapPin size={14} aria-hidden />
                {place.name}
              </button>
            ))}
          </div>
          <SubRow title="Temperature">
            <Select
              label="Temperature"
              value={settings.weatherUnit}
              onChange={(value) => set("weatherUnit", value)}
              options={[
                { value: "system", label: "System" },
                { value: "c", label: "Celsius" },
                { value: "f", label: "Fahrenheit" },
              ]}
            />
          </SubRow>
          <SubRow title="Time format">
            <Select
              label="Time format"
              value={settings.weatherClock}
              onChange={(value) => set("weatherClock", value)}
              options={[
                { value: "system", label: "System" },
                { value: "12", label: "12-hour" },
                { value: "24", label: "24-hour" },
              ]}
            />
          </SubRow>
        </>
      )}
    </>
  );
}
