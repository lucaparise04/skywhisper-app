import XCTest
@testable import SkyWhisperCore

/// Al unir la puerta de voz con la recuperación de audios: un silencio dejaba su audio suelto y al reabrir la app salía «sin transcribir».
final class SilenceLeavesNothingTests: XCTestCase {
    private final class Silent: Transcriber, @unchecked Sendable {
        let voiced: Double
        init(voiced: Double) { self.voiced = voiced }
        func transcribe(wav: URL, language: String?, bias: String?, timeout: TimeInterval) throws -> TranscriptionResult {
            TranscriptionResult(text: "Thank you.", language: "en", engineMs: 1,
                                signals: SpeechSignals(durationS: 5, voicedS: voiced, voicedFrac: voiced / 5, voicedRunS: 0.1, languageProb: 0.5))
        }
    }
    private func bench(_ voiced: Double) throws -> DictationBench {
        try DictationBench(transcriber: Silent(voiced: voiced), cleaner: nil, config: .init(), makeSource: { PacedSource(paceMs: 5) })
    }
    private func dictate(_ b: DictationBench, seconds: Double) {
        b.controller.perform(.startCapture, at: 0); Thread.sleep(forTimeInterval: seconds * 0.007); b.controller.perform(.stopAndTranscribe, at: 1)
        XCTAssertTrue(b.controller.waitIdle(timeout: 10))
    }

    func testSilenceLeavesNoRowNoAudioAndNothingToRecover() throws {
        let b = try bench(0.1); defer { b.cleanup() }
        dictate(b, seconds: 8)
        XCTAssertTrue(b.sink.inserted.isEmpty); XCTAssertEqual(try b.history.count(), 0)
        XCTAssertEqual(b.recordingDirs.count, 0, "un silencio no deja audio suelto")
        XCTAssertEqual(b.controller.recoverOrphanAudio(), 0)
    }
    func testRealSpeechThatCameOutEmptyCanBeRetried() throws {
        let b = try bench(2.5); defer { b.cleanup() }
        dictate(b, seconds: 8)
        XCTAssertTrue(b.sink.inserted.isEmpty)
        let row = try XCTUnwrap(try b.history.page(limit: 1).rows.first); XCTAssertTrue(row.awaitsTranscription); XCTAssertEqual(b.recordingDirs.count, 1)
    }
}
