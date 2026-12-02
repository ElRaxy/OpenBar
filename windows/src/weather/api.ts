// SPDX-License-Identifier: GPL-3.0-or-later
export type Place = { name: string; latitude: number; longitude: number };
type Series = { time: number[]; weather_code: number[] };
export type Forecast = {
  timezone: string;
  current: { time: number; temperature_2m: number; apparent_temperature: number; weather_code: number };
  hourly: Series & { temperature_2m: number[] };
  daily: Series & { temperature_2m_min: number[]; temperature_2m_max: number[] };
};
export function placeFrom(value: string): Place | undefined {
  try {
    const place = JSON.parse(value) as Place;
    if (typeof place.name === "string" && Number.isFinite(place.latitude) && Number.isFinite(place.longitude))
      return place;
  } catch {
    // No saved place.
  }
}
async function request<T>(url: string, params: Record<string, string>, signal: AbortSignal): Promise<T> {
  const response = await fetch(url + "?" + new URLSearchParams(params), {
    signal: AbortSignal.any([signal, AbortSignal.timeout(10000)]),
  });
  if (!response.ok) throw new Error("Open-Meteo request failed");
  return response.json();
}
export async function search(name: string, signal: AbortSignal) {
  const { results = [] } = await request<{ results?: (Place & { admin1?: string; country?: string })[] }>(
    "https://geocoding-api.open-meteo.com/v1/search",
    { name, count: "6" },
    signal,
  );
  return results.map(({ name, admin1, country, latitude, longitude }) => ({
    name: [...new Set([name, admin1, country].filter(Boolean))].join(", "),
    latitude,
    longitude,
  }));
}
export function forecast(place: Place, signal: AbortSignal) {
  return request<Forecast>(
    "https://api.open-meteo.com/v1/forecast",
    {
      latitude: String(place.latitude),
      longitude: String(place.longitude),
      current: "temperature_2m,apparent_temperature,weather_code",
      hourly: "temperature_2m,weather_code",
      daily: "weather_code,temperature_2m_min,temperature_2m_max",
      timezone: "auto",
      timeformat: "unixtime",
      forecast_days: "6",
    },
    signal,
  );
}
export function condition(code: number): [string, string] {
  if (code === 0) return ["☀", "Clear"];
  if (code <= 2) return ["⛅", "Partly cloudy"];
  if (code === 3) return ["☁", "Cloudy"];
  if (code <= 48) return ["🌫", "Fog"];
  if (code <= 57) return ["🌦", "Drizzle"];
  if (code <= 67 || (code >= 80 && code <= 82)) return ["🌧", "Rain"];
  if (code <= 86) return ["❄", "Snow"];
  return ["⛈", "Thunderstorms"];
}
