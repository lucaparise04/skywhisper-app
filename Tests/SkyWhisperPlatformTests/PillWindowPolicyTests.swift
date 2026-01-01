import XCTest
import AppKit
@testable import SkyWhisperPlatform

/// La configuración de la ventana de la píldora (comportamiento y nivel) está fijada. Sin pantalla: el panel no se muestra.
final class PillWindowPolicyTests: XCTestCase {
    /// La política viva está escrita aquí a propósito: cambiarla exige cambiar esta prueba (y medir con `scripts/e2e/pildora-ventana.sh`).
    /// La elegida por la medida en pantalla es la de antes SIN `.stationary` (con él, tras cambiar de escritorio la ventana quedaba en el anterior).
    func testCurrentPolicyIsTheOneMeasured() {
        XCTAssertEqual(PillWindowPolicy.current.level, .popUpMenu)
        XCTAssertEqual(PillWindowPolicy.current.behavior, [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle])
        XCTAssertFalse(PillWindowPolicy.current.behavior.contains(.stationary))
        XCTAssertEqual(PillWindowPolicy.current, .chosen)
        XCTAssertNotEqual(PillWindowPolicy.current, .before)
    }

    /// El comportamiento de antes (control negativo de la medida) sigue siendo el de `50c8181`.
    func testBeforeKeepsStationaryAsControl() {
        XCTAssertEqual(PillWindowPolicy.before.behavior, [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle])
        XCTAssertEqual(PillWindowPolicy.experiment("hoy"), .before)
    }

    func testExperimentsAreDifferentFromBeforeAndUnknownNameFallsBack() {
        for v in ["mover", "mover-nueva", "mover-estado", "sinfija-nueva", "hoy-nueva", "mc-control"] { XCTAssertNotEqual(PillWindowPolicy.experiment(v), .before, v) }
        XCTAssertEqual(PillWindowPolicy.experiment("no-existe"), .before)
        XCTAssertEqual(PillWindowPolicy.experiment("sinfija"), .chosen)
    }

    func testPolicyAppliesToPanelWithoutShowingIt() {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        PillWindowPolicy.current.apply(to: panel)
        XCTAssertEqual(panel.level, PillWindowPolicy.current.level)
        XCTAssertEqual(panel.collectionBehavior, PillWindowPolicy.current.behavior)
        XCTAssertFalse(panel.isVisible)
    }
}
