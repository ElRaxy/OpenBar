// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// El aviso de cuota necesita un ritmo fiable y margen antes del reinicio.
enum RitmoCuotaTests {
    static func run(_ suite: TestSuite) {
        suite.run("cuotas: ritmo") { ritmo(suite) }
    }

    static func ritmo(_ suite: TestSuite) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let reinicio = now.addingTimeInterval(9000)
        let rapida = ventana(usado: 80, reinicio: reinicio)
        let lenta = ventana(usado: 30, reinicio: reinicio)

        if let fin = NotchSessionLimitsSupport.seAcaba(rapida, now: now) {
            suite.expect(abs(fin.timeIntervalSince(now) - 2250) < 1,
                         "al 80 % a mitad de ventana quedan 2250 segundos")
        } else {
            suite.expect(false, "al 80 % a mitad de ventana hay fecha de agotamiento")
        }
        suite.expect(NotchSessionLimitsSupport.seAcaba(lenta, now: now) == nil,
                     "al 30 % a mitad de ventana se llega al reinicio")
        suite.expect(NotchSessionLimitsSupport.seAcaba(ventana(usado: 0, reinicio: reinicio), now: now) == nil,
                     "sin consumo no hay fecha de agotamiento")
        suite.expect(NotchSessionLimitsSupport.seAcaba(ventana(usado: 100, reinicio: reinicio), now: now) == nil,
                     "la cuota agotada no tiene previsión")
        suite.expect(NotchSessionLimitsSupport.seAcaba(
            ventana(usado: 80, minutos: nil, reinicio: reinicio), now: now) == nil,
                     "sin duración no hay previsión")
        suite.expect(NotchSessionLimitsSupport.seAcaba(ventana(usado: 80, reinicio: nil), now: now) == nil,
                     "sin reinicio no hay previsión")
        suite.expect(NotchSessionLimitsSupport.seAcaba(
            ventana(usado: 50, reinicio: now.addingTimeInterval(0.98 * 18000)), now: now) == nil,
                     "un 2 % transcurrido aún no da un ritmo fiable")
        suite.expect(NotchSessionLimitsSupport.seAcaba(
            ventana(usado: 100.0 * 9000 / 17880, reinicio: reinicio), now: now) == nil,
                     "agotarse dos minutos antes del reinicio queda dentro del margen")

        let locale = Locale(identifier: "es_ES")
        suite.expect(NotchSessionLimitsSupport.textoRitmo(rapida, now: now, locale: locale)?
            .hasPrefix("a este ritmo se acaba ") == true, "el ritmo alto avisa en la lectura")
        suite.expect(NotchSessionLimitsSupport.textoRitmo(lenta, now: now, locale: locale) == nil,
                     "el ritmo bajo no avisa en la lectura")
        let vista = (try? String(contentsOfFile: "Sources/Openbar/UI/Notch/NotchSessionGroupQuotas.swift", encoding: .utf8)) ?? ""
        suite.expect(vista.contains("NotchSessionLimitsSupport.textoRitmo(") && vista.contains("mark: AgentLimitSupport.pace("),
                     "la cabecera lleva el aviso de ritmo y la marca en el aro")
    }

    private static func ventana(usado: Double, minutos: Int? = 300, reinicio: Date?) -> AgentLimitWindow {
        AgentLimitWindow(id: "5h", kind: .session, minutes: minutos, scope: nil,
                         usedPercent: usado, resetsAt: reinicio)
    }
}
