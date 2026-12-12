// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

/// Open-Meteo's weather codes in the groups the panel draws, the same ladder
/// as windows/src/weather/api.ts.
enum WeatherSky {
    case unknown, clear, partlyCloudy, cloudy, fog, drizzle, rain, snow, storm

    init(code: Int?) {
        guard let code else { self = .unknown; return }
        switch code {
        case 0: self = .clear
        case ...2: self = .partlyCloudy
        case 3: self = .cloudy
        case ...48: self = .fog
        case ...57: self = .drizzle
        case ...67, 80...82: self = .rain
        case ...86: self = .snow
        default: self = .storm
        }
    }

    func symbol(night: Bool) -> String {
        switch self {
        case .unknown, .cloudy: "cloud"
        case .clear: night ? "moon" : "sun.max"
        case .partlyCloudy: night ? "cloud.moon" : "cloud.sun"
        case .fog: "cloud.fog"
        case .drizzle: "cloud.drizzle"
        case .rain: "cloud.rain"
        case .snow: "cloud.snow"
        case .storm: "cloud.bolt"
        }
    }

    var falls: Bool { self == .rain || self == .drizzle || self == .snow }
}
