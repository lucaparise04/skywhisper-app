import XCTest
@testable import SkyWhisperCore

/// Arreglos de los límites (limits.*). Datos inventados.
final class SettingsLimitsTests: XCTestCase {
    private func parse(_ section: String) -> SettingsLoad { SettingsStore.parse(Data(#"{"version":1,\#(section)}"#.utf8)) }
    private func access() throws -> SettingsAccess {
        SettingsAccess(controller: SettingsController(url: try makeTempDir("tmp").appendingPathComponent("settings.json")))
    }

    // MARK: S2b · restartWindowSec y limits.*: rango al leer, aviso y valor de fábrica

    func testS2b_VentanaFueraDeRangoAvisaYVuelveAlValorDeFabrica() {
        for v in ["0", "-1", "-9e18", "100000", "1e30"] {
            let r = parse(#""engine":{"restartWindowSec":\#(v)}"#)
            XCTAssertTrue(r.issues.contains(.invalidField("engine.restartWindowSec")), "\(v) debería avisar")
            XCTAssertEqual(r.settings.engine.restartWindowSec, EngineSetting().restartWindowSec, "\(v) → valor de fábrica")
        }
        let ok = parse(#""engine":{"restartWindowSec":120}"#)
        XCTAssertTrue(ok.issues.isEmpty); XCTAssertEqual(ok.settings.engine.restartWindowSec, 120, "control +")
    }

    func testLimits_FueraDeRangoAvisaYVuelveAlValorDeFabrica() {
        let d = LimitsSetting()
        for (k, v) in [("diskDropGB", "1e10"), ("diskDropGB", "0"), ("diskDropGB", "-3"), ("diskWindowSec", "0"), ("diskWindowSec", "1e12"), ("minFreeGiB", "-1"), ("minFreeGiB", "1e30")] {
            let r = parse(#""limits":{"\#(k)":\#(v)}"#)
            XCTAssertTrue(r.issues.contains(.invalidField("limits.\(k)")), "\(k)=\(v) debería avisar")
            XCTAssertEqual(r.settings.limits, d, "\(k)=\(v) → valores de fábrica")
        }
        let ok = parse(#""limits":{"diskDropGB":5,"diskWindowSec":30,"minFreeGiB":0}"#)
        XCTAssertTrue(ok.issues.isEmpty, "control +"); XCTAssertEqual(ok.settings.limits.diskDropGB, 5); XCTAssertEqual(ok.settings.limits.minFreeGiB, 0)
    }

    /// Segunda red: aunque un valor enorme llegara a la configuración del vigilante (sin pasar por la lectura), no mata el proceso.
    func testLimits_DiskWatchdogConfigNoMuereConValoresEnormes() {
        var l = LimitsSetting(); l.diskDropGB = 1e10; l.minFreeGiB = 1e30
        let c = DiskWatchdog.Config(settings: l)
        XCTAssertGreaterThan(c.dropBytes, 0); XCTAssertGreaterThan(c.minFreeBytes, 0)
        l.diskDropGB = .infinity; l.minFreeGiB = -5
        let c2 = DiskWatchdog.Config(settings: l)
        XCTAssertEqual(c2.minFreeBytes, 0)
    }

    // MARK: Deshacer no duplica

    func testD3_DeshacerUnReemplazoCuyaFraseYaSeRepusoNoDuplicaAvisaYConserva() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addReplacement(original: "mi año", with: "A")); m.deleteReplacement(id: m.replacements[0].id)
        XCTAssertNil(m.addReplacement(original: "Mi Año", with: "B"))
        XCTAssertEqual(m.undo(), .duplicate("mi año"))
        XCTAssertEqual(m.replacements.map(\.with), ["B"], "no se duplica")
        XCTAssertEqual(m.undoMessage, DictionaryError.duplicate("mi año").message, "la franja avisa")
        XCTAssertTrue(m.canUndo, "lo borrado se conserva")
        m.deleteReplacement(id: m.replacements[0].id)            // libera la frase: ahora sí se puede devolver lo conservado
        XCTAssertNil(m.undo()); XCTAssertEqual(m.replacements.count, 1)
    }

    func testD3_DeshacerUnaPalabraCuyaFormaYaSeRepusoNoDuplica() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addWord("Ñandú")); m.deleteWord("Ñandú"); XCTAssertNil(m.addWord("ñandú"))
        XCTAssertEqual(m.undo(), .duplicate("Ñandú")); XCTAssertEqual(m.vocabulary, ["ñandú"])
    }

    func testD3_ControlDeshacerNormalDevuelveLaPalabra() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addWord("Ñandú")); m.deleteWord("Ñandú"); XCTAssertNil(m.undo()); XCTAssertEqual(m.vocabulary, ["Ñandú"])
    }

    // MARK: La ñ descompuesta y el apóstrofo tipográfico casan como el dictado

    func testD4_ReemplazoNFDSeAplicaAlTextoNFCYAlRevés() {
        let nfd = "an\u{0303}o", nfc = "a\u{00F1}o"
        XCTAssertEqual(ReplacementApplier.apply("el \(nfc) pasado", replacements: [Replacement(original: nfd, with: "X")]), "el X pasado")
        XCTAssertEqual(ReplacementApplier.apply("el \(nfd) pasado", replacements: [Replacement(original: nfc, with: "X")]), "el X pasado")
        XCTAssertEqual(ReplacementApplier.key(nfd), ReplacementApplier.key(nfc))
        XCTAssertNotEqual(ReplacementApplier.key("ano"), ReplacementApplier.key(nfc), "control −: año y ano siguen siendo distintos")
    }

    func testD5_ApostrofoTipograficoYRectoCasanEnAmbosSentidos() {
        let recto = Replacement(original: "l'indirizzo", with: "X"), curvo = Replacement(original: "l\u{2019}indirizzo", with: "X")
        for r in [recto, curvo] {
            XCTAssertEqual(ReplacementApplier.apply("manda l'indirizzo", replacements: [r]), "manda X")
            XCTAssertEqual(ReplacementApplier.apply("manda l\u{2019}indirizzo", replacements: [r]), "manda X")
        }
        XCTAssertEqual(ReplacementApplier.key("l'a"), ReplacementApplier.key("l\u{2019}a"))
        XCTAssertEqual(ReplacementApplier.apply("manda lindirizzo", replacements: [recto]), "manda lindirizzo", "control −: sin apóstrofo no casa")
    }

    func testD4_ElDiccionarioTomaPorRepetidosLaNFDYElApostrofoCurvo() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addReplacement(original: "año", with: "A")); XCTAssertNotNil(m.addReplacement(original: "an\u{0303}o", with: "B"))
        XCTAssertNil(m.addReplacement(original: "l'a", with: "A")); XCTAssertNotNil(m.addReplacement(original: "l\u{2019}a", with: "B"))
    }
}
