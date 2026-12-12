// SPDX-License-Identifier: GPL-3.0-or-later
export type Place = { name: string; latitude: number; longitude: number };
export type WeatherValue = number | null | undefined;
export type Sky = "unknown" | "clear" | "partly-cloudy" | "cloudy" | "fog" | "drizzle" | "rain" | "snow" | "storm";
type Series = { time: number[]; weather_code: WeatherValue[] };
export type Forecast = {
  timezone: string;
  current: {
    time: number;
    temperature_2m: WeatherValue;
    apparent_temperature: WeatherValue;
    weather_code: WeatherValue;
    is_day?: WeatherValue;
    relative_humidity_2m?: WeatherValue;
    wind_speed_10m?: WeatherValue;
    wind_direction_10m?: WeatherValue;
    wind_gusts_10m?: WeatherValue;
  };
  hourly: Series & {
    temperature_2m: WeatherValue[];
    is_day?: WeatherValue[];
    precipitation?: WeatherValue[];
    precipitation_probability?: WeatherValue[];
    uv_index?: WeatherValue[];
    visibility?: WeatherValue[];
  };
  daily: Series & {
    temperature_2m_min: WeatherValue[];
    temperature_2m_max: WeatherValue[];
    sunrise?: WeatherValue[];
    sunset?: WeatherValue[];
  };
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
      current:
        "temperature_2m,apparent_temperature,weather_code,is_day,relative_humidity_2m,wind_speed_10m,wind_direction_10m,wind_gusts_10m",
      hourly: "temperature_2m,weather_code,is_day,precipitation,precipitation_probability,uv_index,visibility",
      daily: "weather_code,temperature_2m_min,temperature_2m_max,sunrise,sunset",
      wind_speed_unit: "ms",
      timezone: "auto",
      timeformat: "unixtime",
      forecast_days: "6",
    },
    signal,
  );
}
export function condition(code: WeatherValue): Sky {
  if (code == null) return "unknown";
  if (code === 0) return "clear";
  if (code <= 2) return "partly-cloudy";
  if (code === 3) return "cloudy";
  if (code <= 48) return "fog";
  if (code <= 57) return "drizzle";
  if (code <= 67 || (code >= 80 && code <= 82)) return "rain";
  if (code <= 86) return "snow";
  return "storm";
}
