import XCTest
@testable import SkyWhisperCore

/// Criterio 1.3: doble toque → manos libres; otro toque lo termina; Esc o triple toque cancelan sin pegar;
/// otra tecla durante la pulsación descarta (⌥+letra). Cada gesto 20 de 20. `scripts/mutar.sh ventana-doble` debe romper esto.
final class GestureTests: XCTestCase {
    func testDoubleTapLocksThenTapEndsAndPastes_20of20() throws {
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["manos libres"]))
        for i in 0..<20 {
            rig.down(); rig.wait(0.10); rig.up(); rig.wait(0.15)         // primer toque
            rig.down(); rig.wait(0.10); rig.up()                           // segundo, dentro de 0,5 s: locked
            XCTAssertEqual(rig.driver.gesture.state, .locked(since: rig.t - 0.10), "intento \(i)")
            XCTAssertTrue(rig.controller.isCapturing)
            rig.wait(1.0)                                                  // pasa la ventana del triple toque
            rig.down(); rig.up()                                           // otro toque: termina y transcribe
            rig.settle()
            XCTAssertEqual(rig.driver.gesture.state, .idle)
        }
        XCTAssertEqual(rig.sink.inserted.count, 20)
        XCTAssertEqual(rig.rows(), 20)
    }

    func testTripleTapCancelsWithoutPasting_20of20() throws {
        let rig = try GestureRig()
        for _ in 0..<20 {
            rig.down(); rig.wait(0.08); rig.up(); rig.wait(0.12)
            rig.down(); rig.wait(0.08); rig.up(); rig.wait(0.12)           // locked
            rig.down(); rig.wait(0.08); rig.up(); rig.wait(0.2)            // tercer toque dentro de 0,5 s: cancela
            XCTAssertFalse(rig.controller.isCapturing)
        }
        rig.settle()
        XCTAssertEqual(rig.transcriber.calls, 0); XCTAssertEqual(rig.sink.inserted.count, 0); XCTAssertEqual(rig.rows(), 0)
    }

    func testEscCancelsInEveryCapturingState_20of20() throws {
        let rig = try GestureRig()
        for _ in 0..<20 {
            rig.down(); rig.wait(0.6); rig.esc()                            // manteniendo
            XCTAssertFalse(rig.controller.isCapturing)
            rig.up()
            rig.down(); rig.wait(0.1); rig.up(); rig.wait(0.1); rig.esc()   // tapPending
            XCTAssertFalse(rig.controller.isCapturing)
            rig.down(); rig.wait(0.1); rig.up(); rig.wait(0.1); rig.down(); rig.up(); rig.wait(1); rig.esc()   // locked
            XCTAssertFalse(rig.controller.isCapturing)
        }
        rig.settle()
        XCTAssertEqual(rig.transcriber.calls, 0); XCTAssertEqual(rig.sink.inserted.count, 0); XCTAssertEqual(rig.rows(), 0)
        XCTAssertEqual(rig.recordingDirs(), 0)
    }

    func testEscInIdleIsIgnored() throws {
        let g = KeyGesture()
        XCTAssertEqual(g.handle(.escDown(at: 1)), [])
    }

    func testOtherKeyDuringPressDiscards_20of20() throws {
        let rig = try GestureRig()
        for _ in 0..<20 {
            rig.down(); rig.wait(0.1); rig.other(); rig.wait(0.5); rig.up()   // ⌥ + letra (⌥2 = @)
            XCTAssertFalse(rig.controller.isCapturing)
        }
        rig.settle()
        XCTAssertEqual(rig.transcriber.calls, 0); XCTAssertEqual(rig.sink.inserted.count, 0)
    }

    func testOtherModifierAlreadyHeldDoesNotStart() throws {
        let g = KeyGesture()
        XCTAssertEqual(g.handle(.modifierDown(at: 1, othersHeld: true)), [], "⌘ + ⌥ derecho no arranca")
        XCTAssertEqual(g.state, .idle)
    }

    /// Control −: un solo toque no activa el manos libres (0 de 20).
    func testSingleTapNeverLocks_0of20() throws {
        let rig = try GestureRig()
        for _ in 0..<20 {
            rig.tap(hold: 0.1)
            if case .locked = rig.driver.gesture.state { XCTFail("un solo toque activó el manos libres") }
            XCTAssertFalse(rig.controller.isCapturing)
        }
    }

    func testSecondTapAfterWindowDoesNotLock() throws {
        let rig = try GestureRig()
        rig.down(); rig.wait(0.1); rig.up(); rig.wait(0.7); rig.tick()
        rig.down(); rig.wait(0.1); rig.up()
        if case .locked = rig.driver.gesture.state { XCTFail("el segundo toque fuera de la ventana no debe bloquear") }
    }

    func testWindowBoundaryExact() {
        let g = KeyGesture()
        _ = g.handle(.modifierDown(at: 1, othersHeld: false))
        _ = g.handle(.modifierUp(at: 1.1))
        XCTAssertEqual(g.handle(.modifierDown(at: 1.5, othersHeld: false)), [.lock], "dentro de 0,5 s desde la primera pulsación")
        let h = KeyGesture()
        _ = h.handle(.modifierDown(at: 1, othersHeld: false)); _ = h.handle(.modifierUp(at: 1.1))
        XCTAssertEqual(h.handle(.modifierDown(at: 1.6, othersHeld: false)), [.discard(.tapTooShort), .startCapture])
    }

    func testCapturingCallbackForActiveEscTap() throws {
        let rig = try GestureRig()
        var changes: [Bool] = []
        rig.driver.onCapturingChanged = { changes.append($0) }
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        XCTAssertEqual(changes, [true, false])
    }
}
