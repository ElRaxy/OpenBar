// SPDX-License-Identifier: GPL-3.0-or-later
import Combine
import CoreLocation
import Foundation
import SwiftUI

private struct WeatherPlace: Codable, Hashable {
    let name: String
    let latitude: Double
    let longitude: Double
    let admin1: String?
    let country: String?

    var title: String {
        [name, admin1, country].compactMap { $0 }.joined(separator: ", ")
    }

    var coordinateKey: String { "\(latitude),\(longitude)" }
}

/// Every field past the first three is optional, so a cache saved before the
/// detailed forecast still decodes and shows while the new one loads.
private struct WeatherForecast: Codable {
    struct Current: Codable {
        let time: Double
        let temperature_2m: Double?
        let apparent_temperature: Double?
        let weather_code: Int?
        var is_day: Int?
        var relative_humidity_2m: Double?
        var wind_speed_10m: Double?
        var wind_direction_10m: Double?
        var wind_gusts_10m: Double?
    }

    struct Series: Codable {
        let time: [Double]
        let weather_code: [Int?]
        var temperature_2m: [Double?]?
        var temperature_2m_min: [Double?]?
        var temperature_2m_max: [Double?]?
        var is_day: [Int?]?
        var precipitation: [Double?]?
        var precipitation_probability: [Double?]?
        var uv_index: [Double?]?
        var visibility: [Double?]?
        var sunrise: [Double?]?
        var sunset: [Double?]?
    }

    let timezone: String
    let current: Current
    let hourly: Series
    let daily: Series
}

private struct WeatherCache: Codable {
    let date: Date
    let forecast: WeatherForecast
    /// 1 once the forecast carries wind, UV, rain and daylight.
    var schema: Int?
}

private func weatherRequest<T: Decodable>(_ host: String, _ path: String, _ parameters: [String: String]) async throws -> T {
    var url = URLComponents()
    url.scheme = "https"
    url.host = host
    url.path = path
    url.queryItems = parameters.map { URLQueryItem(name: $0.key, value: $0.value) }
    guard let address = url.url else { throw URLError(.badURL) }
    let request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
    let (data, response) = try await URLSession.shared.data(for: request)
    guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
        throw URLError(.badServerResponse)
    }
    return try JSONDecoder().decode(T.self, from: data)
}

@MainActor final class WeatherStore: ObservableObject {
    static let shared = WeatherStore()
    @Published fileprivate var cache: WeatherCache?
    @Published fileprivate var loading = false
    private var task: Task<Void, Never>?
    private var key: String?
    private var attempts: [String: Date] = [:]
    private var observation: Any?
    private let interval: TimeInterval = 1800

    private init() {
        observation = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.sync() }
        }
        sync()
    }

    func sync() {
        let defaults = UserDefaults.standard
        let data = defaults.data(forKey: DefaultsKey.notchWeatherPlace) ?? Data()
        let place = try? JSONDecoder().decode(WeatherPlace.self, from: data)
        let active = NotchSupport.isEnabled(in: defaults) && NotchSupport.modules(in: defaults).contains(.weather)
        let next = active ? place?.coordinateKey : nil
        guard key != next else { return }
        key = next
        task?.cancel()
        cache = nil
        loading = false
        guard let next, let place else { return }
        let cacheKey = "notchWeatherCache." + next
        if let saved = defaults.data(forKey: cacheKey) {
            cache = try? JSONDecoder().decode(WeatherCache.self, from: saved)
        }
        loading = cache == nil && attempts[next] == nil
        task = Task {
            while !Task.isCancelled {
                // An older cache still shows while the first detailed forecast loads.
                let fresh = cache?.schema == 1 ? cache?.date : nil
                let last = max(attempts[next] ?? .distantPast, fresh ?? .distantPast)
                let delay = last.addingTimeInterval(interval).timeIntervalSinceNow
                if delay > 0 {
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                }
                guard !Task.isCancelled, key == next else { return }
                attempts[next] = Date()
                loading = true
                do {
                    let forecast: WeatherForecast = try await weatherRequest("api.open-meteo.com", "/v1/forecast", [
                        "latitude": String(place.latitude), "longitude": String(place.longitude),
                        "current": "temperature_2m,apparent_temperature,weather_code,is_day,relative_humidity_2m,wind_speed_10m,wind_direction_10m,wind_gusts_10m",
                        "hourly": "temperature_2m,weather_code,is_day,precipitation,precipitation_probability,uv_index,visibility",
                        "daily": "weather_code,temperature_2m_min,temperature_2m_max,sunrise,sunset",
                        "wind_speed_unit": "ms",
                        "timezone": "auto", "timeformat": "unixtime", "forecast_days": "6"
                    ])
                    guard !Task.isCancelled, key == next else { return }
                    let result = WeatherCache(date: Date(), forecast: forecast, schema: 1)
                    cache = result
                    defaults.set(try JSONEncoder().encode(result), forKey: cacheKey)
                } catch {
                    // Keep the last successful forecast.
                }
                guard !Task.isCancelled, key == next else { return }
                loading = false
            }
        }
    }
}

