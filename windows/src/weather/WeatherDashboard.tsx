// SPDX-License-Identifier: GPL-3.0-or-later

import { openUrl } from "@tauri-apps/plugin-opener";
import {
  CalendarDays,
  Cloud,
  CloudDrizzle,
  CloudFog,
  CloudLightning,
  CloudMoon,
  CloudRain,
  CloudSnow,
  CloudSun,
  Clock3,
  Droplet,
  MapPin,
  Moon,
  Sun,
  Sunrise,
  Umbrella,
  Wind,
  type LucideIcon,
} from "lucide-react";
import { type CSSProperties, useEffect, useRef } from "react";
import { dateTimeFormat, formattingLocale, getRegionalSettings, t, tf } from "../i18n";
import type { IslandSettings } from "../island/settings";
import { inTauri } from "../shared/bridge";
import { condition, type Forecast, type WeatherValue } from "./api";

const icons = {
  unknown: Cloud,
  clear: Sun,
  "partly-cloudy": CloudSun,
  cloudy: Cloud,
  fog: CloudFog,
  drizzle: CloudDrizzle,
  rain: CloudRain,
  snow: CloudSnow,
  storm: CloudLightning,
};
const bearings = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"] as const;
const compassLabels = [
  { mark: "N", x: 50, y: 14 },
  { mark: "E", x: 86, y: 50 },
  { mark: "S", x: 50, y: 86 },
  { mark: "W", x: 14, y: 50 },
] as const;
const isValue = (value: WeatherValue): value is number => typeof value === "number" && Number.isFinite(value);
const fraction = (value: number) => Math.max(0, Math.min(1, value));

function weatherGlyph(sky: ReturnType<typeof condition>, night: boolean) {
  if (sky === "clear" && night) return Moon;
  if (sky === "partly-cloudy" && night) return CloudMoon;
  return icons[sky];
}

function WeatherIcon({ code, night = false }: { code: WeatherValue; night?: boolean }) {
  const sky = condition(code);
  const Icon = weatherGlyph(sky, night);
  return (
    <span className="wx-symbol" role="img" aria-label={t(`windows.weather.condition.${sky}`)}>
      <Icon size={16} strokeWidth={1.7} aria-hidden />
    </span>
  );
}

function AnimatedWeatherIcon({ sky, night }: { sky: ReturnType<typeof condition>; night: boolean }) {
  const falling = sky === "rain" || sky === "drizzle" || sky === "snow";
  const Icon = falling ? Cloud : weatherGlyph(sky, night);
  return (
    <div className="wx-condition-icon" data-sky={sky} data-night={night || undefined} aria-hidden="true">
      {sky === "cloudy" && <Cloud className="wx-condition-cloud-back" strokeWidth={1.45} />}
      <Icon className="wx-condition-glyph" strokeWidth={1.45} />
      {falling && (
        <div className="wx-condition-precip">
          <i />
          <i />
          <i />
        </div>
      )}
    </div>
  );
}

function CardTitle({ icon: Icon, children }: { icon: LucideIcon; children: string }) {
  return (
    <h2 className="wx-card-title">
      <Icon aria-hidden size={14} strokeWidth={1.7} />
      <span>{children}</span>
    </h2>
  );
}

