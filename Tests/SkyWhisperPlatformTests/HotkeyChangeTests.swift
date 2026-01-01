import XCTest
import SkyWhisperCore
@testable import SkyWhisperPlatform

/// 4.7: cambiar la tecla vale al momento (la nueva funciona, la vieja no), con una tecla modificadora, fn o una tecla de función.
final class HotkeyChangeTests: XCTestCase {
    private let optDown: UInt64 = 0x80000 | 0x40, cmdDown: UInt64 = 0x100000 | 0x10

    func testNewKeyWorksAndOldKeyStopsWithoutRestarting() {
        var d = HotkeyDecoder(hotkey: HotkeySetting())                                    // ⌥ derecho
        XCTAssertEqual(d.flagsChanged(keyCode: 61, rawFlags: optDown, at: 1), .modifierDown(at: 1, othersHeld: false))
        XCTAssertEqual(d.flagsChanged(keyCode: 61, rawFlags: 0, at: 1.2), .modifierUp(at: 1.2))
        d.hotkey = .rightCommand                                                          // el cambio de Ajustes
        XCTAssertNil(d.flagsChanged(keyCode: 61, rawFlags: optDown, at: 2), "la vieja ya no cuenta")
        XCTAssertNil(d.flagsChanged(keyCode: 61, rawFlags: 0, at: 2.1))
        XCTAssertEqual(d.flagsChanged(keyCode: 54, rawFlags: cmdDown, at: 3), .modifierDown(at: 3, othersHeld: false), "la nueva funciona")
        XCTAssertEqual(d.flagsChanged(keyCode: 54, rawFlags: 0, at: 3.2), .modifierUp(at: 3.2))
    }

    func testChangingTheKeyWhileItWasHeldLeavesNothingStuck() {
        var d = HotkeyDecoder(hotkey: HotkeySetting())
        _ = d.flagsChanged(keyCode: 61, rawFlags: optDown, at: 1)
        XCTAssertTrue(d.isDown)
        d.hotkey = HotkeySetting(keyCode: 96, deviceMask: 0)
        XCTAssertFalse(d.isDown)
    }

    func testFunctionKeyDownUpAutorepeatAndOthers() {
        var d = HotkeyDecoder(hotkey: HotkeySetting(keyCode: 96, deviceMask: 0))          // F5
        XCTAssertNil(d.keyUp(keyCode: 96, at: 0.5), "sin bajada no hay subida")
        XCTAssertEqual(d.keyDown(keyCode: 96, autorepeat: false, at: 1, rawFlags: 0x800000), .modifierDown(at: 1, othersHeld: false), "el bit fn de una F no cuenta como otra tecla")
        XCTAssertNil(d.keyDown(keyCode: 96, autorepeat: true, at: 1.1), "repetición")
        XCTAssertEqual(d.keyDown(keyCode: 0, autorepeat: false, at: 1.2), .otherKeyDown(at: 1.2), "otra tecla durante la pulsación")
        XCTAssertNil(d.keyUp(keyCode: 0, at: 1.3))
        XCTAssertEqual(d.keyUp(keyCode: 96, at: 1.4), .modifierUp(at: 1.4))
        XCTAssertEqual(d.flagsChanged(keyCode: 54, rawFlags: cmdDown, at: 2), nil, "un modificador suelto no es la tecla")
        // con ⌘ pulsado la F5 es un atajo, no un dictado
        XCTAssertEqual(d.keyDown(keyCode: 96, autorepeat: false, at: 3, rawFlags: cmdDown), .modifierDown(at: 3, othersHeld: true))
    }

    func testFunctionKeyThroughTheGestureStartsAndStopsACapture() {
        var d = HotkeyDecoder(hotkey: HotkeySetting(keyCode: 105, deviceMask: 0))         // F13
        let g = KeyGesture()
        var cmds: [KeyCommand] = []
        if let e = d.keyDown(keyCode: 105, autorepeat: false, at: 10) { cmds += g.handle(e) }
        if let e = d.keyUp(keyCode: 105, at: 11) { cmds += g.handle(e) }
        XCTAssertEqual(cmds, [.startCapture, .stopAndTranscribe])
    }

    func testFnAsHotkeyIsNotCountedAsAnotherModifierHeld() {
        var d = HotkeyDecoder(hotkey: HotkeySetting(keyCode: 63, deviceMask: 0x800000))
        XCTAssertEqual(d.flagsChanged(keyCode: 63, rawFlags: 0x800000, at: 1), .modifierDown(at: 1, othersHeld: false))
        XCTAssertEqual(d.flagsChanged(keyCode: 63, rawFlags: 0, at: 1.3), .modifierUp(at: 1.3))
        // y con ⌘ izquierdo pulsado sí hay otro modificador
        XCTAssertEqual(d.flagsChanged(keyCode: 63, rawFlags: 0x800000 | 0x8, at: 2), .modifierDown(at: 2, othersHeld: true))
    }

    /// Los demás modificadores de un lado también valen como tecla de dictar.
    func testEveryOfferedModifierWorksAsTheHotkey() {
        for (code, m) in HotkeyKeys.modifiers {
            var d = HotkeyDecoder(hotkey: HotkeySetting(keyCode: code, deviceMask: m.mask))
            XCTAssertEqual(d.flagsChanged(keyCode: code, rawFlags: UInt64(m.mask), at: 1), .modifierDown(at: 1, othersHeld: false), m.name)
            XCTAssertEqual(d.flagsChanged(keyCode: code, rawFlags: 0, at: 2), .modifierUp(at: 2), m.name)
        }
    }
}
