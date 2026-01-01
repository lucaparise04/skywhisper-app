import XCTest
@testable import SkyWhisperCore

final class RuleCleanerTests: XCTestCase {
    private let cleaner = RuleCleaner()

    func testFixesDoubleSpaceBeforeSignAndMissingSpaceAfterComma() {
        // Control del instrumento: si RuleCleaner no cambiara nada, esta prueba falla.
        let input = "hola  mundo ,esto  es una prueba ;sí ? claro"
        let out = cleaner.clean(input)
        XCTAssertNotEqual(out, input)
        XCTAssertEqual(out, "hola mundo, esto es una prueba; sí? claro")
    }

    func testNeverAddsOrDropsWordsAndKeepsOrder() {
        let inputs = ["  Mañana  vamos a ver el piso 3,5 en scalasai.com ,¿vienes ?", "uno,dos;tres!cuatro?cinco", "( hola ) « qué » ¡ya !",
                      "línea uno \n  línea dos  ", "10:30 y 3.5% de https://x.io/a", "ya  está  ", "  "]
        for i in inputs {
            XCTAssertEqual(WordMatch.normalize(cleaner.clean(i)), WordMatch.normalize(i), "cambió las palabras de: \(i.count) caracteres")
        }
    }

    func testDoesNotCapitalizeByDefaultAndDoesWhenAsked() {
        XCTAssertEqual(cleaner.clean("hola mundo"), "hola mundo")                       // desactivada por omisión
        XCTAssertEqual(RuleCleaner(capitalizeFirst: true).clean("hola mundo"), "Hola mundo")
        XCTAssertEqual(RuleCleaner(capitalizeFirst: true).clean("¿qué tal?"), "¿Qué tal?")
    }

    func testLeavesUrlsDecimalsAndTimesAlone() {
        for t in ["scalasai.com", "3.5", "10:30", "https://example.org/a?b=1", "3,5"] { XCTAssertEqual(cleaner.clean(t), t) }
    }

    func testIsIdempotentAndHandlesEmpty() {
        let once = cleaner.clean("a  ,b ;c")
        XCTAssertEqual(cleaner.clean(once), once)
        XCTAssertEqual(cleaner.clean(""), "")
        XCTAssertEqual(cleaner.clean("   \n  "), "")
    }

    func testKeepsAccentsAndUnicodeIntact() {
        XCTAssertEqual(cleaner.clean("canción  del  añillo ,ñandú"), "canción del añillo, ñandú")
    }
}
