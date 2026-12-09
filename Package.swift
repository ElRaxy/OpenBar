// swift-tools-version:5.9
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import PackageDescription

let package = Package(
    name: "Openbar",
    platforms: [.macOS(.v14)],
    targets: [
        .systemLibrary(
            name: "HIDEventSystem",
            path: "Sources/HIDEventSystem"
        ),
        .systemLibrary(
            name: "VMStatisticsCompat",
            path: "Sources/VMStatisticsCompat"
        ),
        .systemLibrary(
            name: "CArchive",
            path: "Sources/CArchive"
        ),
        // The protocol scripts and agents reach the island with (#410),
        // shared by the app and the `openbar` command.
        .target(
            name: "IslandProtocol",
            path: "Sources/IslandProtocol"
        ),
        .executableTarget(
            name: "Openbar",
            dependencies: ["VMStatisticsCompat", "HIDEventSystem", "IslandProtocol", "CArchive"],
            path: "Sources/Openbar"
        ),
        // `openbar notify`, `openbar ask` and `openbar mcp`; build.sh stages
        // it as Contents/Helpers/openbar (a different name from the app's
        // own Openbar on a volume that ignores case).
        .executableTarget(
            name: "OpenbarCLI",
            dependencies: ["IslandProtocol"],
            path: "Sources/OpenbarCLI"
        )
    ]
)
