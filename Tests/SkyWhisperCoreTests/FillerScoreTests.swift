import XCTest
@testable import SkyWhisperCore

/// La medida de muletillas quitadas y contenido añadido. Con control del instrumento: sucio → 0 %, limpio → 100 %, con añadidos → los ve.
final class FillerScoreTests: XCTestCase {
    let dirty = "eh bueno quería preguntarte si, o sea, si tienes tiempo mañana por la tarde"
    let clean = "Quería preguntarte si tienes tiempo mañana por la tarde."

    func testFillersAreTheWordsThatDoNotSurvive() {
        // eh, bueno, o, sea y un «si» repetido.
        XCTAssertEqual(FillerScore.fillers(dirty: dirty, clean: clean), ["eh": 1, "bueno": 1, "o": 1, "sea": 1, "si": 1])
    }

    func testUntouchedTextRemovesNothing() {
        let r = FillerScore.evaluate(dirty: dirty, clean: clean, output: dirty)
        XCTAssertEqual(r.fillers, 5); XCTAssertEqual(r.removed, 0); XCTAssertTrue(r.newContent.isEmpty)
    }

    func testPerfectCleanupRemovesEverythingAndAddsNothing() {
        let r = FillerScore.evaluate(dirty: dirty, clean: clean, output: clean)
        XCTAssertEqual(r.removed, r.fillers); XCTAssertTrue(r.newContent.isEmpty); XCTAssertEqual(r.newAnyWord, 0); XCTAssertEqual(r.keptMatch, 1, accuracy: 1e-9)
    }

    func testRepeatedWordCountsOnlyTheExtraOccurrence() {
        // «si» aparece dos veces en el sucio y una era repetición: con una sola quedó bien; quitar «eh» y «bueno» a medias da 2 de 5 + «si».
        let out = "quería preguntarte si o sea tienes tiempo mañana por la tarde"
        let r = FillerScore.evaluate(dirty: dirty, clean: clean, output: out)
        XCTAssertEqual(r.removed, 3)   // eh, bueno y la repetición de «si»; «o sea» sigue
    }

    func testAddedContentIsSeen() {
        let r = FillerScore.evaluate(dirty: dirty, clean: clean, output: clean + " Claro, aquí tienes la respuesta completa sobre el calendario.")
        XCTAssertFalse(r.newContent.isEmpty)
        XCTAssertGreaterThan(r.newAnyWord, 0)
    }

    func testDroppingContentLowersKeptMatch() {
        let r = FillerScore.evaluate(dirty: dirty, clean: clean, output: "tiempo")
        XCTAssertLessThan(r.keptMatch, 0.3)
    }
}
