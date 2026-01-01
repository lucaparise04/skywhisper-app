import XCTest
@testable import SkyWhisperCore

final class QuitPolicyTests: XCTestCase {
    func testAPersonQuittingFromTheDockOrTheMenuIsAskedFirst() {
        XCTAssertEqual(QuitPolicy.decide(QuitPolicy.origin(quitReasonPresent: false, controlChannel: false)), .askFirst,
                       "el «Salir» del Dock cerró la app del usuario sin preguntar (15-dic 20:04)")
    }

    func testSystemShutdownLogoutAndRestartAreNeverBlocked() {
        XCTAssertEqual(QuitPolicy.decide(QuitPolicy.origin(quitReasonPresent: true, controlChannel: false)), .quit)
    }

    func testTheTestChannelAndAConfirmedQuitCloseWithoutAsking() {
        XCTAssertEqual(QuitPolicy.decide(QuitPolicy.origin(quitReasonPresent: false, controlChannel: true)), .quit)
        XCTAssertEqual(QuitPolicy.decide(.confirmed), .quit)
    }

    func testTheChannelWinsOverTheReason() {
        XCTAssertEqual(QuitPolicy.origin(quitReasonPresent: true, controlChannel: true), .controlChannel)
    }
}
