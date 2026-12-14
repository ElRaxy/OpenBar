// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Voice notes from the phone: the Ogg pages, the Opus sound, and what the
/// message says, against the cases and files Windows and Linux use too.
enum PhoneVoiceTests {
    static let casesPath = "windows/src-tauri/src/phone/phone_cases.json"
    static let fixtures = "windows/src-tauri/src/phone/voice_fixtures/"

    static func fixture(_ name: String) -> Data {
        FileManager.default.contents(atPath: fixtures + name) ?? Data()
    }

    /// An Ogg page of a stream, its CRC left zero (it isn't checked).
    static func page(serial: UInt32 = 7, sequence: UInt32, flags: UInt8 = 0, granule: Int64 = 0,
                     laces: [UInt8], body: [UInt8]) -> Data {
        var d = Data("OggS".utf8)
        d.append(0)
        d.append(flags)
        withUnsafeBytes(of: granule.littleEndian) { d.append(contentsOf: $0) }
        withUnsafeBytes(of: serial.littleEndian) { d.append(contentsOf: $0) }
        withUnsafeBytes(of: sequence.littleEndian) { d.append(contentsOf: $0) }
        d.append(contentsOf: [0, 0, 0, 0])
        d.append(UInt8(laces.count))
        d.append(contentsOf: laces)
        d.append(contentsOf: body)
        return d
    }

