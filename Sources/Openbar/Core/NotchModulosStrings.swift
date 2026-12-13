// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy
//
// 13-12 (módulos de la isla): textos que solo trae el fork. Castellano y, para las demás lenguas, inglés.

import Foundation

enum NotchModulosStrings {
    /// Bajo «Suelta archivos aquí» en la bandeja vacía: qué se hace después con ellos.
    static func shelfShareHint(_ language: AppLanguage) -> String {
        language == .es ? "Luego compártelos por AirDrop o arrástralos a otra app."
            : "Then share them over AirDrop or drag them into another app."
    }
}
