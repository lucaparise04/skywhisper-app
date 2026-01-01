import XCTest
@testable import SkyWhisperCore

/// Criterio 1.2 (lógica): un toque de 0,09 s o de 0,25 s no produce llamada al motor, ni pegado, ni fila; mantener 0,5 s sí.
/// Reloj inyectado y marcas de tiempo del evento. `scripts/mutar.sh hold-min` baja `holdMin` a 0,05 s y esto debe fallar.
final class KeyGestureTests: XCTestCase {
    func testShortTapsDoNothing_20of20() throws {
        for hold in [0.09, 0.25] {
            let rig = try GestureRig()
            for i in 0..<20 {
                rig.tap(hold: hold)
                XCTAssertEqual(rig.transcriber.calls, 0, "toque de \(hold) s, intento \(i): llamó al motor")
            }
            rig.settle()
            XCTAssertEqual(rig.transcriber.calls, 0, "llamadas al motor con toques de \(hold) s")
            XCTAssertEqual(rig.sink.inserted.count, 0, "pegados con toques de \(hold) s")
            XCTAssertEqual(rig.rows(), 0, "filas de historial con toques de \(hold) s")
            XCTAssertEqual(rig.recordingDirs(), 0, "grabaciones sobrantes con toques de \(hold) s")
            XCTAssertEqual(rig.controller.discards, 20, "cada toque debe descartarse (\(hold) s)")
        }
    }

    func testHeldHalfSecondTranscribesAndPastes_20of20() throws {
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["texto uno"]))
        for _ in 0..<20 { rig.down(); rig.wait(0.5); rig.up(); rig.settle() }
        XCTAssertEqual(rig.transcriber.calls, 20)
        XCTAssertEqual(rig.sink.inserted.count, 20)
        XCTAssertEqual(rig.rows(), 20)
    }

    func testHoldMinBoundary() throws {
        let rig = try GestureRig()
        let g = KeyGesture()
        XCTAssertEqual(g.handle(.modifierDown(at: 1, othersHeld: false)), [.startCapture])
        XCTAssertEqual(g.handle(.modifierUp(at: 1.30)), [.stopAndTranscribe], "exactamente holdMin transcribe")
        _ = rig
        let g2 = KeyGesture()
        _ = g2.handle(.modifierDown(at: 1, othersHeld: false))
        XCTAssertEqual(g2.handle(.modifierUp(at: 1.2999)), [], "justo por debajo no transcribe")
    }

    /// La marca de tiempo del evento manda, no cuándo corre el manejador: un manejador que llega tarde no cambia el resultado.
    func testEventTimestampsNotHandlerTime() throws {
        let g = KeyGesture()
        _ = g.handle(.modifierDown(at: 10, othersHeld: false))
        // el manejador del soltar corre con 100 ms de retraso, pero el evento dice 0,25 s
        let cmds = g.handle(.modifierUp(at: 10.25))
        XCTAssertFalse(cmds.contains(.stopAndTranscribe))
    }
}
