import XCTest
@testable import SkyWhisperCore

/// · la regla de qué enseña una corrección. Léxico de lista (el banco con el corrector real está en Platform).
final class CorrectionLearnerTests: XCTestCase {
    private func lessons(_ a: String, _ b: String, _ cfg: CorrectionLearner.Config = .init()) -> [Lesson] {
        CorrectionLearner.lessons(pasted: a, corrected: b, lexicon: learningLexicon, config: cfg)
    }

    func testANameMisheardAndCorrectedTeaches() {
        XCTAssertEqual(lessons("dile a Quintarola que revise el contrato", "dile a Quintarolo que revise el contrato"), [Lesson(from: "Quintarola", to: "Quintarolo")])
        XCTAssertEqual(lessons("abre esca las hoy", "abre Scalas hoy"), [Lesson(from: "esca las", to: "Scalas")], "dos palabras oídas por una")
    }

    func testOwnCapitalsTeachEvenWithTheSameLetters() {
        XCTAssertEqual(lessons("abre brisa montes hoy", "abre BrisaMontes hoy"), [Lesson(from: "brisa montes", to: "BrisaMontes")])
        XCTAssertEqual(lessons("abre brisamontes hoy", "abre BrisaMontes hoy"), [Lesson(from: "brisamontes", to: "BrisaMontes")], "solo cambia la caja")
    }

    func testPunctuationAccentsAndPlainCapitalsDoNotTeach() {
        XCTAssertEqual(lessons("hola marta como estas", "Hola, Marta, ¿cómo estás?"), [])
        XCTAssertEqual(lessons("dile a skool que revise", "dile a Skool que revise"), [], "inicial en mayúscula: no son «mayúsculas propias»")
    }

    func testReplacingAWordThatExistsDoesNotTeach() {
        XCTAssertEqual(lessons("es muy rápido", "es muy veloz"), [], "sinónimo: la nueva existe")
        XCTAssertEqual(lessons("dile a Marta que revise", "dile a Pedro que revise"), [])
    }

    func testRewritingTheSentenceOrChangingYourMindDoesNotTeach() {
        XCTAssertEqual(lessons("dile a Marta que revise el contrato", "dile a Zoltan que revise el contrato"), [], "otra persona: no se parece a lo oído")
        XCTAssertEqual(lessons("revisa el repositorio hoy mismo ahora", "mejor mañana lo veo yo con Quintarolo en la oficina"), [])
        XCTAssertEqual(lessons("uno dos tres cuatro cinco seis siete", "uno Kwix Brosa Trembo Quartz seis siete"), [], "cambió más de la mitad")
    }

    func testAChangeToAWordThatExistsDoesNotTeachEvenIfItLooksAlike() {
        XCTAssertEqual(lessons("ok perfecto vamos", "ok perfetto vamos"), [], "parecida pero existe (traducción): no es un nombre")
    }

    func testRewritingAroundOneGoodSubstitutionTeachesNothing() {
        XCTAssertEqual(lessons("dile a Quintarola que revise el contrato nuevo de hoy mismo ahora", "dile a Quintarolo que mañana lo veo yo contigo ahora"), [],
                       "cambió casi toda la frase: el acierto suelto sería casualidad")
        XCTAssertEqual(lessons("dile a Quintarola que revise el contrato nuevo hoy", "dile a Quintarolo que revise el contrato nuevo hoy").count, 1,
                       "control: sin reescribir, sí")
    }

    func testSeveralNamesFixedAtOnceTeachAll() {
        let got = lessons("abre brisa montes y habla con esca las y con Quintarola hoy", "abre BrisaMontes y habla con Scalas y con Quintarolo hoy")
        XCTAssertEqual(got.map(\.to), ["BrisaMontes", "Scalas", "Quintarolo"])
    }

    func testDeletionAndInsertionDoNotTeach() {
        XCTAssertEqual(lessons("dile que hoy no puedo ir", "dile que no puedo"), [])
        XCTAssertEqual(lessons("dile que no puedo", "dile que no puedo ir a Quintarolo"), [])
        XCTAssertEqual(lessons("hola", ""), [])
    }

    func testNumbersAndHoursDoNotTeach() {
        XCTAssertEqual(lessons("quedamos a las 4 en la oficina", "quedamos a las 5 en la oficina"), [])
        XCTAssertEqual(lessons("el pedido 4412 sale hoy", "el pedido 4421 sale hoy"), [])
    }

    func testAtMostFourLessonsPerCorrection() {
        let a = "habla con Brisal y Quintarola y Mazucato y Hetsner y Versel sobre la factura de hoy y mañana con todo el equipo de la oficina"
        let b = "habla con Brisol y Quintarolo y Mazzucato y Hetzner y Vercel sobre la factura de hoy y mañana con todo el equipo de la oficina"
        let all = lessons(a, b)
        XCTAssertEqual(all.count, 4)
        var cfg = CorrectionLearner.Config(); cfg.maxLessons = 9
        XCTAssertEqual(lessons(a, b, cfg).count, 5, "control: sin el tope serían 5")
    }

    /// Control −: sin la regla de parecido, cambiar a una persona por otra con nombre raro SÍ enseña.
    func testControlNegative_withoutSimilarityAChangeOfMindTeaches() {
        var cfg = CorrectionLearner.Config(); cfg.requireSimilarity = false
        XCTAssertEqual(lessons("dile a Marta que revise el contrato", "dile a Zoltan que revise el contrato", cfg), [Lesson(from: "Marta", to: "Zoltan")])
    }

    func testLongTextsAreNotCompared() {
        var cfg = CorrectionLearner.Config(); cfg.maxTokens = 5
        XCTAssertEqual(lessons("uno dos tres cuatro cinco seis siete a Quintarola", "uno dos tres cuatro cinco seis siete a Quintarolo", cfg), [])
    }
}
