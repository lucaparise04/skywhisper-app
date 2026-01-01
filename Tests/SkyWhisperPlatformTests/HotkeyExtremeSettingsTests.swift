import XCTest
import SkyWhisperCore
@testable import SkyWhisperPlatform

/// Una tecla de dictado leída de `settings.json` a mano con números absurdos. Las que matan el proceso solo con `SW_CRASH_EXTREME=1`.
final class HotkeyExtremeSettingsTests: XCTestCase {
    private func hotkey(_ body: String) -> HotkeySetting { SettingsStore.parse(Data(#"{"version":1,"hotkey":\#(body)}"#.utf8)).settings.hotkey }

    func test_40_ControlTeclaNormalFunciona() {
        var d = HotkeyDecoder(hotkey: hotkey(#"{"keyCode":61,"deviceMask":64}"#))
        XCTAssertEqual(d.flagsChanged(keyCode: 61, rawFlags: 0x80000 | 0x40, at: 1), .modifierDown(at: 1, othersHeld: false))
    }
    func test_41_ControlKeyCodeNegativoNoMataNada() {
        var d = HotkeyDecoder(hotkey: hotkey(#"{"keyCode":-7,"deviceMask":64}"#))
        XCTAssertNil(d.flagsChanged(keyCode: 61, rawFlags: 0x40, at: 1))                    // simplemente nunca coincide
    }
    /// `UInt64(hotkey.deviceMask)` con un máscara negativa: «Fatal error: Negative value is not representable» en la primera pulsación de la tecla.
    func test_42_DeviceMaskNegativo_MataLaAppAlPulsarLaTecla() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SW_CRASH_EXTREME"] == "1", "mata el proceso: solo con SW_CRASH_EXTREME=1")
        var d = HotkeyDecoder(hotkey: hotkey(#"{"keyCode":61,"deviceMask":-1}"#))
        _ = d.flagsChanged(keyCode: 61, rawFlags: 0x80000 | 0x40, at: 1)
    }
}
