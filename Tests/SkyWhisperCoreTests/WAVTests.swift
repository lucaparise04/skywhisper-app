import XCTest
@testable import SkyWhisperCore

final class WAVTests: XCTestCase {
    func testWriteThenReadRoundTrip() throws {
        let dir = try makeTempDir("wav"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a/output.wav")
        let samples: [Float] = (0..<16_000).map { 0.5 * sin(Float($0) * 0.02) }
        let w = try WAVWriter(url: url); try w.append(samples: samples); try w.close()
        let r = try WAVReader.read(url)
        XCTAssertEqual(r.samples.count, 16_000); XCTAssertEqual(r.durationSeconds, 1.0, accuracy: 1e-9)
        for i in stride(from: 0, to: 16_000, by: 997) { XCTAssertEqual(r.samples[i], samples[i], accuracy: 1.0 / 16_000) }
        let raw = try Data(contentsOf: url)
        XCTAssertEqual(raw.count, 44 + 32_000)                                  // cabecera canónica de 44 bytes
        func le32(_ o: Int) -> Int { Int(raw[o]) | Int(raw[o + 1]) << 8 | Int(raw[o + 2]) << 16 | Int(raw[o + 3]) << 24 }
        XCTAssertEqual(le32(4), 36 + 32_000)                                    // tamaño RIFF: lo exigen los reproductores
        XCTAssertEqual(le32(24), 16_000); XCTAssertEqual(le32(28), 32_000)      // frecuencia y tasa de bytes
        XCTAssertEqual(le32(40), 32_000)                                        // tamaño del bloque data
        let mode = (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber).intValue
        XCTAssertEqual(mode & 0o777, 0o600)
    }

    func testRejectsWrongFormatAndGarbage() throws {
        let dir = try makeTempDir("wav2"); defer { try? FileManager.default.removeItem(at: dir) }
        let bad = dir.appendingPathComponent("x.wav"); try Data("no soy un wav".utf8).write(to: bad)
        XCTAssertThrowsError(try WAVReader.read(bad)) { XCTAssertEqual($0 as? WAVError, .notWAV) }
        // Un WAV estéreo de 44,1 kHz no vale.
        var h = WAVWriter.header(dataBytes: 4)
        h.replaceSubrange(22..<24, with: [2, 0]); h.replaceSubrange(24..<28, with: [0x44, 0xAC, 0, 0]); h.append(Data(count: 4))
        let st = dir.appendingPathComponent("st.wav"); try h.write(to: st)
        XCTAssertThrowsError(try WAVReader.read(st)) { e in
            guard case WAVError.unsupportedFormat = e else { return XCTFail("\(e)") }
        }
    }

    func testFileAudioSourceDeliversEverythingInChunks() throws {
        let dir = try makeTempDir("fas"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.wav"); try writeTestWAV(url, seconds: 1.0)
        let src = try FileAudioSource(url: url, realTime: false, chunkSamples: 1_600)
        try src.start()
        var total = 0, chunks = 0
        while let c = src.nextChunk() { total += c.count; chunks += 1 }
        XCTAssertEqual(total, 16_000); XCTAssertEqual(chunks, 10)
    }

    func testFileAudioSourceRealTimeUsesTheClock() throws {
        let dir = try makeTempDir("fas2"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.wav"); try writeTestWAV(url, seconds: 0.5)
        let src = try FileAudioSource(url: url, realTime: true, chunkSamples: 1_600)
        let t0 = Date(); try src.start()
        while src.nextChunk() != nil {}
        XCTAssertGreaterThan(Date().timeIntervalSince(t0), 0.35)      // 0,5 s de audio no se entrega de golpe
    }
}
