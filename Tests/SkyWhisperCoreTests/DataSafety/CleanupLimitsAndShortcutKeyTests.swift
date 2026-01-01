import XCTest
@testable import SkyWhisperCore

/// Plazos de limpieza dentro de un rango al leer y atajos de voz con la misma clave que el aplicador.
final class CleanupLimitsAndShortcutKeyTests: XCTestCase {
    private func parse(_ c: String) -> SettingsLoad { SettingsStore.parse(Data(#"{"version":1,"cleanup":\#(c)}"#.utf8)) }

    func test_01_ExtremeButValidMillisecondsAreRejectedWithWarning() {
        let r = parse(#"{"maxMs":9e18,"ceilingMs":-9e18,"pasteReserveMs":9e18}"#)
        XCTAssertEqual(r.settings.cleanup, CleanupSetting(), "valores de fábrica")
        for k in ["maxMs", "ceilingMs", "pasteReserveMs"] { XCTAssertTrue(r.issues.contains(.invalidField("cleanup.\(k)")), k) }
        // lo que quedó no desborda al calcular el plazo
        let c = r.settings.cleanup
        XCTAssertEqual(CleanupBudget.ms(maxMs: c.maxMs, ceilingMs: c.ceilingMs, spentMs: 1500, pasteReserveMs: c.pasteReserveMs), 850)
    }

    func test_02_RangeEdgesAndControl() {
        XCTAssertEqual(parse(#"{"ceilingMs":0,"pasteReserveMs":3600000}"#).settings.cleanup.ceilingMs, 0, "0 vale")
        XCTAssertEqual(parse(#"{"pasteReserveMs":3600000}"#).settings.cleanup.pasteReserveMs, 3_600_000, "una hora vale")
        XCTAssertTrue(parse(#"{"pasteReserveMs":3600001}"#).issues.contains(.invalidField("cleanup.pasteReserveMs")))
        XCTAssertTrue(parse(#"{"ceilingMs":-1}"#).issues.contains(.invalidField("cleanup.ceilingMs")))
        let ok = parse(#"{"maxMs":2000,"ceilingMs":4000,"pasteReserveMs":200}"#)
        XCTAssertEqual(ok.settings.cleanup.ceilingMs, 4000); XCTAssertTrue(ok.issues.isEmpty, "control +: valores normales sin aviso")
    }

    func test_03_DictionaryKeepsAnioAndAnoAsTwoEntries() throws {
        // El controlador deja junto al archivo su cerrojo y la copia «bueno»: van en una carpeta propia que se borra entera.
        let dir = try makeTempDir("tmp")
        let url = dir.appendingPathComponent("limits.json")
        let m = VoiceShortcutsModel(settings: SettingsAccess(controller: SettingsController(url: url)))
        XCTAssertNil(m.add(trigger: "mi año", expansion: "A")); XCTAssertNil(m.add(trigger: "mi ano", expansion: "B"))
        XCTAssertEqual(m.count, 2)
        XCTAssertEqual(m.add(trigger: "Mi Año", expansion: "C"), .duplicate("Mi Año"), "control −: mayúsculas y acentos sí repiten")
        XCTAssertEqual(m.add(trigger: "mí ano", expansion: "D"), .duplicate("mí ano"), "control −: otro acento sí repite")
        // «ano» y «año» se aplican cada uno a lo suyo
        XCTAssertEqual(VoiceShortcutApplier.apply("mi año y mi ano", shortcuts: m.shortcuts).text, "A y B")
    }
}