private extension Array {
    subscript(weather index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

private func weatherValue(_ series: [Double?]?, _ index: Int) -> Double? {
    guard let value = series?[weather: index] ?? nil, value.isFinite else { return nil }
    return value
}

private func weatherFraction(_ value: Double) -> Double { min(1, max(0, value)) }

private enum WeatherInk {
    static let muted = Color(white: 0.67)
    static let title = Color(white: 0.81)
    static let glyph = Color(white: 0.89)
    static let rule = Color.white.opacity(0.07)
}

@MainActor struct NotchWeatherView: View {
    let size: CGSize
    @ObservedObject private var store = WeatherStore.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.notchWeatherPlace) private var placeData = Data()
    @AppStorage(DefaultsKey.notchWeatherUnit) private var unit = "system"
    @AppStorage(DefaultsKey.notchWeatherClock) private var clock = "system"

    private var place: WeatherPlace? { try? JSONDecoder().decode(WeatherPlace.self, from: placeData) }

    var body: some View {
        let text = FeatureStrings.notchWeather(l10n.language)
        if let cache = store.cache, let place {
            let locale = l10n.language.formattingLocale()
            ScrollView {
                WeatherDashboard(forecast: cache.forecast, updated: cache.date, place: place,
                                 width: size.width, unit: unit, clock: clock, text: text, locale: locale)
                    .id(place.coordinateKey)
            }
            .scrollIndicators(.automatic)
            .notchScrollEdgeFade()
            .environment(\.locale, locale)
        } else {
            NotchEmptyView(symbol: NotchModule.weather.symbol,
                           message: place == nil ? text.choosePlace : store.loading ? text.loading : text.unavailable)
        }
    }
}

/// The whole forecast as cards: conditions and the next hours on top, then the
/// week beside the wind, then the smaller readings. Columns give way as the
/// island narrows, at the same widths the Windows panel uses.
private struct WeatherDashboard: View {
    let forecast: WeatherForecast
    let updated: Date
    let place: WeatherPlace
    let width: CGFloat
    let unit: String
    let clock: String
    let text: NotchWeatherStrings
    let locale: Locale
    @State private var hoveringSource = false

    private static let gap: CGFloat = 9
    private static let source = URL(string: "https://open-meteo.com/en/license")!

    private var fahrenheit: Bool { unit == "f" || (unit == "system" && Locale.current.measurementSystem == .us) }
    private var imperial: Bool { Locale.current.measurementSystem == .us }
    private var next: Int? { forecast.hourly.time.firstIndex { $0 > forecast.current.time } }
    private var hasWind: Bool {
        let current = forecast.current
        return [current.wind_speed_10m, current.wind_direction_10m, current.wind_gusts_10m].contains { $0?.isFinite == true }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            overview
            pair
            context
            footer
        }
        .frame(width: max(0, width), alignment: .topLeading)
        .monospacedDigit()
    }

    // MARK: Formatting

