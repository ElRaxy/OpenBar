// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy
//
// Lo que el asistente recuerda por voz («recuerda que…»), traído tal cual de muster (MusterNotchCore).

import Foundation

public struct Recuerdo: Codable, Equatable, Sendable {
    public let id: String
    public let texto: String
    public let creado: Date
}

public struct MemoriaAsistente: Codable, Equatable, Sendable {
    public private(set) var recuerdos: [Recuerdo] = []

    public init() {}

    public mutating func recordar(_ texto: String) {
        let limpio = texto.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !limpio.isEmpty else { return }
        recuerdos.append(Recuerdo(id: UUID().uuidString, texto: limpio, creado: Date()))
    }

    @discardableResult public mutating func olvidar(_ texto: String) -> Bool {
        let clave = Asistente.plegar(texto)
        guard !clave.isEmpty else { return false }
        let cantidad = recuerdos.count
        recuerdos.removeAll { Asistente.plegar($0.texto).contains(clave) }
        return recuerdos.count != cantidad
    }

    public func contexto(limite: Int = 800) -> String? {
        guard limite > 0, !recuerdos.isEmpty else { return nil }
        return String(recuerdos.reversed().map(\.texto).joined(separator: "\n").prefix(limite))
            .trimmingCharacters(in: .newlines)
    }

    public static func cargar(de url: URL) -> Self {
        guard let datos = try? Data(contentsOf: url),
              let memoria = try? JSONDecoder().decode(Self.self, from: datos) else { return .init() }
        return memoria
    }

    public func guardar(en url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
