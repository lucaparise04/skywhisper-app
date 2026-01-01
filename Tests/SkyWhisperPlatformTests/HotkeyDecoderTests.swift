import XCTest
import SkyWhisperCore
@testable import SkyWhisperPlatform

/// Y 1.3 en el nivel de la tecla: con la tecla de prueba en ⌥ derecho, el ⌘ derecho NO produce ningún evento (SkyWhisper
/// no lo escucha hasta la fase 7); con la tecla puesta a ⌘ derecho en un ajuste de prueba, sí (la prueba sabe fallar).
final class HotkeyDecoderTests: XCTestCase {
    private let alt: UInt64 = 0x80000, cmd: UInt64 = 0x100000

    func testRightCommandNeverStartsACapture_20of20() {
        var d = HotkeyDecoder(hotkey: HotkeySetting())            // ⌥ derecho: keyCode 61, 0x40
        let g = KeyGesture()
        for i in 0..<20 {
            let t = Double(i)
            var cmds: [KeyCommand] = []
            if let e = d.flagsChanged(keyCode: 54, rawFlags: cmd | 0x10, at: t) { cmds += g.handle(e) }              // ⌘ derecho abajo
            if let e = d.keyDown(keyCode: 8, autorepeat: false, at: t + 0.05) { cmds += g.handle(e) }                // ⌘C
            if let e = d.flagsChanged(keyCode: 54, rawFlags: 0, at: t + 0.2) { cmds += g.handle(e) }                 // ⌘ derecho arriba
            XCTAssertEqual(cmds, [], "⌘ derecho + C no arranca ninguna grabación (intento \(i))")
        }
    }

    func testRightCommandAsHotkeyDoesProduceEvents() {
        var d = HotkeyDecoder(hotkey: HotkeySetting(keyCode: 54, deviceMask: 0x10))
        XCTAssertEqual(d.flagsChanged(keyCode: 54, rawFlags: cmd | 0x10, at: 1), .modifierDown(at: 1, othersHeld: false))
        XCTAssertEqual(d.flagsChanged(keyCode: 54, rawFlags: 0, at: 1.5), .modifierUp(at: 1.5))
    }

    func testOptionRightDownUpAndOthers() {
        var d = HotkeyDecoder(hotkey: HotkeySetting())
        XCTAssertEqual(d.flagsChanged(keyCode: 61, rawFlags: alt | 0x40, at: 1), .modifierDown(at: 1, othersHeld: false))
        XCTAssertNil(d.flagsChanged(keyCode: 61, rawFlags: alt | 0x40, at: 1.01), "repetición del mismo estado")
        XCTAssertEqual(d.keyDown(keyCode: 19, autorepeat: false, at: 1.1), .otherKeyDown(at: 1.1))          // ⌥ + 2
        XCTAssertNil(d.keyDown(keyCode: 19, autorepeat: true, at: 1.2))
        XCTAssertNil(d.keyDown(keyCode: 53, autorepeat: false, at: 1.3), "Esc lo recoge el tap activo")
        XCTAssertEqual(d.flagsChanged(keyCode: 54, rawFlags: alt | 0x40 | cmd | 0x10, at: 1.4), .otherKeyDown(at: 1.4), "otro modificador durante la pulsación")
        XCTAssertEqual(d.flagsChanged(keyCode: 61, rawFlags: 0, at: 1.5), .modifierUp(at: 1.5))
    }

    /// Un clic con ⌥ derecho pulsado descarta la grabación (⌥+clic no debe dictar); sin la tecla pulsada, el clic no hace nada.
    func testClickWhileHotkeyDownDiscardsTheRecording_20of20() {
        for i in 0..<20 {
            var d = HotkeyDecoder(hotkey: HotkeySetting()); let g = KeyGesture(); let t = Double(i)
            XCTAssertNil(d.mouseDown(at: t), "sin la tecla pulsada el clic no es un evento")
            var cmds = g.handle(d.flagsChanged(keyCode: 61, rawFlags: alt | 0x40, at: t + 1)!)
            cmds += g.handle(d.mouseDown(at: t + 1.1)!)
            XCTAssertEqual(cmds, [.startCapture, .discard(.otherKey)], "intento \(i)")
        }
    }

    func testOtherModifierHeldBeforePress() {
        var d = HotkeyDecoder(hotkey: HotkeySetting())
        XCTAssertEqual(d.flagsChanged(keyCode: 61, rawFlags: alt | 0x40 | cmd | 0x8, at: 1), .modifierDown(at: 1, othersHeld: true), "⌘ izquierdo ya pulsado")
        var e = HotkeyDecoder(hotkey: HotkeySetting())
        XCTAssertEqual(e.flagsChanged(keyCode: 61, rawFlags: alt | 0x40 | 0x20, at: 1), .modifierDown(at: 1, othersHeld: true), "⌥ izquierdo también cuenta")
    }

    func testLeftOptionIsNotTheHotkey() {
        var d = HotkeyDecoder(hotkey: HotkeySetting())
        XCTAssertNil(d.flagsChanged(keyCode: 58, rawFlags: alt | 0x20, at: 1))
    }
}
