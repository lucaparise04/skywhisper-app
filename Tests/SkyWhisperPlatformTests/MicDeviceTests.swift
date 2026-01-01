import XCTest
import SkyWhisperCore
@testable import SkyWhisperPlatform

/// El micrófono. Sin dispositivo no se toca el motor de audio (bloquea el hilo, medido en una Mac mini) y se dice al momento.
/// Ninguna de estas pruebas abre el micrófono ni pide permiso: la sonda de dispositivo está inyectada en «no hay».
final class MicDeviceTests: XCTestCase {
    func testWithoutADeviceStartFailsAtOnceWithAPlainMessage() {
        let m = MicAudioSource(hasInputDevice: { false })
        let t0 = Date()
        XCTAssertThrowsError(try m.start()) { e in
            XCTAssertEqual(e as? MicError, .noInputDevice)
            XCTAssertEqual((e as? UserFacingError)?.userMessage, "No hay micrófono conectado")
        }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 0.5)
        XCTAssertEqual(m.inputTouches, 0, "no se tocó engine.inputNode")
    }

    func testStopWithoutADeviceDoesNotTouchTheInputNode() {
        let m = MicAudioSource(hasInputDevice: { false })
        let t0 = Date(); m.stop()
        XCTAssertLessThan(Date().timeIntervalSince(t0), 2)
        XCTAssertEqual(m.inputTouches, 0, "tocar inputNode sin micrófono bloquea el hilo (y con él la cola de la tecla)")
        XCTAssertNil(m.nextChunk(), "tras parar no queda nadie esperando audio")
    }

    func testAFailedRebuildDuringRecordingEndsTheCaptureAndSaysSo() {
        let m = MicAudioSource(hasInputDevice: { false })
        var said: [String] = []
        m.onFailure = { said.append($0) }
        m.rebuildForTesting(running: true)
        XCTAssertEqual(said, ["Se perdió el micrófono: se usará lo grabado"])
        XCTAssertNil(m.nextChunk(), "la captura acaba (no se queda colgada esperando audio que no llegará)")
    }

    func testARebuildWhileIdleDoesNotReportAFailure() {
        let m = MicAudioSource(hasInputDevice: { false })
        var said = 0; m.onFailure = { _ in said += 1 }
        m.rebuildForTesting(running: false)
        XCTAssertEqual(said, 0)
    }
}