    func temperature(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "–" }
        let shown = Int((fahrenheit ? value * 9 / 5 + 32 : value).rounded())
        return String(shown).replacingOccurrences(of: "-", with: "−") + "°"
    }

    func number(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)).locale(locale))
    }

    func clockText(_ seconds: Double) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = TimeZone(identifier: forecast.timezone)
        if clock == "system" { formatter.setLocalizedDateFormatFromTemplate("jm") }
        else { formatter.dateFormat = clock == "12" ? "h:mm a" : "H:mm" }
        return formatter.string(from: Date(timeIntervalSince1970: seconds))
    }

    private var twelveHour: Bool {
        if clock != "system" { return clock == "12" }
        return (DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "").contains("a")
    }

    // MARK: Conditions and hours

    private var overview: some View {
        let current = forecast.current
        let sky = WeatherSky(code: current.weather_code)
        let inner = max(0, width - 2 * min(15, max(10, width * 0.03)))
        let region = [place.admin1, place.country].compactMap { $0 }.filter { !$0.isEmpty }
        let summary = [
            current.apparent_temperature?.isFinite == true ? String(format: text.feelsLike, temperature(current.apparent_temperature)) : nil,
            String(format: text.high, temperature(forecast.daily.temperature_2m_max?.first ?? nil)),
            String(format: text.low, temperature(forecast.daily.temperature_2m_min?.first ?? nil))
        ].compactMap { $0 }
        return WeatherCard(padding: EdgeInsets(top: 14, leading: (width - inner) / 2, bottom: 11, trailing: (width - inner) / 2)) {
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: "mappin.and.ellipse")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(WeatherInk.muted)
                    Text(place.name)
                        .font(.system(size: 19, weight: .semibold))
                        .tracking(-0.4)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .help(place.title)
                if !region.isEmpty {
                    Text(region.joined(separator: ", "))
                        .font(.system(size: 11))
                        .foregroundStyle(WeatherInk.muted)
                        .lineLimit(1)
                        .padding(.top, 2)
                }
                HStack(spacing: 4) {
                    WeatherHeroIcon(sky: sky, night: current.is_day == 0, size: min(53, max(36, width * 0.105)))
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(temperature(current.temperature_2m))
                            .font(.system(size: min(55, max(43, width * 0.11)), weight: .regular))
                            .tracking(-2.4)
                        if current.temperature_2m?.isFinite == true {
                            Text(fahrenheit ? "F" : "C")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(WeatherInk.muted)
                        }
                    }
                }
                .padding(.top, 1)
                .padding(.bottom, 3)
                (Text(text.condition(sky)).fontWeight(.semibold).foregroundColor(Color(white: 0.95))
                    + Text(summary.map { "   " + $0 }.joined()).foregroundColor(WeatherInk.muted))
                    .font(.system(size: 11))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let next, next < forecast.hourly.time.count {
                    Rectangle().fill(.white.opacity(0.1)).frame(height: 1).padding(.top, 13)
                    VStack(alignment: .leading, spacing: 0) {
                        WeatherCardTitle(symbol: "clock", title: text.hourly)
                        hours(from: next, width: inner)
                    }
                    .padding(.top, 9)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func hours(from start: Int, width inner: CGFloat) -> some View {
        let hourly = forecast.hourly
        let indices = Array(start..<min(start + 12, hourly.time.count))
        let column: CGFloat = twelveHour ? 53 : 34
        let row = HStack(spacing: 0) {
            ForEach(indices, id: \.self) { index in
                VStack(spacing: 5) {
                    Text(clockText(hourly.time[index]))
                        .font(.system(size: 10))
                        .foregroundStyle(WeatherInk.muted)
                    WeatherGlyph(code: hourly.weather_code[weather: index] ?? nil,
                                 night: (hourly.is_day?[weather: index] ?? nil) == 0, text: text)
                    Text(temperature(weatherValue(hourly.temperature_2m, index)))
                        .font(.system(size: 12, weight: .semibold))
                }
                .lineLimit(1)
                .fixedSize()
                .padding(.bottom, 3)
                .frame(minWidth: column, maxWidth: CGFloat(indices.count) * column <= inner ? .infinity : column)
            }
        }
        if CGFloat(indices.count) * column <= inner {
            row
        } else {
            ScrollView(.horizontal) { row }
                .scrollIndicators(.never)
                .notchScrollEdgeFade(.horizontal)
        }
    }

    // MARK: Week and wind

    @ViewBuilder private var pair: some View {
        if width < 416 || !hasWind {
            daily
            if hasWind { wind }
        } else {
            let room = width - Self.gap
            HStack(alignment: .top, spacing: Self.gap) {
                daily.frame(width: room * 1.13 / 2)
                wind.frame(width: room * 0.87 / 2)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var daily: some View {
        let series = forecast.daily
        let days = Array(series.time.indices.dropFirst().prefix(5))
        let values = days.flatMap { [weatherValue(series.temperature_2m_min, $0), weatherValue(series.temperature_2m_max, $0)] }
            .compactMap { $0 }
        let low = values.min() ?? 0
        let span = max(1, (values.max() ?? 0) - low)
        let short = DateFormatter()
        short.locale = locale
        short.timeZone = TimeZone(identifier: forecast.timezone)
        short.setLocalizedDateFormatFromTemplate("EEE")
        let full = DateFormatter()
        full.locale = locale
        full.timeZone = short.timeZone
        full.setLocalizedDateFormatFromTemplate("EEEE")
        return WeatherCard {
            VStack(alignment: .leading, spacing: 0) {
                WeatherCardTitle(symbol: "calendar", title: text.fiveDay)
                ForEach(Array(days.enumerated()), id: \.element) { offset, index in
                    let date = Date(timeIntervalSince1970: series.time[index])
                    let min = weatherValue(series.temperature_2m_min, index)
                    let max = weatherValue(series.temperature_2m_max, index)
                    VStack(spacing: 0) {
                        if offset > 0 { Rectangle().fill(.white.opacity(0.047)).frame(height: 1) }
                        HStack(spacing: 6) {
                            Text(short.string(from: date))
                                .lineLimit(1)
                                .frame(minWidth: 24, maxWidth: 40, alignment: .leading)
                                .help(full.string(from: date))
                            WeatherGlyph(code: series.weather_code[weather: index] ?? nil, night: false, text: text)
                                .frame(width: 16)
                            Text(temperature(min))
                                .foregroundStyle(WeatherInk.muted)
                                .frame(minWidth: 22, alignment: .trailing)
                            WeatherRange(start: min.map { ($0 - low) / span }, length: min.flatMap { a in max.map { ($0 - a) / span } })
                            Text(temperature(max))
                                .fontWeight(.semibold)
                                .frame(minWidth: 22, alignment: .trailing)
                        }
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .frame(minHeight: 24)
                    }
                }
            }
        }
    }

    private var wind: some View {
        let current = forecast.current
        let angle = current.wind_direction_10m.flatMap { $0.isFinite ? ($0.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) : nil }
        let units = imperial ? "mph" : "m/s"
        let speed: (Double?) -> String = { value in
            guard let value, value.isFinite else { return "–" }
            return number(value * (imperial ? 2.236936 : 1))
        }
        let narrow = width < 416
        return WeatherCard {
            VStack(alignment: .leading, spacing: 0) {
                WeatherCardTitle(symbol: "wind", title: text.wind)
                HStack(spacing: 8) {
                    WeatherCompass(angle: angle, text: text)
                        .frame(width: narrow ? 104 : nil)
                        .frame(minWidth: 78, maxWidth: 110)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(speed(current.wind_speed_10m))
                                .font(.system(size: 25, weight: .semibold))
                                .tracking(-1.1)
                            Text(units)
                                .font(.system(size: 10))
                                .foregroundStyle(WeatherInk.muted)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        VStack(spacing: 0) {
                            windRow(text.gusts, current.wind_gusts_10m?.isFinite == true ? "\(speed(current.wind_gusts_10m)) \(units)" : "–")
                            windRow(text.windFrom, angle.map { "\(Int($0.rounded()) % 360)° \(text.direction(Int(($0 / 45).rounded())))" } ?? "–")
                        }
                        .padding(.top, 5)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 114)
            }
        }
    }

    private func windRow(_ title: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
            // A narrow card puts the value under its name instead of cutting it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    Text(title).foregroundStyle(WeatherInk.muted)
                    Spacer(minLength: 2)
                    Text(value).fontWeight(.medium)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(WeatherInk.muted)
                    Text(value).fontWeight(.medium).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .lineLimit(1)
            .font(.system(size: 10))
            .padding(.vertical, 4)
        }
    }

    // MARK: Readings

    private var context: some View {
        let hourly = forecast.hourly
        let current = forecast.current
        let index = next.map { $0 - 1 } ?? hourly.time.count - 1
        let uv = weatherValue(hourly.uv_index, index)
        let visibility = weatherValue(hourly.visibility, index)
        let humidity = current.relative_humidity_2m.flatMap { $0.isFinite ? $0 : nil }
        let window = next.map { Array($0..<($0 + 24)) } ?? []
        let rain = window.map { weatherValue(hourly.precipitation, $0) }
        let total = rain.count == 24 && rain.allSatisfy { $0 != nil } ? rain.compactMap { $0 }.reduce(0, +) : nil
        let chance = window.compactMap { weatherValue(hourly.precipitation_probability, $0) }.max()
        let sunrise = weatherValue(forecast.daily.sunrise, 0)
        let sunset = weatherValue(forecast.daily.sunset, 0)
        let progress: Double? = if let sunrise, let sunset, sunset > sunrise {
            weatherFraction((current.time - sunrise) / (sunset - sunrise))
        } else { nil }

        var cards: [AnyView] = []
        if let uv {
            cards.append(AnyView(WeatherStatCard(symbol: "sun.max", title: text.uv) {
                Text(number(uv)).weatherReading()
                WeatherUVMeter(value: weatherFraction(uv / 11))
            }))
        }
        if let humidity {
            cards.append(AnyView(WeatherStatCard(symbol: "drop", title: text.humidity) {
                (Text(number(humidity)) + Text("%").font(.system(size: 10)).foregroundColor(WeatherInk.muted)).weatherReading()
                if let visibility {
                    let distance = number(visibility / (imperial ? 1609.344 : 1000)) + (imperial ? " mi" : " km")
                    Text(String(format: text.visibility, distance)).weatherNote()
                }
            }))
        }
        if let total {
            cards.append(AnyView(WeatherStatCard(symbol: "umbrella", title: text.precipitation) {
                (Text(imperial ? number(total / 25.4, digits: 2) : number(total))
                    + Text(imperial ? " in" : " mm").font(.system(size: 10)).foregroundColor(WeatherInk.muted)).weatherReading()
                if let chance {
                    Text(String(format: text.rainChance, number(chance) + "%")).weatherNote()
                }
            }
            .accessibilityLabel(text.nextDayRain)))
        }
        if let progress, let sunrise, let sunset {
            cards.append(AnyView(WeatherStatCard(symbol: "sunrise", title: text.daylight) {
                WeatherSunArc(progress: progress)
                HStack(spacing: 5) {
                    Text(clockText(sunrise)).help(text.sunrise)
                    Spacer(minLength: 2)
                    Text(clockText(sunset)).help(text.sunset)
                }
                .font(.system(size: 10))
                .foregroundStyle(Color(white: 0.79))
            }))
        }
        let columns = width < 240 ? 1 : width < 454 ? 2 : 4
        let rows = stride(from: 0, to: cards.count, by: columns).map { Array(cards[$0..<min($0 + columns, cards.count)]) }
        return Grid(horizontalSpacing: Self.gap, verticalSpacing: Self.gap) {
            ForEach(rows.indices, id: \.self) { row in
                GridRow {
                    ForEach(rows[row].indices, id: \.self) { column in
                        rows[row][column].frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    ForEach(rows[row].count..<columns, id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                    }
                }
            }
        }
    }

    private var footer: some View {
        let stamp = updated.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(locale))
        return Link(destination: Self.source) {
            Text(String(format: text.updated, stamp))
                .underline(hoveringSource)
        }
        .buttonStyle(.plain)
        .font(.system(size: 10))
        .foregroundStyle(WeatherInk.muted)
        .help("Open-Meteo · CC BY 4.0")
        .onHover { hoveringSource = $0 }
        .padding(.horizontal, 3)
        .padding(.bottom, 4)
    }
}

// MARK: Pieces

private struct WeatherCard<Content: View>: View {
    var padding = EdgeInsets(top: 11, leading: 12, bottom: 11, trailing: 12)
    @ViewBuilder let content: Content

    var body: some View {
        NotchAgentCardChrome(padding: padding) { content }
    }
}

private struct WeatherCardTitle: View {
    let symbol: String
    let title: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color(white: 0.66))
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.45)
                .foregroundStyle(WeatherInk.title)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 15, alignment: .leading)
        .padding(.bottom, 8)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct WeatherStatCard<Content: View>: View {
    let symbol: String
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        WeatherCard {
            VStack(alignment: .leading, spacing: 4) {
                WeatherCardTitle(symbol: symbol, title: title).padding(.bottom, -8)
                content
            }
            .frame(minHeight: 60, alignment: .topLeading)
        }
    }
}

