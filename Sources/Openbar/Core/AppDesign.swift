// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

/// Settings › General › Design. Classic is the black island and Openbar's own
/// panels; Liquid Glass follows macOS 26's Control Center: what is behind the
/// island shows through blurred and dimmed, and each control on it is a pane
/// of glass of its own. The same choice exists on Windows and Linux.
enum AppDesign: String, CaseIterable, Identifiable {
    case classic
    case liquidGlass

    var id: String { rawValue }

    static let fallback: AppDesign = .classic

    static func sanitized(_ raw: String?) -> AppDesign {
        guard let raw, let value = AppDesign(rawValue: raw) else { return fallback }
        return value
    }

    /// Liquid Glass needs macOS 26 and an SDK that has it.
    static var isSupported: Bool {
#if compiler(>=6.2)
        if #available(macOS 26.0, *) { return true }
#endif
        return false
    }

    /// Whether glass is drawn now: Reduce Transparency puts everything back on the classic look.
    func drawsGlass(reduceTransparency: Bool) -> Bool {
        self == .liquidGlass && Self.isSupported && !reduceTransparency
    }
}
