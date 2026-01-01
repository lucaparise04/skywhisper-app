import XCTest
@testable import SkyWhisperCore

final class WordMatchTests: XCTestCase {
    func testIdenticalTextScoresOne() {
        XCTAssertEqual(WordMatch.score(reference: "Hola, mundo. ¿Qué tal?", hypothesis: "hola mundo qué tal"), 1.0, accuracy: 1e-9)
    }

    func testUnrelatedTextScoresUnderTenPercent() {
        // Control del instrumento: contra otro texto, < 10 %.
        let r = WordMatch.score(reference: "mañana reservamos la sala grande para el equipo de ventas",
                                hypothesis: "quarterly revenue exceeded every projection published earlier")
        XCTAssertLessThan(r, 0.10)
    }

    func testKeepsAccentsAndDigits() {
        XCTAssertEqual(WordMatch.normalize("Está en el piso 3, ¡ya!"), ["está", "en", "el", "piso", "3", "ya"])
        XCTAssertLessThan(WordMatch.score(reference: "está aquí", hypothesis: "esta aqui"), 1.0)   // tildes cuentan
    }

    func testEmptyHypothesisScoresZero() {
        XCTAssertEqual(WordMatch.score(reference: "una frase cualquiera", hypothesis: ""), 0)
        XCTAssertEqual(WordMatch.score(reference: "", hypothesis: ""), 1)
        XCTAssertEqual(WordMatch.score(reference: "", hypothesis: "algo"), 0)
    }

    func testShuffledPairsAverageUnderThirtyPercent() {
        let refs = ["necesito que revises el contrato de alquiler antes del viernes",
                    "vamos a lanzar la campaña en instagram con tres vídeos nuevos",
                    "el cliente quiere cambiar el presupuesto y la fecha de entrega",
                    "recuérdame llamar al dentista mañana por la tarde sin falta",
                    "la reunión de equipo queda movida para el jueves a las diez"]
        var total = 0.0
        for i in refs.indices { total += WordMatch.score(reference: refs[i], hypothesis: refs[(i + 2) % refs.count]) }
        XCTAssertLessThan(total / Double(refs.count), 0.30)
        // y el control positivo de la misma tanda:
        var same = 0.0
        for r in refs { same += WordMatch.score(reference: r, hypothesis: r) }
        XCTAssertEqual(same / Double(refs.count), 1.0, accuracy: 1e-9)
    }

    func testOneWordOffMeasuredAsWER() {
        // 10 palabras de referencia, una distinta: 1 − 1/10.
        XCTAssertEqual(WordMatch.score(reference: "a b c d e f g h i j", hypothesis: "a b c d e f g h i z"), 0.9, accuracy: 1e-9)
    }

    func testAlignmentCountsMatchEditDistanceAndNamesEachDifference() {
        let ref = "uno dos tres cuatro", hyp = "uno tres cuatro cinco"
        let ops = WordMatch.align(reference: ref, hypothesis: hyp)
        XCTAssertEqual(ops, [.same("uno"), .missing("dos"), .same("tres"), .same("cuatro"), .extra("cinco")])
        let diffs = ops.filter { !isSame($0) }.count
        XCTAssertEqual(WordMatch.score(reference: ref, hypothesis: hyp), 1 - Double(diffs) / 4, accuracy: 1e-9)
        // Control: textos idénticos → ninguna diferencia; vacíos no revientan.
        XCTAssertTrue(WordMatch.align(reference: "igual texto", hypothesis: "Igual, texto.").allSatisfy(isSame))
        XCTAssertEqual(WordMatch.align(reference: "", hypothesis: "").count, 0)
        XCTAssertEqual(WordMatch.align(reference: "a b", hypothesis: ""), [.missing("a"), .missing("b")])
        XCTAssertEqual(WordMatch.align(reference: "cuatro", hypothesis: "4"), [.substituted(reference: "cuatro", hypothesis: "4")])
    }
    private func isSame(_ o: WordMatch.Op) -> Bool { if case .same = o { return true } else { return false } }
}