private extension Text {
    func weatherReading() -> some View {
        font(.system(size: 25, weight: .semibold)).tracking(-1.1).lineLimit(1).minimumScaleFactor(0.6)
    }

    func weatherNote() -> some View {
        font(.system(size: 10)).foregroundStyle(WeatherInk.muted).fixedSize(horizontal: false, vertical: true)
    }
}

private struct WeatherGlyph: View {
    let code: Int?
    let night: Bool
    let text: NotchWeatherStrings

    var body: some View {
        let sky = WeatherSky(code: code)
        Image(systemName: sky.symbol(night: night))
            .font(.system(size: 13, weight: .regular))
            .foregroundStyle(WeatherInk.glyph)
            .frame(height: 16)
            .accessibilityLabel(text.condition(sky))
    }
}

/// Today's conditions, moving gently: the sun turns, clouds drift and rain or
/// snow falls from under the cloud. Reduce Motion holds it still.
private struct WeatherHeroIcon: View {
    let sky: WeatherSky
    let night: Bool
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            frame(at: reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate)
        }
        .frame(width: size + 14, height: size + 14)
        .accessibilityHidden(true)
    }

    /// 0 → 1 → 0 over a period, eased at both ends like CSS ease-in-out.
    private func swing(_ time: Double, period: Double, shift: Double = 0) -> Double {
        (1 - cos(2 * .pi * (time + shift) / period)) / 2
    }

    @ViewBuilder private func frame(at time: Double) -> some View {
        let drift = swing(time, period: 3.8)
        let glyph = Font.system(size: size * 0.9, weight: .light)
        ZStack {
            if sky.falls {
                Image(systemName: "cloud.fill")
                    .font(glyph)
                    .foregroundStyle(Color(white: 0.87))
                    .offset(y: -size * 0.16 + 2 - 7 * drift)
                    .rotationEffect(.degrees(-3 + 6 * drift))
                precipitation(at: time)
            } else if sky == .cloudy {
                let back = swing(time, period: 3.8, shift: 1.9)
                Image(systemName: "cloud.fill")
                    .font(.system(size: size * 0.65, weight: .light))
                    .foregroundStyle(Color(white: 0.55))
                    .offset(x: size * 0.18 - 4 + 8 * back, y: -size * 0.16 + 1 - 5 * back)
                Image(systemName: "cloud.fill")
                    .font(glyph)
                    .foregroundStyle(Color(white: 0.87))
                    .offset(x: -size * 0.09 - 4 + 8 * drift, y: size * 0.09 + 1 - 5 * drift)
            } else if sky == .clear && !night {
                Image(systemName: "sun.max")
                    .font(glyph)
                    .foregroundStyle(Color(white: 0.94))
                    .rotationEffect(.degrees((time / 18).truncatingRemainder(dividingBy: 1) * 360))
            } else {
                Image(systemName: sky.symbol(night: night))
                    .font(glyph)
                    .foregroundStyle(Color(white: 0.94))
                    .offset(y: 2 - 7 * drift)
                    .rotationEffect(.degrees(-3 + 6 * drift))
            }
        }
    }

    private func precipitation(at time: Double) -> some View {
        let snow = sky == .snow
        let period = snow ? 2.0 : sky == .drizzle ? 1.55 : 1.05
        let delays = snow ? [0, -1.2, -0.65] : [0, -0.65, -0.3]
        return HStack(spacing: size * 0.1) {
            ForEach(0..<3, id: \.self) { drop in
                let phase = ((time + delays[drop]) / period).truncatingRemainder(dividingBy: 1)
                let p = phase < 0 ? phase + 1 : phase
                let opacity = p < 0.2 ? p / 0.2 : p > 0.76 ? max(0, (1 - p) / 0.24) : 1
                Group {
                    if snow {
                        Circle().frame(width: 4, height: 4)
                            .offset(x: 3 * sin(2 * .pi * p), y: -2 + 21 * p)
                    } else {
                        Capsule().frame(width: 2, height: sky == .drizzle ? 4 : 8)
                            .rotationEffect(.degrees(18))
                            .offset(x: 2 - 6 * p, y: -2 + 19 * p)
                    }
                }
                .padding(.top, drop == 1 ? 4 : 0)
                .opacity(opacity)
            }
        }
        .foregroundStyle(Color(white: 0.94))
        .offset(x: size * 0.04, y: size * 0.3)
    }
}

