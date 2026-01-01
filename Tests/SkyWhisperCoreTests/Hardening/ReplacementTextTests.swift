import XCTest
@testable import SkyWhisperCore

/// Las pruebas de `RedAttacksSecondTests` que cubren lo mismo están en esta carpeta; estas añaden lo que ellas no pillan (el resto del texto cuando SÍ hay un reemplazo).
final class ReplacementTextTests: XCTestCase {
    private func R(_ o: String, _ w: String) -> Replacement { Replacement(original: o, with: w) }
    private func access() throws -> SettingsAccess {
        SettingsAccess(controller: SettingsController(url: try makeTempDir("tmp").appendingPathComponent("settings.json")))
    }

    /// Con un reemplazo que casa, el resto del texto (comillas y apóstrofos) queda como llegó.
    func testT1_UnReemplazoQueCasaNoReescribeElResto() {
        let t = "Dijo ‘hola’ y l’amico pagó 5′ por uno."
        XCTAssertEqual(ReplacementApplier.apply(t, replacements: [R("uno", "1")]), "Dijo ‘hola’ y l’amico pagó 5′ por 1.")
    }
    /// El reemplazo casa con cualquier forma del apóstrofo, y lo que no es del reemplazo no cambia.
    func testT1_ElReemplazoCasaConCualquierApostrofoSinTocarOtros() {
        XCTAssertEqual(ReplacementApplier.apply("dell’anno e l'altro e l’uno", replacements: [R("dell'anno", "ANNO")]), "ANNO e l'altro e l’uno")
    }
    /// Sin coincidencias el texto sale tal cual llegó, también con la ñ descompuesta (la forma compuesta solo sirve para casar).
    func testT1_SinCoincidenciasDevuelveElTextoOriginalTambienEnNFD() {
        let t = "el an\u{0303}o pasado"
        XCTAssertEqual(ReplacementApplier.apply(t, replacements: [R("zzz", "y")]).unicodeScalars.map(\.value), t.unicodeScalars.map(\.value))
    }

    /// D3b: tras un «Deshacer» rechazado lo rechazado se conserva (abajo) y sigue sin duplicar.
    func testD3b_ElRechazadoSeConservaYNoCrece() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addReplacement(original: "dos", with: "2"))
        m.deleteReplacement(id: m.replacements[0].id)
        XCTAssertNil(m.addReplacement(original: "Dos", with: "II"))
        for _ in 0..<5 { XCTAssertNotNil(m.undo()) }
        XCTAssertTrue(m.canUndo, "lo rechazado se conserva")
        XCTAssertEqual(m.replacements.count, 1)
    }
}
