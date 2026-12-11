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

private struct WeatherForecast: Codable {
    struct Current: Codable {
        let time: Double
        let temperature_2m: Double?
        let apparent_temperature: Double?
        let weather_code: Int?
        let is_day: Int?
        let wind_speed_10m: Double?
        let wind_gusts_10m: Double?
        let wind_direction_10m: Double?
        let relative_humidity_2m: Double?
    }

    struct Series: Codable {
        let time: [Double]
        let weather_code: [Int?]?
        let is_day: [Int?]?
        let temperature_2m: [Double?]?
        let temperature_2m_min: [Double?]?
        let temperature_2m_max: [Double?]?
        let precipitation: [Double?]?
        let precipitation_probability: [Double?]?
        let uv_index: [Double?]?
        let visibility: [Double?]?
        let sunrise: [Double?]?
        let sunset: [Double?]?
    }

    let timezone: String
    let current: Current
    let hourly: Series
    let daily: Series

    var upcoming: [Int] {
        Array(hourly.time.indices.drop(while: { hourly.time[$0] <= current.time }))
    }
}

private struct WeatherCache: Codable {
    let date: Date
    let forecast: WeatherForecast
    let schema: Int?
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
        task = Task {
            while !Task.isCancelled {
                // Render an older cache immediately while requesting its missing readings.
                let lastSuccess = cache?.schema == 1 ? cache?.date : nil
                let last = max(attempts[next] ?? .distantPast, lastSuccess ?? .distantPast)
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
                        "current": "temperature_2m,apparent_temperature,weather_code,is_day,wind_speed_10m,wind_gusts_10m,wind_direction_10m,relative_humidity_2m",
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

private func weatherValue<T>(_ values: [T?]?, at index: Int) -> T? {
    guard let values, values.indices.contains(index) else { return nil }
    return values[index]
}

private func weatherCondition(_ code: Int?, night: Bool = false) -> (String, String) {
    guard let code else { return ("cloud", "Conditions unavailable") }
    return switch code {
    case 0: (night ? "moon.stars" : "sun.max", "Clear")
    case 1...2: (night ? "cloud.moon" : "cloud.sun", "Partly cloudy")
    case 3: ("cloud", "Cloudy")
    case 45...48: ("cloud.fog", "Fog")
    case 51...57: ("cloud.drizzle", "Drizzle")
    case 61...67, 80...82: ("cloud.rain", "Rain")
    case 71...77, 85...86: ("cloud.snow", "Snow")
    case 95...99: ("cloud.bolt.rain", "Thunderstorms")
    default: ("questionmark", "Unknown conditions")
    }
}

@MainActor struct NotchWeatherView: View {
    let size: CGSize
    @ObservedObject private var store = WeatherStore.shared
    @AppStorage(DefaultsKey.notchWeatherPlace) private var placeData = Data()
    @AppStorage(DefaultsKey.notchWeatherUnit) private var unit = "system"
    @AppStorage(DefaultsKey.notchWeatherClock) private var clock = "system"
    @Environment(\.locale) private var locale

    private var place: WeatherPlace? { try? JSONDecoder().decode(WeatherPlace.self, from: placeData) }
    private var imperial: Bool { locale.measurementSystem == .us }
    private var fahrenheit: Bool { unit == "f" || (unit == "system" && imperial) }

    var body: some View {
        Group {
            if let cache = store.cache, let place {
                ScrollView {
                    dashboard(cache, for: place, width: max(1, size.width - 8))
                        .padding(.trailing, 8)
                }
                .scrollIndicators(.automatic)
                .notchScrollEdgeFade()
            } else {
                NotchEmptyView(symbol: "cloud.sun", message: place == nil ? "Choose a place in Weather settings."
                    : store.loading ? "Loading forecast…" : "No forecast available.")
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
    }

    private func dashboard(_ cache: WeatherCache, for place: WeatherPlace, width: CGFloat) -> some View {
        let forecast = cache.forecast
        let upcoming = forecast.upcoming
        let current = forecast.current
        let windAvailable = [current.wind_speed_10m, current.wind_gusts_10m, current.wind_direction_10m]
            .contains { $0 != nil }
        return VStack(spacing: 9) {
            overview(forecast, for: place, hours: Array(upcoming.prefix(12)), width: width)
            if windAvailable {
                let stack = width >= 416 ? AnyLayout(HStackLayout(alignment: .top, spacing: 9))
                    : AnyLayout(VStackLayout(spacing: 9))
                stack {
                    daily(forecast)
                    wind(current)
                }
            } else {
                daily(forecast)
            }
            metrics(forecast, upcoming: upcoming, width: width)
            if let source = URL(string: "https://open-meteo.com/en/license") {
                Link(destination: source) {
                    Text("Updated \(cache.date.formatted(date: .abbreviated, time: .shortened))")
                }
                .foregroundStyle(.white.opacity(0.65))
                .help("Open-Meteo · CC BY 4.0")
                .accessibilityHint("Weather data from Open-Meteo, CC BY 4.0")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 3)
                .padding(.bottom, 4)
            }
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .foregroundStyle(.white)
    }

    private func overview(_ forecast: WeatherForecast, for place: WeatherPlace, hours: [Int], width: CGFloat) -> some View {
        let current = forecast.current
        let (symbol, conditions) = weatherCondition(current.weather_code, night: current.is_day == 0)
        let region = [place.admin1, place.country].compactMap { $0 }.joined(separator: ", ")
        return NotchAgentCardChrome {
            VStack(spacing: 8) {
                VStack(spacing: 3) {
                    Label(place.name, systemImage: "location")
                        .font(.system(size: 18, weight: .semibold))
                        .lineLimit(1)
                        .help(place.title)
                    if !region.isEmpty {
                        Text(region).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    }
                    HStack(alignment: .center, spacing: 10) {
                        NotchWeatherGlyph(symbol: symbol)
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(temperature(current.temperature_2m))
                                .font(.system(size: 46, weight: .light))
                            if current.temperature_2m != nil {
                                Text(fahrenheit ? "F" : "C")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                        }
                    }
                    Text(conditions).fontWeight(.semibold)
                    Text(summary(forecast))
                        .foregroundStyle(.white.opacity(0.65))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                if !hours.isEmpty {
                    Divider()
                    weatherTitle("Hourly forecast", symbol: "clock")
                    hourly(forecast, indices: hours, width: width)
                }
            }
        }
    }

    private func summary(_ forecast: WeatherForecast) -> String {
        var segments: [String] = []
        if let feelsLike = forecast.current.apparent_temperature {
            segments.append("Feels like \(temperature(feelsLike))")
        }
        if let high = weatherValue(forecast.daily.temperature_2m_max, at: 0) { segments.append("H \(temperature(high))") }
        if let low = weatherValue(forecast.daily.temperature_2m_min, at: 0) { segments.append("L \(temperature(low))") }
        return segments.joined(separator: "  ·  ")
    }

    private func hourly(_ forecast: WeatherForecast, indices: [Int], width: CGFloat) -> some View {
        let labels = indices.map { time(forecast.hourly.time[$0], zone: forecast.timezone) }
        let minimum: CGFloat = labels.contains { $0.count > 6 } ? 52 : 33
        let cell = max(minimum, (width - 24) / CGFloat(indices.count))
        return ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(Array(indices.enumerated()), id: \.element) { index, hour in
                    VStack(spacing: 4) {
                        Text(labels[index]).font(.system(size: 10)).foregroundStyle(.white.opacity(0.65))
                        weatherIcon(weatherValue(forecast.hourly.weather_code, at: hour),
                                    night: weatherValue(forecast.hourly.is_day, at: hour) == 0)
                        Text(temperature(weatherValue(forecast.hourly.temperature_2m, at: hour)))
                            .fontWeight(.semibold)
                    }
                    .frame(width: cell)
                }
            }
        }
        .scrollIndicators(.automatic)
        .accessibilityLabel("Hourly forecast")
    }

    private func daily(_ forecast: WeatherForecast) -> some View {
        let dates = Array(forecast.daily.time.indices.dropFirst().prefix(5))
        let allTemperatures = dates.flatMap { index in
            [weatherValue(forecast.daily.temperature_2m_min, at: index),
             weatherValue(forecast.daily.temperature_2m_max, at: index)].compactMap { $0 }
        }
        let low = allTemperatures.min() ?? 0
        let span = max(1, (allTemperatures.max() ?? low) - low)
        return NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 5) {
                weatherTitle("5-day forecast", symbol: "calendar")
                ForEach(dates, id: \.self) { i in
                    let minimum = weatherValue(forecast.daily.temperature_2m_min, at: i)
                    let maximum = weatherValue(forecast.daily.temperature_2m_max, at: i)
                    if i != dates.first { Divider() }
                    HStack(spacing: 5) {
                        Text(time(forecast.daily.time[i], zone: forecast.timezone, day: true))
                            .lineLimit(1)
                            .frame(minWidth: 29, alignment: .leading)
                        weatherIcon(weatherValue(forecast.daily.weather_code, at: i))
                        Text(temperature(minimum))
                            .foregroundStyle(.white.opacity(0.65))
                            .frame(minWidth: 24, alignment: .trailing)
                        track(start: minimum.map { ($0 - low) / span }, end: maximum.map { ($0 - low) / span })
                            .frame(minWidth: 12)
                        Text(temperature(maximum)).fontWeight(.semibold)
                            .frame(minWidth: 22, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func track(start: Double?, end: Double?) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.17))
                if let start, let end {
                    let offset = max(0, min(width - 3, width * CGFloat(start)))
                    Capsule().fill(.white.opacity(0.8))
                        .frame(width: max(0, min(width - offset, max(3, width * CGFloat(end - start)))))
                        .offset(x: offset)
                }
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    private func wind(_ current: WeatherForecast.Current) -> some View {
        let units = imperial ? "mph" : "m/s"
        let bearing = current.wind_direction_10m.map { ($0.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) }
        return NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 7) {
                weatherTitle("Wind", symbol: "wind")
                HStack(spacing: 8) {
                    NotchWeatherCompass(bearing: bearing)
                        .frame(width: 76, height: 76)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(windSpeed(current.wind_speed_10m)).font(.system(size: 23, weight: .semibold))
                            Text(units).font(.system(size: 9)).foregroundStyle(.white.opacity(0.65))
                        }
                        Divider()
                        windRow("Gusts", value: current.wind_gusts_10m.map { "\(windSpeed($0)) \(units)" } ?? "–")
                        windRow("From", value: bearing.map { angle in
                            let winds = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
                            return "\(Int(angle.rounded()) % 360)° \(winds[Int((angle / 45).rounded()) % winds.count])"
                        } ?? "–")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(minHeight: 129, alignment: .topLeading)
        }
    }

    private func windRow(_ title: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.white.opacity(0.65))
            Spacer(minLength: 0)
            Text(value).fontWeight(.semibold)
        }
        .font(.system(size: 10))
    }

    private func metrics(_ forecast: WeatherForecast, upcoming: [Int], width: CGFloat) -> some View {
        let hour = (upcoming.first ?? forecast.hourly.time.count) - 1
        let uv = weatherValue(forecast.hourly.uv_index, at: hour)
        let visibility = weatherValue(forecast.hourly.visibility, at: hour)
        let nextDay = Array(upcoming.prefix(24))
        let rain = nextDay.compactMap { weatherValue(forecast.hourly.precipitation, at: $0) }
        let chance = nextDay.compactMap { weatherValue(forecast.hourly.precipitation_probability, at: $0) }.max()
        let count = width >= 454 ? 4 : width >= 240 ? 2 : 1
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9, alignment: .top), count: count), spacing: 9) {
            if let uv {
                metric("UV index", symbol: "sun.max", value: number(uv), meter: min(1, max(0, uv / 11)))
            }
            if let humidity = forecast.current.relative_humidity_2m {
                metric("Humidity", symbol: "drop", value: number(humidity), unit: "%",
                       detail: visibility.map { "Visibility \(number($0 / (imperial ? 1609.344 : 1000))) \(imperial ? "mi" : "km")" })
            }
            if rain.count == 24 {
                let total = rain.reduce(0, +)
                metric("Precip.", symbol: "umbrella", value: number(imperial ? total / 25.4 : total, digits: imperial ? 2 : 1),
                       unit: imperial ? "in" : "mm", detail: chance.map { "Up to \(number($0))% in 24h" })
                    .accessibilityLabel("Precipitation in the next 24 hours")
            }
            if let sunrise = weatherValue(forecast.daily.sunrise, at: 0),
               let sunset = weatherValue(forecast.daily.sunset, at: 0), sunset > sunrise {
                daylight(forecast, sunrise: sunrise, sunset: sunset)
            }
        }
    }