private struct WeatherRange: View {
    let start: Double?
    let length: Double?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color(white: 0.19))
                if let start, let length {
                    let bar = max(3, width * length)
                    Capsule()
                        .fill(LinearGradient(colors: [Color(white: 0.51), Color(white: 0.88)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: bar)
                        .offset(x: min(width * start, width - 3))
                }
            }
        }
        .frame(minWidth: 12, maxWidth: .infinity)
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

/// Where the wind blows from on a ringed dial; the needle points to it.
private struct WeatherCompass: View {
    let angle: Double?
    let text: NotchWeatherStrings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let unit = side / 100
            ZStack {
                Canvas { context, size in
                    let scale = min(size.width, size.height) / 100
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let rim = Path(ellipseIn: CGRect(x: center.x - 48 * scale, y: center.y - 48 * scale, width: 96 * scale, height: 96 * scale))
                    context.fill(rim, with: .color(.white.opacity(0.016)))
                    context.stroke(rim, with: .color(.white.opacity(0.1)), lineWidth: 1)
                    var ticks = Path()
                    for tick in 0..<60 {
                        let radians = Double(tick) / 60 * 2 * .pi
                        let direction = CGVector(dx: sin(radians), dy: -cos(radians))
                        ticks.move(to: CGPoint(x: center.x + direction.dx * 41 * scale, y: center.y + direction.dy * 41 * scale))
                        ticks.addLine(to: CGPoint(x: center.x + direction.dx * 45 * scale, y: center.y + direction.dy * 45 * scale))
                    }
                    context.stroke(ticks, with: .color(.white.opacity(0.35)), lineWidth: max(0.6, 0.7 * scale))
                    for (index, point) in [(0, CGPoint(x: 0, y: -36)), (2, CGPoint(x: 36, y: 0)), (4, CGPoint(x: 0, y: 36)), (6, CGPoint(x: -36, y: 0))] {
                        let label = Text(text.direction(index)).font(.system(size: 9 * scale, weight: .semibold)).foregroundColor(Color(white: 0.75))
                        context.draw(label, at: CGPoint(x: center.x + point.x * scale, y: center.y + point.y * scale))
                    }
                }
                if let angle {
                    WeatherNeedle(unit: unit)
                        .rotationEffect(.degrees(settled || reduceMotion ? angle : angle - 25))
                        .opacity(settled || reduceMotion ? 1 : 0)
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.73)) { settled = true }
        }
    }
}

