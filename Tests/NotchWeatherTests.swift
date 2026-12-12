// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Weather (#503): the code groups match windows/src/weather/api.ts, and every
/// language keeps the reading in its formats and has a word for each sky.
enum NotchWeatherTests {
    static func run(_ suite: TestSuite) {
        groups(suite)
        strings(suite)
    }

    private static func groups(_ suite: TestSuite) {
        let cases: [(Int?, WeatherSky)] = [
            (nil, .unknown), (0, .clear), (1, .partlyCloudy), (2, .partlyCloudy), (3, .cloudy),
            (45, .fog), (48, .fog), (51, .drizzle), (57, .drizzle), (61, .rain), (67, .rain),
            (71, .snow), (77, .snow), (80, .rain), (82, .rain), (85, .snow), (86, .snow),
            (95, .storm), (99, .storm),
        ]
        for (code, sky) in cases {
            suite.expect(WeatherSky(code: code) == sky, "weather code \(code.map(String.init) ?? "nil") draws \(sky)")
        }
        suite.expect(WeatherSky.clear.symbol(night: true) == "moon" && WeatherSky.clear.symbol(night: false) == "sun.max",
                     "a clear night shows the moon")
        suite.expect(WeatherSky.rain.falls && WeatherSky.snow.falls && !WeatherSky.fog.falls, "rain and snow fall from the cloud")
    }

    private static func strings(_ suite: TestSuite) {
        let skies: [WeatherSky] = [.unknown, .clear, .partlyCloudy, .cloudy, .fog, .drizzle, .rain, .snow, .storm]
        for language in AppLanguage.allCases {
            let text = FeatureStrings.notchWeather(language)
            let formats = [text.feelsLike, text.high, text.low, text.visibility, text.rainChance, text.updated]
            suite.expect(formats.allSatisfy { String(format: $0, "7°").contains("7°") },
                         "weather readings keep their value in \(language.rawValue)")
            suite.expect(Set(skies.map(text.condition)).count == skies.count,
                         "each sky has its own word in \(language.rawValue)")
            suite.expect((0..<8).allSatisfy { !text.direction($0).isEmpty } && text.direction(8) == text.direction(0),
                         "compass points wrap around in \(language.rawValue)")
        }
    }
}