function WindCard({
  current,
  imperial,
  number,
}: {
  current: Forecast["current"];
  imperial: boolean;
  number: (value: number) => string;
}) {
  const { wind_speed_10m: speed, wind_gusts_10m: gust, wind_direction_10m: direction } = current;
  const angle = isValue(direction) ? ((direction % 360) + 360) % 360 : undefined;
  const bearing = angle === undefined ? undefined : bearings[Math.round(angle / 45) % 8]!;
  const units = imperial ? "mph" : "m/s";
  const wind = (value: WeatherValue) => (isValue(value) ? number(value * (imperial ? 2.236936 : 1)) : "–");
  return (
    <section className="wx-card wx-wind" aria-label={t("windows.weather.wind")}>
      <CardTitle icon={Wind}>{t("windows.weather.wind")}</CardTitle>
      <div className="wx-wind-body">
        <svg className="wx-compass" viewBox="0 0 100 100" aria-hidden="true">
          <circle className="wx-compass-rim" cx="50" cy="50" r="48" />
          <circle className="wx-compass-ticks" cx="50" cy="50" r="43" pathLength="60" />
          {compassLabels.map(({ mark, x, y }) => (
            <text key={mark} x={x} y={y} textAnchor="middle" dominantBaseline="central">
              {t(`windows.weather.direction.${mark}`)}
            </text>
          ))}
          {angle !== undefined && (
            <g className="wx-compass-needle" style={{ "--wx-bearing": `${angle}deg` } as CSSProperties}>
              <path className="wx-compass-tail" d="M50 50v23" />
              <path d="M50 50V26m-6 7 6-7 6 7" />
              <circle cx="50" cy="50" r="3" />
            </g>
          )}
        </svg>
        <div className="wx-wind-stat">
          <div className="wx-wind-speed">
            <strong>{wind(speed)}</strong> <span>{units}</span>
          </div>
          <dl>
            <div>
              <dt>{t("windows.weather.gusts")}</dt>
              <dd>{isValue(gust) ? `${wind(gust)} ${units}` : "–"}</dd>
            </div>
            <div>
              <dt>{t("windows.weather.windFrom")}</dt>
              <dd>
                {bearing && angle !== undefined
                  ? `${Math.round(angle) % 360}° ${t(`windows.weather.direction.${bearing}`)}`
                  : "–"}
              </dd>
            </div>
          </dl>
        </div>
      </div>
    </section>
  );
}

function DailyCard({
  daily,
  timeZone,
  temp,
}: {
  daily: Forecast["daily"];
  timeZone: string;
  temp: (value: WeatherValue) => string;
}) {
  const days = daily.time.slice(1, 6).map((time, index) => ({
    time,
    code: daily.weather_code[index + 1],
    low: daily.temperature_2m_min[index + 1],
    high: daily.temperature_2m_max[index + 1],
  }));
  const values = days.flatMap(({ low, high }) => [low, high]).filter(isValue);
  const min = Math.min(...values);
  const span = Math.max(1, Math.max(...values) - min);
  const day = dateTimeFormat({ timeZone, weekday: "short" });
  const fullDay = dateTimeFormat({ timeZone, weekday: "long" });
  return (
    <section className="wx-card wx-daily" aria-label={t("windows.weather.fiveDay")}>
      <CardTitle icon={CalendarDays}>{t("windows.weather.fiveDay")}</CardTitle>
      <ul className="wx-days">
        {days.map(({ time, code, low, high }) => (
          <li key={time}>
            <span className="wx-weekday" title={fullDay.format(time * 1000)}>
              {day.format(time * 1000)}
            </span>
            <WeatherIcon code={code} />
            <span className="wx-muted">{temp(low)}</span>
            <span className="wx-range" aria-hidden="true">
              {isValue(low) && isValue(high) && (
                <i
                  style={{
                    insetInlineStart: `min(${((low - min) / span) * 100}%, 100% - 3px)`,
                    inlineSize: `max(3px, ${((high - low) / span) * 100}%)`,
                  }}
                />
              )}
            </span>
            <b>{temp(high)}</b>
          </li>
        ))}
      </ul>
    </section>
  );
}

