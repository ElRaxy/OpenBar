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
        let weather_code: Int
    }

    struct Series: Codable {
        let time: [Double]
        let weather_code: [Int]
        let temperature_2m: [Double?]?
        let temperature_2m_min: [Double?]?
        let temperature_2m_max: [Double?]?
    }

    let timezone: String
    let current: Current
    let hourly: Series
    let daily: Series
}

private struct WeatherCache: Codable {
    let date: Date
    let forecast: WeatherForecast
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
        guard let next, let place else { return }
        let cacheKey = "notchWeatherCache." + next
        if let saved = defaults.data(forKey: cacheKey) {
            cache = try? JSONDecoder().decode(WeatherCache.self, from: saved)
        }
        task = Task {
            while !Task.isCancelled {
                let last = max(attempts[next] ?? .distantPast, cache?.date ?? .distantPast)
                let delay = last.addingTimeInterval(interval).timeIntervalSinceNow
                if delay > 0 {
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                }
                guard !Task.isCancelled, key == next else { return }
                attempts[next] = Date()
                do {
                    let forecast: WeatherForecast = try await weatherRequest("api.open-meteo.com", "/v1/forecast", [
                        "latitude": String(place.latitude), "longitude": String(place.longitude),
                        "current": "temperature_2m,apparent_temperature,weather_code",
                        "hourly": "temperature_2m,weather_code",
                        "daily": "weather_code,temperature_2m_min,temperature_2m_max",
                        "timezone": "auto", "timeformat": "unixtime", "forecast_days": "6"
                    ])
                    guard !Task.isCancelled, key == next else { return }
                    let result = WeatherCache(date: Date(), forecast: forecast)
                    cache = result
                    defaults.set(try JSONEncoder().encode(result), forKey: cacheKey)
                } catch {
                    // Keep the last successful forecast.
                }
            }
        }
    }
}

private func weatherCondition(_ code: Int) -> (String, String) {
    switch code {
    case 0: ("sun.max", "Clear")
    case 1...2: ("cloud.sun", "Partly cloudy")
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
    @ObservedObject private var store = WeatherStore.shared
    @AppStorage(DefaultsKey.notchWeatherPlace) private var placeData = Data()
    @AppStorage(DefaultsKey.notchWeatherUnit) private var unit = "system"
    @AppStorage(DefaultsKey.notchWeatherClock) private var clock = "system"

    private var place: WeatherPlace? { try? JSONDecoder().decode(WeatherPlace.self, from: placeData) }

    var body: some View {
        ScrollView {
            content
        }
        .notchScrollEdgeFade()
    }

    @ViewBuilder private var content: some View {
        if let cache = store.cache {
            let forecast = cache.forecast
            let current = forecast.current
            let (symbol, conditions) = weatherCondition(current.weather_code)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(temperature(current.temperature_2m), systemImage: symbol)
                        .font(.title2.bold())
                    VStack(alignment: .leading) {
                        Text(place?.title ?? "Weather").fontWeight(.semibold)
                        Text("\(conditions) · Feels like \(temperature(current.apparent_temperature))")
                        Text("High \(temperature(forecast.daily.temperature_2m_max?.first ?? nil)) · Low \(temperature(forecast.daily.temperature_2m_min?.first ?? nil))")
                    }
                }
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(Array(forecast.hourly.time.indices.filter { forecast.hourly.time[$0] > current.time }.prefix(12)), id: \.self) { i in
                            VStack(spacing: 3) {
                                Text(time(forecast.hourly.time[i], zone: forecast.timezone, day: false))
                                icon(forecast.hourly.weather_code[i])
                                Text(temperature(forecast.hourly.temperature_2m?[i]))
                            }
                        }
                    }
                }
                .accessibilityLabel("Next 12 hours")
                ForEach(Array(forecast.daily.time.indices.dropFirst().prefix(5)), id: \.self) { i in
                    HStack {
                        Text(time(forecast.daily.time[i], zone: forecast.timezone, day: true))
                        Spacer()
                        icon(forecast.daily.weather_code[i])
                        Text(temperature(forecast.daily.temperature_2m_min?[i])).foregroundStyle(.secondary)
                        Text(temperature(forecast.daily.temperature_2m_max?[i])).fontWeight(.semibold)
                    }
                }
                Text("Updated \(cache.date.formatted(date: .abbreviated, time: .shortened))")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .monospacedDigit()
        } else {
            Text(place == nil ? "Choose a place in Weather settings." : "No forecast available.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func icon(_ code: Int) -> some View {
        let (symbol, title) = weatherCondition(code)
        return Image(systemName: symbol).accessibilityLabel(title)
    }

    private func temperature(_ value: Double?) -> String {
        guard let value else { return "–" }
        let formatter = MeasurementFormatter()
        formatter.unitOptions = .providedUnit
        formatter.numberFormatter.maximumFractionDigits = 0
        let fahrenheit = unit == "f" || (unit == "system" && Locale.current.measurementSystem == .us)
        return formatter.string(from: Measurement(value: value, unit: UnitTemperature.celsius)
            .converted(to: fahrenheit ? .fahrenheit : .celsius))
    }

    private func time(_ seconds: Double, zone: String, day: Bool) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: zone)
        if day { formatter.setLocalizedDateFormatFromTemplate("EEEE") }
        else if clock == "system" { formatter.setLocalizedDateFormatFromTemplate("jm") }
        else { formatter.dateFormat = clock == "12" ? "h:mm a" : "HH:mm" }
        return formatter.string(from: Date(timeIntervalSince1970: seconds))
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

