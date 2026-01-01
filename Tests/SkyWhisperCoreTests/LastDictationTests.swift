import XCTest
@testable import SkyWhisperCore

final class LastDictationTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testPastedDictationReportsTimeDurationAndPasted() {
        var tr = LastDictationTracker()
        XCTAssertNil(tr.observe(.listening(handsFree: false), at: t0))
        XCTAssertNil(tr.observe(.processing, at: t0 + 3.5))
        let d = tr.observe(.pasted, at: t0 + 4.4)
        XCTAssertEqual(d?.recordingSeconds ?? -1, 3.5, accuracy: 0.001)
        XCTAssertEqual(d?.finishedAt, t0 + 4.4)
        XCTAssertEqual(d?.wasPasted, true)
        XCTAssertEqual(tr.last, d)
    }

    func testNotPastedOutcomesAreNotReportedAsPasted() {
        for (s, r): (DictationState, LastDictation.Result) in [(.noSpeech, .noSpeech), (.secureInput, .secureInput), (.error("x"), .failed)] {
            var tr = LastDictationTracker()
            tr.observe(.listening(handsFree: false), at: t0); tr.observe(.processing, at: t0 + 1)
            let d = tr.observe(s, at: t0 + 2)
            XCTAssertEqual(d?.result, r); XCTAssertEqual(d?.wasPasted, false, "\(s) no es «pegado»")
        }
        var tr = LastDictationTracker(); tr.observe(.processing, at: t0)
        XCTAssertEqual(tr.observe(.clipboardChanged, at: t0 + 1)?.wasPasted, true, "pegado aunque el portapapeles cambió")
    }

    func testHandsFreeKeepsTheFirstListeningTimeAndSecondDictationStartsClean() {
        var tr = LastDictationTracker()
        tr.observe(.listening(handsFree: false), at: t0); tr.observe(.listening(handsFree: true), at: t0 + 1)
        tr.observe(.processing, at: t0 + 6); XCTAssertEqual(tr.observe(.pasted, at: t0 + 7)?.recordingSeconds ?? -1, 6, accuracy: 0.001)
        XCTAssertNil(tr.observe(.noSpeech, at: t0 + 20)?.recordingSeconds, "sin grabación previa no se inventa una duración")
    }
}
