// SPDX-License-Identifier: GPL-3.0-or-later
import CArchive
import CryptoKit
import Foundation

enum SessionSoundPacks {
    struct Pack: Codable, Identifiable, Sendable {
        let id: String
        let name: String
        let events: [SessionSoundKind]

        func choice(for event: SessionSoundKind) -> String {
            "pack:\(id)/\(event.rawValue)"
        }
    }

    private struct Manifest: Decodable {
        let name: String
        let author: String?
        let sounds: [String: String]
    }

    private struct Problem: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static let manifestName = "openbar-sounds.json"
    private static let fileLimit = 2_000_000
    private static let packLimit = 10_000_000
    private static let zipLimit = 12_000_000
    private static let countLimit = 20
    private static let pcmSubformat: [UInt8] = [
        1, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71
    ]

    static var appRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.openbar.island")
            .appendingPathComponent("SoundPacks", isDirectory: true)
    }

    private static func fileType(_ url: URL) -> FileAttributeType? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attributes?[.type] as? FileAttributeType
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 32 || (127...159).contains(scalar.value)
    }

    private static func safePath(_ path: String) -> Bool {
        path.utf8.count <= 1024 && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".." && $0.last != "." && $0.last != " "
                && !$0.unicodeScalars.contains { isControl($0) || "\\:*?\"<>|".unicodeScalars.contains($0) }
        }
    }

    private static func read(_ url: URL, limit: Int, name: String) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while data.count <= limit, let chunk = try file.read(upToCount: min(64 * 1024, limit + 1 - data.count)),
              !chunk.isEmpty {
            data.append(chunk)
        }
        guard data.count <= limit else {
            throw Problem("\(name): file exceeds the \(limit / 1_000_000) MB limit.")
        }
        return data
    }

    private struct Input {
        var files: [Data: Data] = [:]
        var names: Set<Data> = []
        var total = 0

        mutating func add(_ name: String, size: Int64, read: () throws -> Data) throws {
            guard files.count < countLimit else {
                throw Problem("\(name): a pack can contain at most \(countLimit) files.")
            }
            guard name == manifestName || name.lowercased().hasSuffix(".wav") else {
                throw Problem("\(name): only PCM WAV sound files are supported.")
            }
            let folded = Data(name.utf8.map { (65...90).contains($0) ? $0 + 32 : $0 })
            guard names.insert(folded).inserted else { throw Problem("\(name): duplicate file name.") }
            guard size <= Int64(fileLimit) else { throw Problem("\(name): file exceeds the 2 MB limit.") }
            guard size <= Int64(packLimit - total) else { throw Problem("\(name): pack exceeds the 10 MB limit.") }
            let data = try read()
            total += data.count
            guard total <= packLimit else { throw Problem("\(name): pack exceeds the 10 MB limit.") }
            if name != manifestName { try validateWave(name, data) }
            files[Data(name.utf8)] = data
        }

        mutating func folder(_ root: URL, prefix: String = "") throws {
            for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
                let name = prefix + url.lastPathComponent
                guard safePath(name) else { throw Problem("\(name): unsafe path.") }
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                switch attributes[.type] as? FileAttributeType {
                case .typeDirectory:
                    try folder(url, prefix: name + "/")
                case .typeRegular:
                    let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
                    try add(name, size: size) {
                        try SessionSoundPacks.read(url, limit: fileLimit, name: name)
                    }
                default:
                    throw Problem("\(name): links and special files are not allowed.")
                }
            }
        }

        mutating func zip(_ bytes: Data) throws {
            try bytes.withUnsafeBytes { buffer in
                guard let archive = archive_read_new() else { throw Problem("Could not open ZIP reader.") }
                defer { archive_read_free(archive) }
                func fail(_ name: String) -> Problem {
                    let detail = archive_error_string(archive).map { String(cString: $0) } ?? "Invalid ZIP data."
                    return Problem("\(name): \(detail)")
                }
                guard archive_read_support_format_zip_seekable(archive) == ARCHIVE_OK,
                      archive_read_set_format_option(archive, "zip", "mac-ext", nil) == ARCHIVE_OK,
                      archive_read_set_format_option(archive, "zip", "hdrcharset", "UTF-8") == ARCHIVE_OK else {
                    throw fail("ZIP")
                }
                guard archive_read_open_memory(archive, buffer.baseAddress, buffer.count) == ARCHIVE_OK else {
                    throw fail("ZIP")
                }
                var header: OpaquePointer?
                while true {
                    let result = archive_read_next_header(archive, &header)
                    if result == ARCHIVE_EOF { break }
                    // A link's target can fail charset conversion (ARCHIVE_WARN) before its type is
                    // checked; read the entry anyway so links are rejected as links.
                    guard result == ARCHIVE_OK || result == ARCHIVE_WARN, let entry = header else { throw fail("ZIP") }
                    guard let path = archive_entry_pathname_utf8(entry), let name = String(validatingUTF8: path) else {
                        throw Problem("ZIP entry name is not UTF-8.")
                    }
                    let directory = openbar_archive_is_directory(entry) != 0
                    let safeName = directory && name.hasSuffix("/") ? String(name.dropLast()) : name
                    guard safePath(safeName) else { throw Problem("\(name): unsafe ZIP path.") }
                    guard (directory || openbar_archive_is_regular(entry) != 0), archive_entry_symlink(entry) == nil,
                          archive_entry_hardlink(entry) == nil else {
                        throw Problem("\(name): links and special ZIP entries are not allowed.")
                    }
                    guard result == ARCHIVE_OK else { throw fail(name) }
                    let size = archive_entry_size(entry)
                    if directory {
                        guard size == 0 else { throw Problem("\(name): directory entry contains data.") }
                        continue
                    }
                    try add(name, size: size) {
                        var data = Data()
                        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
                        while data.count <= fileLimit {
                            let limit = min(chunk.count, fileLimit + 1 - data.count)
                            let length = chunk.withUnsafeMutableBytes {
                                archive_read_data(archive, $0.baseAddress, limit)
                            }
                            if length < 0 { throw fail(name) }
                            if length == 0 { break }
                            data.append(contentsOf: chunk.prefix(length))
                        }
                        guard data.count <= fileLimit else { throw Problem("\(name): file exceeds the 2 MB limit.") }
                        return data
                    }
                }
            }
        }

        func manifest(fallback: String?) throws -> Manifest {
            let manifest: Manifest
            if let bytes = files[Data(manifestName.utf8)] {
                let json = bytes.starts(with: [0xef, 0xbb, 0xbf]) ? Data(bytes.dropFirst(3)) : bytes
                guard String(data: json, encoding: .utf8) != nil else {
                    throw Problem("\(manifestName): manifest must be UTF-8.")
                }
                do { manifest = try JSONDecoder().decode(Manifest.self, from: json) }
                catch { throw Problem("\(manifestName): invalid manifest (\(error)).") }
            } else {
                guard let fallback else { throw Problem("\(manifestName): missing from the ZIP root.") }
                let pairs = SessionSoundKind.allCases.compactMap { event -> (String, String)? in
                    let name = "\(event.rawValue).wav"
                    return files[Data(name.utf8)] == nil ? nil : (event.rawValue, name)
                }
                manifest = Manifest(name: fallback, author: nil, sounds: Dictionary(uniqueKeysWithValues: pairs))
            }
            guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !manifest.name.unicodeScalars.contains(where: isControl) else {
                throw Problem("\(manifestName): enter a non-empty pack name without control characters.")
            }
            guard !manifest.sounds.isEmpty else {
                throw Problem("\(manifestName): map at least one session event to a WAV file.")
            }
            for (event, name) in manifest.sounds {
                guard SessionSoundKind(rawValue: event) != nil else {
                    throw Problem("\(manifestName): unknown session event \(event).")
                }
                guard safePath(name), name != manifestName, files[Data(name.utf8)] != nil else {
                    throw Problem("\(manifestName): \(event) references a missing or invalid WAV file (\(name)).")
                }
            }
            return manifest
        }
    }

    private static func validateWave(_ name: String, _ bytes: Data) throws {
        let invalid = Problem("\(name): expected a valid PCM WAV file.")
        func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        guard bytes.count >= 12, bytes.prefix(4).elementsEqual("RIFF".utf8),
              bytes[8..<12].elementsEqual("WAVE".utf8), u32(4) + 8 == bytes.count else { throw invalid }
        var offset = 12
        var format: (rate: Int, align: Int)?
        var dataSize: Int?
        while offset + 8 <= bytes.count {
            let size = u32(offset + 4)
            let start = offset + 8
            guard size <= bytes.count - start else { throw invalid }
            if bytes[offset..<(offset + 4)].elementsEqual("fmt ".utf8) {
                guard size >= 16, format == nil, dataSize == nil else { throw invalid }
                let channels = u16(start + 2)
                let rate = u32(start + 4)
                let align = u16(start + 12)
                let width = u16(start + 14)
                let tag = u16(start)
                let pcm = tag == 1 || (tag == 0xfffe && size >= 40
                    && (22...(size - 18)).contains(u16(start + 16))
                    && u16(start + 18) > 0 && u16(start + 18) <= width
                    && bytes[(start + 24)..<(start + 40)].elementsEqual(pcmSubformat))
                guard pcm, channels > 0, rate > 0, [8, 16, 24, 32].contains(width),
                      align == channels * width / 8, u32(start + 8) == rate * align else { throw invalid }
                format = (rate, align)
            } else if bytes[offset..<(offset + 4)].elementsEqual("data".utf8) {
                guard format != nil, dataSize == nil else { throw invalid }
                dataSize = size
            }
            offset = start + size + size % 2
        }
        guard let format, let dataSize, offset == bytes.count, dataSize > 0, dataSize % format.align == 0 else {
            throw invalid
        }
        guard dataSize <= format.rate * format.align * 10 else {
            throw Problem("\(name): sound exceeds the 10 second limit.")
        }
    }

    private static func validID(_ id: String) -> Bool {
        id.utf8.count == 64 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func installed(_ id: String, root: URL) -> Pack? {
        guard validID(id), fileType(root) == .typeDirectory else { return nil }
        let folder = root.appendingPathComponent(id, isDirectory: true)
        let info = folder.appendingPathComponent(manifestName)
        guard fileType(folder) == .typeDirectory, fileType(info) == .typeRegular,
              let data = try? read(info, limit: fileLimit, name: manifestName),
              let pack = try? JSONDecoder().decode(Pack.self, from: data),
              pack.id == id, !pack.events.isEmpty,
              pack.events.allSatisfy({ fileType(folder.appendingPathComponent("\($0.rawValue).wav")) == .typeRegular })
        else { return nil }
        return pack
    }

    static func soundFile(_ choice: String, root: URL = appRoot) -> URL? {
        guard choice.hasPrefix("pack:") else { return nil }
        let parts = choice.dropFirst(5).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let event = SessionSoundKind(rawValue: String(parts[1])),
              let pack = installed(String(parts[0]), root: root), pack.events.contains(event) else { return nil }
        return root.appendingPathComponent(pack.id, isDirectory: true).appendingPathComponent("\(event.rawValue).wav")
    }

    static func list(root: URL = appRoot) -> [Pack] {
        guard fileType(root) == .typeDirectory,
              let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.compactMap { installed($0, root: root) }.sorted {
            ($0.name, $0.id) < ($1.name, $1.id)
        }
    }

    private static let installations = NSLock()

    static func install(_ source: URL, root: URL = appRoot) throws -> Pack {
        var input = Input()
        let fallback: String?
        if fileType(source) == .typeDirectory {
            try input.folder(source)
            fallback = source.lastPathComponent
        } else if fileType(source) == .typeRegular && source.pathExtension.lowercased() == "zip" {
            try input.zip(read(source, limit: zipLimit, name: source.lastPathComponent))
            fallback = nil
        } else {
            throw Problem("Select a folder or a ZIP file. Links are not allowed.")
        }
        let manifest = try input.manifest(fallback: fallback)
        let events = SessionSoundKind.allCases.filter { manifest.sounds[$0.rawValue] != nil }
        var hash = SHA256()
        func field(_ data: Data) {
            var length = UInt32(data.count).bigEndian
            withUnsafeBytes(of: &length) { hash.update(bufferPointer: $0) }
            hash.update(data: data)
        }
        field(Data(manifest.name.utf8))
        field(Data((manifest.author ?? "").utf8))
        var mapped: [SessionSoundKind: Data] = [:]
        for event in events {
            guard let name = manifest.sounds[event.rawValue], let data = input.files[Data(name.utf8)] else {
                throw Problem("\(manifestName): missing WAV for \(event.rawValue).")
            }
            mapped[event] = data
            field(Data(event.rawValue.utf8))
            field(data)
        }
        let id = hash.finalize().map { String(format: "%02x", $0) }.joined()
        let pack = Pack(id: id, name: manifest.name, events: events)
        let manager = FileManager.default
        installations.lock()
        defer { installations.unlock() }
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        guard fileType(root) == .typeDirectory else {
            throw Problem("Sound pack storage must be a regular directory.")
        }
        if let existing = installed(id, root: root) { return existing }
        let stage = root.appendingPathComponent(".\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: stage) }
        for (event, data) in mapped {
            try data.write(to: stage.appendingPathComponent("\(event.rawValue).wav"))
        }
        try JSONEncoder().encode(pack).write(to: stage.appendingPathComponent(manifestName))
        do { try manager.moveItem(at: stage, to: root.appendingPathComponent(id, isDirectory: true)) }
        catch {
            if let existing = installed(id, root: root) { return existing }
            throw error
        }
        return pack
    }

    static func remove(_ id: String, root: URL = appRoot, defaults: UserDefaults = .standard) throws {
        let manager = FileManager.default
        installations.lock()
        defer { installations.unlock() }
        guard validID(id), fileType(root) == .typeDirectory else { throw Problem("Sound pack is unavailable.") }
        let folder = root.appendingPathComponent(id, isDirectory: true)
        guard fileType(folder) == .typeDirectory else { throw Problem("Sound pack is unavailable.") }
        let trash = root.appendingPathComponent(".\(UUID().uuidString)", isDirectory: true)
        try manager.moveItem(at: folder, to: trash)
        for event in SessionSoundKind.allCases {
            if SessionSoundPreferences.choice(event, in: defaults).hasPrefix("pack:\(id)/") {
                defaults.set(SessionSoundPreferences.defaultChoice(event), forKey: event.preferenceKey)
            }
        }
        try? manager.removeItem(at: trash)
    }
}
