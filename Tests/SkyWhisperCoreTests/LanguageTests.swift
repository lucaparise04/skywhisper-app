import XCTest
@testable import SkyWhisperCore

final class LanguageTests: XCTestCase {
    private func tinyWav() throws -> (URL, URL) {
        let dir = try makeTempDir("lang"); let u = dir.appendingPathComponent("a.wav"); try writeTestWAV(u, seconds: 0.3); return (dir, u)
    }

    func testStoredLanguageIsTheOneTheEngineReportedNotAuto() throws {
        let (dir, wav) = try tinyWav(); defer { try? FileManager.default.removeItem(at: dir) }
        let c = EngineClient(launch: fakeEngineLaunch(mode: "italian")); defer { c.shutdown() }
        let r = try c.transcribe(wav: wav, language: "auto", bias: nil, timeout: 10)       // ajuste «auto» = el motor decide
        XCTAssertEqual(r.language, "it")
        let h = try HistoryStore(url: dir.appendingPathComponent("h.sqlite"), reserveBytes: testReserveBytes)
        let row = RecordingRow(transcription: r, durationMs: 300, modelName: "fake", audioPath: nil, source: "bench")
        try h.insert(row)
        XCTAssertEqual(try h.fetch(id: row.id)?.language, "it")                               // el detectado, nunca «auto»
        XCTAssertNotEqual(try h.fetch(id: row.id)?.language, "auto")
    }

    func testForcedLanguageReachesTheEngineAndIsWhatItReports() throws {
        let (dir, wav) = try tinyWav(); defer { try? FileManager.default.removeItem(at: dir) }
        let c = EngineClient(launch: fakeEngineLaunch(mode: "italian")); defer { c.shutdown() }
        XCTAssertEqual(try c.transcribe(wav: wav, language: "es", bias: nil, timeout: 10).language, "es")   // control: forzar cambia lo informado
        XCTAssertEqual(try c.transcribe(wav: wav, language: nil, bias: nil, timeout: 10).language, "it")
    }

    func testRowKeepsNilWhenEngineReportsNoLanguage() {
        let t = TranscriptionResult(text: "hola", language: nil, engineMs: 5)
        XCTAssertNil(RecordingRow(transcription: t, durationMs: 100, modelName: "x").language)       // nunca inventado
    }

    /// Fila «Idioma y sesgo» del plano: un vocabulario que supera el tope del motor se recorta por frecuencia y se anota.
    func testVocabularyOverTheEngineCapIsTrimmedAndReportedNotSilentlyTruncated() throws {
        let c = EngineClient(launch: fakeEngineLaunch(mode: "ok")); defer { c.shutdown() }     // el falso cuenta 2 tokens por palabra
        let vocab = (0..<300).map { "inventado\($0)" }
        let r = try BiasBuilder.build(vocabulary: vocab, frequencies: ["inventado299": 9, "inventado0": 1]) { try c.countTokens($0) }
        XCTAssertTrue(r.truncated); XCTAssertFalse(r.dropped.isEmpty); XCTAssertLessThanOrEqual(r.tokens, BiasBuilder.defaultMaxTokens)
        XCTAssertTrue(r.kept.contains("inventado299")); XCTAssertEqual(r.kept.count + r.dropped.count, 300)
    }
}
