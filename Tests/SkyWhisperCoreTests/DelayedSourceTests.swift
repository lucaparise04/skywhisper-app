import XCTest
@testable import SkyWhisperCore

final class DelayedSourceTests: XCTestCase {
    func testStartIsDelayed() throws {
        let s = DelayedAudioSource(FakeAudioSource(), delayMs: 300)
        let t0 = ProcessInfo.processInfo.systemUptime
        try s.start()
        XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - t0, 0.29)
        s.stop()
    }
}