    private func metric(_ title: String, symbol: String, value: String, unit: String? = nil,
                        detail: String? = nil, meter: Double? = nil) -> some View {
        NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 5) {
                weatherTitle(title, symbol: symbol)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value).font(.system(size: 24, weight: .semibold))
                    if let unit { Text(unit).font(.system(size: 10)).foregroundStyle(.white.opacity(0.65)) }
                }
                if let detail { Text(detail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.65)) }
                if let meter { track(start: 0, end: meter) }
            }
            .frame(minHeight: 60, alignment: .topLeading)
        }
    }

    private func daylight(_ forecast: WeatherForecast, sunrise: Double, sunset: Double) -> some View {
        let progress = CGFloat(min(1, max(0, (forecast.current.time - sunrise) / (sunset - sunrise))))
        return NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 3) {
                weatherTitle("Daylight", symbol: "sunrise")
                Canvas { context, size in
                    let baseline = size.height - 4
                    let span = max(0, size.width - 8)
                    var horizon = Path()
                    horizon.move(to: CGPoint(x: 4, y: baseline))
                    horizon.addLine(to: CGPoint(x: 4 + span, y: baseline))
                    context.stroke(horizon, with: .color(.white.opacity(0.2)))
                    var arc = Path()
                    arc.move(to: CGPoint(x: 4, y: baseline))
                    arc.addQuadCurve(to: CGPoint(x: 4 + span, y: baseline), control: CGPoint(x: size.width / 2, y: -14))
                    context.stroke(arc, with: .color(.white.opacity(0.65)))
                    let y = baseline - 2 * (baseline + 14) * progress * (1 - progress)
                    let marker = CGRect(x: 1 + span * progress, y: y - 3, width: 6, height: 6)
                    context.fill(Path(ellipseIn: marker), with: .color(.white))
                }
                .frame(height: 29)
                .accessibilityHidden(true)
                HStack {
                    Text(time(sunrise, zone: forecast.timezone)).accessibilityLabel("Sunrise \(time(sunrise, zone: forecast.timezone))")
                    Spacer(minLength: 3)
                    Text(time(sunset, zone: forecast.timezone)).accessibilityLabel("Sunset \(time(sunset, zone: forecast.timezone))")
                }
                .font(.system(size: 9))
                .foregroundStyle(.white.opacity(0.72))
            }
            .frame(minHeight: 60, alignment: .topLeading)
        }
    }

    private func weatherTitle(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 10, weight: .semibold))
            .textCase(.uppercase)
            .foregroundStyle(.white.opacity(0.75))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private func weatherIcon(_ code: Int?, night: Bool = false) -> some View {
        let (symbol, title) = weatherCondition(code, night: night)
        return Image(systemName: symbol).frame(width: 15, height: 14).accessibilityLabel(title)
    }

    private func windSpeed(_ speed: Double?) -> String {
        speed.map { number($0 * (imperial ? 2.236936 : 1)) } ?? "–"
    }

    private func number(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)).locale(locale))
    }

    private func temperature(_ value: Double?) -> String {
        guard let value else { return "–" }
        let converted = fahrenheit ? value * 9 / 5 + 32 : value
        return number(converted, digits: 0) + "°"
    }

    private func time(_ seconds: Double, zone: String, day: Bool = false) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = TimeZone(identifier: zone)
        if day { formatter.setLocalizedDateFormatFromTemplate("EEE") }
        else if clock == "system" { formatter.setLocalizedDateFormatFromTemplate("jm") }
        else { formatter.dateFormat = clock == "12" ? "h:mm a" : "HH:mm" }
        return formatter.string(from: Date(timeIntervalSince1970: seconds))
    }
}