function ContextCards({
  data,
  next,
  imperial,
  number,
  hour,
}: {
  data: Forecast;
  next: number;
  imperial: boolean;
  number: (value: number) => string;
  hour: Intl.DateTimeFormat;
}) {
  const { hourly, current, daily } = data;
  const index = next < 0 ? hourly.time.length - 1 : next - 1;
  const uv = hourly.uv_index?.[index];
  const visibility = hourly.visibility?.[index];
  const humidity = current.relative_humidity_2m;
  const rain = next < 0 ? [] : (hourly.precipitation?.slice(next, next + 24) ?? []);
  const total = rain.length === 24 && rain.every(isValue) ? rain.reduce((sum, value) => sum + value, 0) : undefined;
  const chance = next < 0 ? [] : (hourly.precipitation_probability?.slice(next, next + 24) ?? []).filter(isValue);
  const sunrise = daily.sunrise?.[0];
  const sunset = daily.sunset?.[0];
  const solarProgress =
    isValue(sunrise) && isValue(sunset) && sunset > sunrise
      ? fraction((current.time - sunrise) / (sunset - sunrise))
      : undefined;
  return (
    <div className="wx-context">
      {isValue(uv) && (
        <section className="wx-card wx-stat">
          <CardTitle icon={Sun}>{t("windows.weather.uv")}</CardTitle>
          <strong>{number(uv)}</strong>
          <div className="wx-uv-meter" aria-hidden="true">
            <i style={{ insetInlineStart: `${fraction(uv / 11) * 100}%` }} />
          </div>
        </section>
      )}
      {isValue(humidity) && (
        <section className="wx-card wx-stat">
          <CardTitle icon={Droplet}>{t("windows.weather.humidity")}</CardTitle>
          <strong>
            {number(humidity)}
            <small>%</small>
          </strong>
          {isValue(visibility) && (
            <span>
              {tf(
                "windows.weather.visibility",
                `${number(visibility / (imperial ? 1609.344 : 1000))} ${imperial ? "mi" : "km"}`,
              )}
            </span>
          )}
        </section>
      )}
      {total !== undefined && (
        <section className="wx-card wx-stat" aria-label={t("windows.weather.nextDayRain")}>
          <CardTitle icon={Umbrella}>{t("windows.weather.precipitation")}</CardTitle>
          <strong>
            {imperial
              ? new Intl.NumberFormat(formattingLocale(), { maximumFractionDigits: 2 }).format(total / 25.4)
              : number(total)}{" "}
            <small>{imperial ? "in" : "mm"}</small>
          </strong>
          {chance.length > 0 && <span>{tf("windows.weather.rainChance", number(Math.max(...chance)) + "%")}</span>}
        </section>
      )}
      {solarProgress !== undefined && sunrise != null && sunset != null && (
        <section className="wx-card wx-stat wx-daylight">
          <CardTitle icon={Sunrise}>{t("windows.weather.daylight")}</CardTitle>
          <svg className="wx-sun-arc" viewBox="0 0 100 28" aria-hidden="true">
            <path className="wx-sun-horizon" d="M4 24h92" />
            <path d="M4 24Q50 -12 96 24" />
            <circle cx={4 + 92 * solarProgress} cy={24 - 72 * solarProgress * (1 - solarProgress)} r="3" />
          </svg>
          <div className="wx-sun-times">
            <time dateTime={new Date(sunrise * 1000).toISOString()} title={t("windows.weather.sunrise")}>
              {hour.format(sunrise * 1000)}
            </time>
            <time dateTime={new Date(sunset * 1000).toISOString()} title={t("windows.weather.sunset")}>
              {hour.format(sunset * 1000)}
            </time>
          </div>
        </section>
      )}
    </div>
  );
}

