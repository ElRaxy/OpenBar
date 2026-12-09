// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

enum SessionSoundPackTests {
    private static let expectedID = "d5f780d03a9095400207a0c10fc13f22e23f48141fd057b51662ba79ca149db0"
    private static let manifest = "openbar-sounds.json"

    static func run(_ suite: TestSuite) {
        suite.run("session sound pack import and playback lookup") {
            withDirectory(suite, checkImport)
        }
        suite.run("session sound pack manifest and limits") {
            withDirectory(suite, checkLimits)
        }
        suite.run("session sound pack ZIP paths") {
            withDirectory(suite, checkZIPPaths)
        }
    }

    private static func withDirectory(_ suite: TestSuite, _ body: (TestSuite, URL) throws -> Void) {
        let manager = FileManager.default
        let dir = manager.temporaryDirectory.appendingPathComponent("session-sound-test-\(UUID().uuidString)")
        do {
            try manager.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? manager.removeItem(at: dir) }
            try body(suite, dir)
        } catch {
            suite.expect(false, "Unexpected error: \(error)")
        }
    }

    private static func example() throws -> Data {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: repo.appendingPathComponent("docs/examples/session-sounds-retro.zip"))
    }

    private static func checkImport(_ suite: TestSuite, _ dir: URL) throws {
        let zip = dir.appendingPathComponent("Retro.zip")
        let root = dir.appendingPathComponent("installed")
        try example().write(to: zip)
        let pack = try SessionSoundPacks.install(zip, root: root)
        suite.expect(pack.id == expectedID && pack.events == SessionSoundKind.allCases, "portable ZIP ID and events")
        let reimported = try SessionSoundPacks.install(zip, root: root)
        suite.expect(reimported.id == pack.id && SessionSoundPacks.list(root: root).count == 1, "idempotent import")
        try FileManager.default.removeItem(at: zip)
        let choice = pack.choice(for: .permission)
        suite.expect(SessionSoundPacks.soundFile(choice, root: root)?.lastPathComponent == "permission.wav",
                     "installed sound survives deletion of source")
        for forged in ["pack:../permission", "pack:/permission", "pack:\(pack.id)/../permission", "pack:\(pack.id)/bogus"] {
            suite.expect(SessionSoundPacks.soundFile(forged, root: root) == nil, "invalid choice is rejected")
        }
        let name = "com.openbar.tests.soundpack.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            suite.expect(false, "Could not open test settings")
            return
        }
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(choice, forKey: SessionSoundKind.permission.preferenceKey)
        defaults.set(pack.choice(for: .finished), forKey: SessionSoundKind.finished.preferenceKey)
        defaults.set("openbar:soft", forKey: SessionSoundKind.question.preferenceKey)
        try SessionSoundPacks.remove(pack.id, root: root, defaults: defaults)
        suite.expect(SessionSoundPreferences.choice(.permission, in: defaults) == ""
                     && SessionSoundPreferences.choice(.finished, in: defaults) == "none"
                     && SessionSoundPreferences.choice(.question, in: defaults) == "openbar:soft", "only affected defaults are restored")
        suite.expect(SessionSoundPacks.soundFile(choice, root: root) == nil
                     && SessionSoundPacks.list(root: root).isEmpty, "removed pack disappears from playback and settings")
    }

    private static func pcm(rate: UInt32, frames: UInt32) -> Data {
        var wave = Data("RIFF".utf8)
        func add<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { wave.append(contentsOf: $0) }
        }
        let bytes = frames * 2
        add(36 + bytes)
        wave.append(contentsOf: "WAVEfmt ".utf8)
        add(UInt32(16))
        add(UInt16(1))
        add(UInt16(1))
        add(rate)
        add(rate * 2)
        add(UInt16(2))
        add(UInt16(16))
        wave.append(contentsOf: "data".utf8)
        add(bytes)
        wave.append(Data(repeating: 0, count: Int(bytes)))
        return wave
    }

    private static func rejects(_ suite: TestSuite, _ source: URL, root: URL, message: String) {
        do {
            _ = try SessionSoundPacks.install(source, root: root)
            suite.expect(false, "Expected rejection mentioning \(message)")
        } catch {
            suite.expect(error.localizedDescription.contains(message), "\(error.localizedDescription) should mention \(message)")
        }
    }

    private static func checkLimits(_ suite: TestSuite, _ dir: URL) throws {
        let manager = FileManager.default
        let source = dir.appendingPathComponent("My sounds")
        let root = dir.appendingPathComponent("installed")
        try manager.createDirectory(at: source, withIntermediateDirectories: false)
        let wave = source.appendingPathComponent("question.wav")
        let info = source.appendingPathComponent(manifest)
        let short = pcm(rate: 8_000, frames: 500)
        try short.write(to: wave)
        let pack = try SessionSoundPacks.install(source, root: root)
        suite.expect(pack.events == [.question] && pack.name == "My sounds", "manifest-less folder maps event filenames")
        suite.expect(SessionSoundPacks.soundFile("pack:\(pack.id)/permission", root: root) == nil, "unmapped ID is unavailable")
        for text in ["{", #"{"name":"broken","sounds":{"finished":"missing.wav"}}"#,
                     #"{"name":"broken","sounds":{"bogus":"question.wav"}}"#,
                     #"{"name":"broken","sounds":{"question":"../question.wav"}}"#] {
            try Data(text.utf8).write(to: info)
            rejects(suite, source, root: root, message: manifest)
        }
        try manager.removeItem(at: info)
        let textFile = source.appendingPathComponent("bad.txt")
        try Data().write(to: textFile)
        rejects(suite, source, root: root, message: "bad.txt")
        try manager.removeItem(at: textFile)
        var float = short
        float[20] = 3
        try float.write(to: wave)
        rejects(suite, source, root: root, message: "PCM")
        var extended = short
        let length = short.count + 16
        extended.replaceSubrange(4..<8, with: [UInt8(length & 255), UInt8(length >> 8), 0, 0])
        extended.replaceSubrange(16..<22, with: [40, 0, 0, 0, 0xfe, 0xff])
        extended.insert(contentsOf: [22, 0, 16, 0, 4, 0, 0, 0,
                                     1, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71], at: 36)
        try extended.write(to: wave)
        let extendedPack = try SessionSoundPacks.install(source, root: dir.appendingPathComponent("extended"))
        suite.expect(extendedPack.events == [.question], "WAVE_FORMAT_EXTENSIBLE with PCM is accepted")
        try Data(repeating: 0, count: 2_000_001).write(to: wave)
        rejects(suite, source, root: root, message: "2 MB")
        try pcm(rate: 8_000, frames: 80_001).write(to: wave)
        rejects(suite, source, root: root, message: "10 second")
        try short.write(to: wave)
        for i in 0..<20 { try short.write(to: source.appendingPathComponent("\(i).wav")) }
        rejects(suite, source, root: root, message: "20 files")
        for i in 0..<20 { try manager.removeItem(at: source.appendingPathComponent("\(i).wav")) }
        let big = pcm(rate: 96_000, frames: 900_000)
        for i in 0..<6 { try big.write(to: source.appendingPathComponent("\(i).wav")) }
        rejects(suite, source, root: root, message: "10 MB")
        suite.expect(SessionSoundPacks.list(root: root).map(\.id) == [pack.id], "failures leave only the original installation")
    }

    private static func checkZIPPaths(_ suite: TestSuite, _ dir: URL) throws {
        let root = dir.appendingPathComponent("installed")
        let zip = dir.appendingPathComponent("bad.zip")
        let good = try example()
        let name = Data("ask.wav".utf8)
        guard let local = good.range(of: name),
              let central = good.range(of: name, in: local.upperBound..<good.endIndex) else {
            suite.expect(false, "Example ZIP is missing its test entry")
            return
        }
        for bad in ["../.wav", "/ab.wav", "C:/a.xx"] {
            var bytes = good
            bytes.replaceSubrange(local, with: bad.utf8)
            bytes.replaceSubrange(central, with: bad.utf8)
            try bytes.write(to: zip)
            rejects(suite, zip, root: root, message: "unsafe ZIP path")
        }
        let header = central.lowerBound - 46
        var symlink = good
        symlink[header + 5] = 3 // Unix file attributes
        symlink.replaceSubrange((header + 38)..<(header + 42), with: [0, 0, 255, 161])
        try symlink.write(to: zip)
        rejects(suite, zip, root: root, message: "links")
        suite.expect(!FileManager.default.fileExists(atPath: root.path), "ZIP rejection leaves no installation")
    }
}