private struct NotchWeatherGlyph: View {
    let symbol: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let snow = symbol == "cloud.snow"
        let falling = snow || symbol == "cloud.rain" || symbol == "cloud.drizzle"
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let phase = time.truncatingRemainder(dividingBy: 3.8) * 2 * .pi / 3.8
            let turn = symbol == "sun.max" && !reduceMotion ? time.truncatingRemainder(dividingBy: 18) * 20 : 0
            ZStack {
                Image(systemName: falling ? "cloud.fill" : symbol)
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 37, weight: .medium))
                    .rotationEffect(.degrees(turn))
                    .offset(y: (falling ? -5 : 0) + (reduceMotion ? 0 : CGFloat(sin(phase) * 3)))
                if falling {
                    HStack(spacing: 5) {
                        ForEach(0..<3) { index in
                            let period = snow ? 1.9 : 1.1
                            let elapsed = (time + Double(index) * period / 3).truncatingRemainder(dividingBy: period)
                            let progress = reduceMotion ? Double(index % 2) * 0.22 + 0.3 : elapsed / period
                            Capsule()
                                .fill(.white)
                                .frame(width: snow ? 3 : 2, height: snow || symbol == "cloud.drizzle" ? 3 : 7)
                                .opacity(sin(progress * .pi))
                                .rotationEffect(.degrees(snow ? 0 : 17))
                                .offset(x: CGFloat(snow ? sin(progress * 2 * .pi) * 2 : -progress * 3),
                                        y: 13 + CGFloat(progress * 12))
                        }
                    }
                }
            }
            .frame(width: 54, height: 54)
        }
        .accessibilityHidden(true)
    }
}

