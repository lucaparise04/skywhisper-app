import XCTest
@testable import SkyWhisperCore

final class InstanceKindTests: XCTestCase {
    func testTheAppOpenedWithoutArgumentsIsNotATestInstance() {
        XCTAssertFalse(InstanceKind.isTest(arguments: ["/ruta/SkyWhisper"], environment: ["HOME": "/x"]))
    }
    func testQuietFlagOrOwnDataFolderMakeATestInstance() {
        XCTAssertTrue(InstanceKind.isTest(arguments: ["/ruta/SkyWhisper", "--sin-ventana"], environment: [:]))
        XCTAssertTrue(InstanceKind.isTest(arguments: ["/ruta/SkyWhisper"], environment: ["SW_DATOS": "/tmp/x"]))
    }
}