export function WeatherDashboard({
  data,
  at,
  place,
  unit,
  clock,
  height,
}: {
  data: Forecast;
  at: number;
  place: string;
  unit: IslandSettings["weatherUnit"];
  clock: IslandSettings["weatherClock"];
  height: number;
}) {
  const viewportRef = useRef<HTMLDivElement>(null);
  const contentRef = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const viewport = viewportRef.current;
    const content = contentRef.current;
    if (!viewport || !content) return;
    const updateFade = () => {
      viewport.parentElement?.toggleAttribute(
        "data-more-weather",
        viewport.scrollTop + viewport.clientHeight < viewport.scrollHeight - 1,
      );
    };
    const resize = new ResizeObserver(updateFade);
    resize.observe(viewport);
    resize.observe(content);
    viewport.addEventListener("scroll", updateFade, { passive: true });
    updateFade();
    return () => {
      resize.disconnect();
      viewport.removeEventListener("scroll", updateFade);
    };
  }, []);

  const { current, hourly, daily, timezone } = data;
  const region = getRegionalSettings().region;
  const fahrenheit = unit === "f" || (unit === "system" && ["US", "BS", "BZ", "KY", "PW", "FM", "MH"].includes(region));
  const imperial = region === "US";
  const number = new Intl.NumberFormat(formattingLocale(), { maximumFractionDigits: 1 }).format;
  const temp = (value: WeatherValue) =>
    isValue(value) ? `${String(Math.round(fahrenheit ? (value * 9) / 5 + 32 : value)).replace("-", "−")}°` : "–";
  const hour = dateTimeFormat({
    timeZone: timezone,
    hour: "numeric",
    minute: "2-digit",
    ...(clock === "system" ? {} : { hour12: clock === "12" }),
  });
  const sky = condition(current.weather_code);
  const next = hourly.time.findIndex((time) => time > current.time);
  const times = next < 0 ? [] : hourly.time.slice(next, next + 12);
  const [city, ...regionNames] = place.split(/,\s*/);
  const wind = [current.wind_speed_10m, current.wind_direction_10m, current.wind_gusts_10m].some(isValue);
  const updated = tf("windows.weather.updated", dateTimeFormat({ dateStyle: "short", timeStyle: "short" }).format(at));
  const source = "Open-Meteo · CC BY 4.0";

  return (
    <div className="wx-scroll-frame">
      <div
        ref={viewportRef}
        className="weather-page"
        style={{ maxHeight: height }}
        tabIndex={0}
        aria-label={t("windows.weather.title")}
      >
        <div ref={contentRef} className="wx-scroll-content">
          <section className="wx-card wx-overview">
            <div className="wx-hero">
              <div className="wx-location" title={place}>
                <MapPin size={13} aria-hidden />
                <h2>{city}</h2>
              </div>
              {regionNames.length > 0 && <div className="wx-region">{regionNames.join(", ")}</div>}
              <div className="wx-conditions">
                <AnimatedWeatherIcon key={sky} sky={sky} night={current.is_day === 0} />
                <div className="wx-current">
                  <strong>{temp(current.temperature_2m)}</strong>
                  {isValue(current.temperature_2m) && <span>{fahrenheit ? "F" : "C"}</span>}
                </div>
              </div>
              <div className="wx-summary">
                <b>{t(`windows.weather.condition.${sky}`)}</b>
                {isValue(current.apparent_temperature) && (
                  <span>{tf("windows.weather.feelsLike", temp(current.apparent_temperature))}</span>
                )}
                <span className="wx-extremes">
                  <span>{tf("windows.weather.high", temp(daily.temperature_2m_max[0]))}</span>
                  <span>{tf("windows.weather.low", temp(daily.temperature_2m_min[0]))}</span>
                </span>
              </div>
            </div>
            {times.length > 0 && (
              <section className="wx-hourly" aria-label={t("windows.weather.hourly")}>
                <CardTitle icon={Clock3}>{t("windows.weather.hourly")}</CardTitle>
                <div className="wx-hours" tabIndex={0} data-hour12={hour.resolvedOptions().hour12 || undefined}>
                  {times.map((time, index) => (
                    <div key={time}>
                      <time dateTime={new Date(time * 1000).toISOString()}>{hour.format(time * 1000)}</time>
                      <WeatherIcon
                        code={hourly.weather_code[next + index]}
                        night={hourly.is_day?.[next + index] === 0}
                      />
                      <b>{temp(hourly.temperature_2m[next + index])}</b>
                    </div>
                  ))}
                </div>
              </section>
            )}
          </section>

          <div className={`wx-pair${wind ? "" : " wx-pair-single"}`}>
            <DailyCard daily={daily} timeZone={timezone} temp={temp} />
            {wind && <WindCard current={current} imperial={imperial} number={number} />}
          </div>
          <ContextCards data={data} next={next} imperial={imperial} number={number} hour={hour} />
          <small className="wx-updated">
            <a
              href="https://open-meteo.com/en/license"
              target="_blank"
              rel="noreferrer"
              title={source}
              aria-label={`${updated} · ${source}`}
              onClick={(event) => {
                if (!inTauri) return;
                event.preventDefault();
                void openUrl(event.currentTarget.href);
              }}
            >
              {updated}
            </a>
          </small>
        </div>
      </div>
    </div>
  );
}