private struct WeatherNeedle: View {
    let unit: CGFloat

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 100
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: size.width / 2 + (x - 50) * scale, y: size.height / 2 + (y - 50) * scale)
            }
            let style = StrokeStyle(lineWidth: 3.25 * scale, lineCap: .round, lineJoin: .round)
            var tail = Path()
            tail.move(to: point(50, 50))
            tail.addLine(to: point(50, 73))
            context.stroke(tail, with: .color(Color(white: 0.94).opacity(0.35)), style: style)
            var head = Path()
            head.move(to: point(50, 50))
            head.addLine(to: point(50, 26))
            head.move(to: point(44, 33))
            head.addLine(to: point(50, 26))
            head.addLine(to: point(56, 33))
            context.stroke(head, with: .color(Color(white: 0.94)), style: style)
            context.fill(Path(ellipseIn: CGRect(origin: point(47, 47), size: CGSize(width: 6 * scale, height: 6 * scale))),
                         with: .color(Color(white: 0.94)))
        }
    }
}

private struct WeatherUVMeter: View {
    let value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(colors: [Color(white: 0.33), Color(white: 0.79)], startPoint: .leading, endPoint: .trailing))
                    .frame(height: 3)
                Circle()
                    .fill(Color(white: 0.97))
                    .frame(width: 7, height: 7)
                    .offset(x: proxy.size.width * value - 3.5)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 7)
        .padding(.horizontal, 3)
        .padding(.vertical, 2)
        .accessibilityHidden(true)
    }
}

