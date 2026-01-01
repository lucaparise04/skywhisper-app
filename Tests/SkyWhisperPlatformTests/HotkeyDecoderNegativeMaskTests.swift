import XCTest
import SkyWhisperCore
@testable import SkyWhisperPlatform

/// Una máscara de dispositivo negativa que llegue al decodificador (por cualquier camino) no tumba la app.
final class HotkeyDecoderNegativeMaskTests: XCTestCase {
    func testUnaMascaraNegativaNoTumbaElDecodificadorNiCoincideConNada() {
        var d = HotkeyDecoder(hotkey: HotkeySetting(keyCode: 61, deviceMask: -1))
        XCTAssertNil(d.flagsChanged(keyCode: 61, rawFlags: 0x80000 | 0x40, at: 1))
        XCTAssertFalse(d.isDown)
    }
    func testControlUnaMascaraNormalSigueFuncionando() {
        var d = HotkeyDecoder(hotkey: HotkeySetting(keyCode: 61, deviceMask: 0x40))
        XCTAssertEqual(d.flagsChanged(keyCode: 61, rawFlags: 0x80000 | 0x40, at: 1), .modifierDown(at: 1, othersHeld: false))
    }
}