    static func run(_ suite: TestSuite) {
        suite.run("phone voice: the message's duration and type, as Windows and Linux read them") {
            guard let data = FileManager.default.contents(atPath: casesPath),
                  let cases = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let voice = cases["voice"] as? [String: Any] else {
                return suite.expect(false, "voice cases readable at \(casesPath)")
            }
            let gates = voice["gate"] as? [[String: Any]] ?? []
            for item in gates {
                let expect: PhoneVoice.Gate? = ["fetch": .fetch, "tooLong": .tooLong, "notOgg": .notOgg][item["expect"] as? String ?? ""]
                let got = PhoneVoice.gate(item["voice"] as? [String: Any] ?? [:])
                suite.expect(got == expect, "gate \(item["name"] ?? "?"): \(got)")
            }
            suite.expect(gates.count >= 8, "gate cases: \(gates.count)")
            for item in voice["echo"] as? [[String: Any]] ?? [] {
                let got = PhoneVoice.echo(item["words"] as? String ?? "", cut: item["cut"] as? Bool ?? false)
                suite.expect(got == item["expect"] as? String, "echo: \(got.debugDescription)")
            }
            suite.expect(PhoneVoice.gate([:]) == .fetch, "nothing said: the file tells")
            suite.expect(PhoneVoice.waits("and run the tests", picture: false), "words wait behind a voice note")
            suite.expect(!PhoneVoice.waits("  /stop", picture: false), "a command doesn't wait")
            suite.expect(PhoneVoice.waits("/tmp/shot.png looks off", picture: true),
                         "a photo waits whatever its caption starts with")
            suite.expect(PhoneVoice.waits("", picture: true), "a photo with no caption waits")
            if let long = voice["echoLong"] as? [String: Any], let times = long["times"] as? Int,
               let shows = long["shows"] as? Int, let ending = long["endsWith"] as? String {
                let echo = PhoneVoice.echo(String(repeating: long["repeat"] as? String ?? "", count: times))
                let shown = echo.dropFirst("<i>".count).dropLast(ending.count)
                suite.expect(echo.hasSuffix(ending) && shown.utf16.count <= shows && !echo.contains("\n"),
                             "a long one shows one short line: \(shown.utf16.count)")
            } else {
                suite.expect(false, "echoLong case readable")
            }
            for item in voice["joined"] as? [[String: Any]] ?? [] {
                let got = PhoneVoice.joined(item["pieces"] as? [String] ?? [])
                suite.expect(got == item["expect"] as? String, "joined \(item["pieces"] ?? []): \(got.debugDescription)")
            }
            for item in voice["spoken"] as? [[String: Any]] ?? [] {
                let words = item["words"] as? String
                    ?? String(repeating: item["repeat"] as? String ?? "", count: item["times"] as? Int ?? 0)
                let (text, cut) = PhoneVoice.spoken(words)
                let fits = (item["text"] as? String).map { $0 == text } ?? (text.utf16.count == item["length"] as? Int)
                suite.expect(fits && cut == item["cut"] as? Bool, "spoken: \(text.utf16.count) cut \(cut)")
                // What reaches the session is all the echo says went, and the cut
                // notice shows exactly when some was left out.
                suite.expect(NotchClaudeSessionsSupport.reply(text) == text, "spoken \(text.count) delivered as heard")
                suite.expect(PhoneVoice.echo(text, cut: cut).contains(PhoneMessages.voiceCut) == cut,
                             "spoken \(text.count): cut notice \(cut)")
            }
            // The limit holds even when the work ignores being cancelled.
            let started = Date()
            let done = DispatchSemaphore(value: 0)
            final class Box: @unchecked Sendable { var result: Result<String, Error>? }
            let box = Box()
            Task.detached {
                do {
                    box.result = .success(try await PhoneVoice.within(.milliseconds(200), otherwise: CancellationError()) {
                        await withCheckedContinuation { (late: CheckedContinuation<String, Never>) in
                            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { late.resume(returning: "late") }
                        }
                    })
                } catch {
                    box.result = .failure(error)
                }
                done.signal()
            }
            _ = done.wait(timeout: .now() + 5)
            let took = Date().timeIntervalSince(started)
            if case .failure = box.result {
                suite.expect(took < 1.5, "gave up after its limit, not the work's 3 s: \(took)")
            } else {
                suite.expect(false, "a work past its limit gives the limit's error: \(String(describing: box.result))")
            }
        }

        suite.run("phone voice: Ogg pages and their packets") {
            // A packet of 300 bytes (laced 255 + 45) and one of 10, on one page.
            let big = [UInt8](repeating: 1, count: 300), small = [UInt8](repeating: 2, count: 10)
            var file = page(sequence: 0, flags: 0x02, granule: 960, laces: [255, 45, 10], body: big + small)
            // A packet of 600 bytes across two pages: 255 + 255 on the first,
            // carried on with 90 on the next (flag 0x01).
            let span = [UInt8](repeating: 3, count: 600)
            file += page(sequence: 1, granule: -1, laces: [255, 255], body: Array(span[0..<510]))
            // Another stream's page in between is passed by.
            file += page(serial: 99, sequence: 0, flags: 0x02, granule: 5, laces: [4], body: [9, 9, 9, 9])
            file += page(sequence: 2, flags: 0x01, granule: 2880, laces: [90], body: Array(span[510...]))
            let read = try? PhoneVoice.packets(file)
            suite.expect(read?.packets == [Data(big), Data(small), Data(span)], "packets: \(read?.packets.map(\.count) ?? [])")
            suite.expect(read?.granule == 2880, "the last page that ends a packet says where the sound ends")
            // A page that doesn't carry it on drops the unfinished packet.
            var dropped = page(sequence: 0, flags: 0x02, laces: [255], body: [UInt8](repeating: 4, count: 255))
            dropped += page(sequence: 1, granule: 480, laces: [3], body: [5, 5, 5])
            suite.expect((try? PhoneVoice.packets(dropped))?.packets == [Data([5, 5, 5])], "unfinished packet dropped")
            // What isn't Ogg, or ends inside a page or a packet.
            func fails(_ data: Data, _ why: PhoneVoice.Unreadable, _ what: String) {
                do {
                    _ = try PhoneVoice.packets(data)
                    suite.expect(false, "\(what): read")
                } catch {
                    suite.expect(error as? PhoneVoice.Unreadable == why, "\(what): \(error)")
                }
            }
            fails(Data("ID3 not ogg".utf8), .notOgg, "an MP3")
            fails(Data(), .notOgg, "nothing")
            fails(file.prefix(file.count - 20), .broken, "cut inside a page")
            fails(file.prefix(20), .broken, "cut inside a header")
            fails(page(sequence: 0, laces: [255], body: [UInt8](repeating: 1, count: 255)), .broken, "ends inside a packet")
            var junk = page(sequence: 0, granule: 1, laces: [1], body: [1])
            junk += Data("garbage after it".utf8)
            fails(junk, .broken, "not a page after a page")
        }

        suite.run("phone voice: Opus heads and packet lengths") {
            func head(_ channels: UInt8, family: UInt8 = 0, version: UInt8 = 1) -> Data {
                Data("OpusHead".utf8) + Data([version, channels, 0x38, 0x01, 0x80, 0xBB, 0, 0, 0, 0, family])
            }
            suite.expect((try? PhoneVoice.head(head(1))).map { [$0.channels, $0.preSkip] } == [1, 312], "mono")
            suite.expect((try? PhoneVoice.head(head(2))).map { [$0.channels, $0.preSkip] } == [2, 312], "stereo")
            for (bad, what) in [(head(6, family: 1), "surround"), (head(0), "no channels"), (head(2, family: 255), "family 255"),
                                (head(1, version: 16), "version 1.0"), (Data("OpusHead".utf8), "short"),
                                (Data("OpusTags12345678901".utf8), "not a head")] {
                suite.expect((try? PhoneVoice.head(bad)) == nil, "turned down: \(what)")
            }
            // TOC: config 1 (SILK 20 ms) one frame; config 3 (60 ms) two; CELT 2.5 ms;
            // code 3 with its count; none, zero or past 120 ms are no packet.
            suite.expect(PhoneVoice.frames(Data([1 << 3])) == 960, "20 ms")
            suite.expect(PhoneVoice.frames(Data([3 << 3 | 1, 0])) == 5760, "2 × 60 ms")
            suite.expect(PhoneVoice.frames(Data([16 << 3])) == 120, "2.5 ms")
            suite.expect(PhoneVoice.frames(Data([1 << 3 | 3, 3])) == 2880, "3 × 20 ms")
            suite.expect(PhoneVoice.frames(Data([1 << 3 | 3])) == nil, "code 3 without its count")
            suite.expect(PhoneVoice.frames(Data([1 << 3 | 3, 0])) == nil, "no frames")
            suite.expect(PhoneVoice.frames(Data([3 << 3 | 3, 3])) == nil, "180 ms")
            suite.expect(PhoneVoice.frames(Data()) == nil, "empty")
        }

        suite.run("phone voice: Telegram's and Discord's notes decode to their length at 16 kHz") {
            // ffprobe: 2.138 s (20 ms packets), 2.986 s (60 ms), 0.507 s (stereo).
            for (name, seconds) in [("en-20ms.ogg", 2.138), ("pl-60ms.ogg", 2.986), ("tone-stereo.ogg", 0.507)] {
                do {
                    let sound = try PhoneVoice.decode(fixture(name))
                    let length = Double(sound.count) / PhoneVoice.rate
                    suite.expect(abs(length - seconds) < 0.03, "\(name): \(length) s")
                    suite.expect(PhoneVoice.heardSpeech(sound), "\(name): heard")
                    suite.expect(sound.allSatisfy { $0.isFinite && abs($0) <= 1.5 }, "\(name): sound")
                } catch {
                    suite.expect(false, "\(name): \(error)")
                }
            }
            let quiet = (try? PhoneVoice.decode(fixture("silence.ogg"))) ?? []
            suite.expect(!quiet.isEmpty && !PhoneVoice.heardSpeech(quiet), "a quiet room has no speech")
            suite.expect(!PhoneVoice.heardSpeech([]), "nothing has no speech")
            do {
                _ = try PhoneVoice.decode(fixture("en-20ms.ogg"), maxSeconds: 1)
                suite.expect(false, "longer than it said")
            } catch {
                suite.expect(error as? PhoneVoice.Unreadable == .tooLong, "cut off: \(error)")
            }
            suite.expect((try? PhoneVoice.decode(fixture("en-20ms.ogg"), maxSeconds: 2)) != nil, "2.14 s within 2 s and its second over")
            // Only its two headers: no sound.
            let en = fixture("en-20ms.ogg")
            if let stream = try? PhoneVoice.packets(en) {
                let headers = page(sequence: 0, flags: 0x02, laces: [UInt8(stream.packets[0].count)], body: [UInt8](stream.packets[0]))
                    + page(sequence: 1, flags: 0x04, laces: [UInt8(stream.packets[1].count)], body: [UInt8](stream.packets[1]))
                do {
                    _ = try PhoneVoice.decode(headers)
                    suite.expect(false, "headers alone decoded")
                } catch {
                    suite.expect(error as? PhoneVoice.Unreadable == .broken || error as? PhoneVoice.Unreadable == .undecodable,
                                 "headers alone: \(error)")
                }
            }
        }

        suite.run("phone voice: damaged notes fail, never crash") {
            var seed: UInt64 = 0x2545_F491_4F6C_DD1D
            func next() -> UInt64 {
                seed ^= seed << 13
                seed ^= seed >> 7
                seed ^= seed << 17
                return seed
            }
            var outcomes = 0
            for name in ["en-20ms.ogg", "pl-60ms.ogg", "tone-stereo.ogg"] {
                let original = [UInt8](fixture(name))
                guard original.count > 200 else { return suite.expect(false, "\(name) missing") }
                for _ in 0..<150 {
                    var bytes = original
                    for _ in 0..<(1 + Int(next() % 24)) {
                        bytes[120 + Int(next() % UInt64(bytes.count - 120))] = UInt8(truncatingIfNeeded: next())
                    }
                    _ = try? PhoneVoice.decode(Data(bytes))
                    outcomes += 1
                }
            }
            suite.expect(outcomes == 450, "every damaged note came back")
        }

        suite.run("phone voice: the file the recognizers get") {
            let wav = PhoneVoice.wav([Float](repeating: 0.5, count: 16000))
            let samples = 16000 + 12800
            suite.expect(wav.count == 44 + samples * 2, "a second, and 0.8 s of quiet after it: \(wav.count)")
            suite.expect(wav.prefix(4) == Data("RIFF".utf8) && wav[8..<16] == Data("WAVEfmt ".utf8), "a WAV")
            suite.expect(wav[24..<28] == Data([0x80, 0x3E, 0, 0]), "16 kHz")
            suite.expect(wav[44..<46] == Data([0xFF, 0x3F]), "0.5 as 16383")
            suite.expect(wav.suffix(2) == Data([0, 0]), "quiet at its end")
        }
    }
}