/// The sun's place between today's sunrise and sunset on a low arc.
private struct WeatherSunArc: View {
    let progress: Double

    var body: some View {
        Canvas { context, size in
            let scale = size.width / 100
            func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * scale, y: y * scale) }
            var horizon = Path()
            horizon.move(to: point(4, 24))
            horizon.addLine(to: point(96, 24))
            context.stroke(horizon, with: .color(Color(white: 0.27)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            var arc = Path()
            arc.move(to: point(4, 24))
            arc.addQuadCurve(to: point(96, 24), control: point(50, -12))
            context.stroke(arc, with: .color(Color(white: 0.61)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            let sun = point(4 + 92 * progress, 24 - 72 * progress * (1 - progress))
            context.fill(Path(ellipseIn: CGRect(x: sun.x - 3 * scale, y: sun.y - 3 * scale, width: 6 * scale, height: 6 * scale)),
                         with: .color(Color(white: 0.97)))
        }
        .aspectRatio(100 / 28, contentMode: .fit)
        .frame(maxWidth: 100)
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
        .accessibilityHidden(true)
    }
}

private struct WeatherSearch: Decodable {
    let results: [WeatherPlace]?
}

@MainActor private final class WeatherLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var place: WeatherPlace?
    @Published var failed = false
    private var manager: CLLocationManager?

    func request() {
        failed = false
        let manager = CLLocationManager()
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        self.manager = manager
        manager.delegate = self
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        else { locationManagerDidChangeAuthorization(manager) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        case .denied, .restricted: failed = true
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        place = WeatherPlace(name: "Current location", latitude: coordinate.latitude,
                             longitude: coordinate.longitude, admin1: nil, country: nil)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        failed = true
    }
}

@MainActor struct NotchWeatherSettings: View {
    @StateObject private var location = WeatherLocation()
    @AppStorage(DefaultsKey.notchWeatherEnabled) private var enabled = false
    @AppStorage(DefaultsKey.notchWeatherPlace) private var place = Data()
    @AppStorage(DefaultsKey.notchWeatherUnit) private var unit = "system"
    @AppStorage(DefaultsKey.notchWeatherClock) private var clock = "system"
    @State private var query = ""
    @State private var results: [WeatherPlace] = []
    @State private var status = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Open-Meteo receives city searches and the coordinates of the selected place.").foregroundStyle(.secondary)
            if enabled {
                if let selected = try? JSONDecoder().decode(WeatherPlace.self, from: place) {
                    Text(selected.title).fontWeight(.semibold)
                }
                TextField("Search for a city", text: $query)
                ForEach(results, id: \.self) { result in
                    Button(result.title) { select(result) }
                }
                if !status.isEmpty { Text(status) }
                Button("Use my location") { location.request() }
                if location.failed { Text("Location unavailable. You can still search for a city.") }
                Picker("Temperature", selection: $unit) {
                    Text("System").tag("system")
                    Text("Celsius").tag("c")
                    Text("Fahrenheit").tag("f")
                }
                Picker("Time format", selection: $clock) {
                    Text("System").tag("system")
                    Text("12-hour").tag("12")
                    Text("24-hour").tag("24")
                }
            }
        }
        .onChange(of: location.place) { _, value in
            if enabled, let value { select(value) }
        }
        .task(id: enabled ? query : "") {
            results = []
            status = ""
            let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard enabled, name.count >= 2 else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
                let response: WeatherSearch = try await weatherRequest("geocoding-api.open-meteo.com", "/v1/search", ["name": name, "count": "6"])
                guard !Task.isCancelled else { return }
                results = response.results ?? []
                if results.isEmpty { status = "No matching cities." }
            } catch {
                if !Task.isCancelled { status = "City search is unavailable." }
            }
        }
    }

    private func select(_ result: WeatherPlace) {
        if let data = try? JSONEncoder().encode(result) { place = data }
        query = ""
    }
}