private struct NotchWeatherCompass: View {
    let bearing: Double?

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(center.x, center.y)
            let disk = CGRect(x: center.x - radius + 1, y: center.y - radius + 1,
                              width: (radius - 1) * 2, height: (radius - 1) * 2)
            context.stroke(Path(ellipseIn: disk), with: .color(.white.opacity(0.14)))
            func point(_ angle: Double, _ distance: CGFloat) -> CGPoint {
                let radians = angle * .pi / 180
                return CGPoint(x: center.x + CGFloat(sin(radians)) * radius * distance,
                               y: center.y - CGFloat(cos(radians)) * radius * distance)
            }
            var ticks = Path()
            for angle in stride(from: 0.0, to: 360.0, by: 6.0) {
                ticks.move(to: point(angle, 0.89))
                ticks.addLine(to: point(angle, 0.82))
            }
            context.stroke(ticks, with: .color(.white.opacity(0.4)), lineWidth: 0.65)
            for (index, label) in ["N", "E", "S", "W"].enumerated() {
                context.draw(Text(label).font(.system(size: 7, weight: .semibold)).foregroundColor(.white.opacity(0.75)),
                             at: point(Double(index * 90), 0.68))
            }
            guard let bearing else { return }
            let stroke = StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round)
            var tail = Path()
            tail.move(to: center)
            tail.addLine(to: point(bearing + 180, 0.43))
            context.stroke(tail, with: .color(.white.opacity(0.35)), style: stroke)
            let tip = point(bearing, 0.47)
            var arrow = Path()
            arrow.move(to: center)
            arrow.addLine(to: tip)
            arrow.move(to: point(bearing - 21, 0.37))
            arrow.addLine(to: tip)
            arrow.addLine(to: point(bearing + 21, 0.37))
            context.stroke(arrow, with: .color(.white), style: stroke)
            context.fill(Path(ellipseIn: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)), with: .color(.white))
        }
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

