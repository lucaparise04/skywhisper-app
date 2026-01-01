import XCTest
@testable import SkyWhisperCore

final class SelfCorrectorTests: XCTestCase {
    private func pairs(_ file: String) -> [(String, String)] {
        fixtureLines(file).filter { !$0.hasPrefix("#") }.map { $0.components(separatedBy: "\t") }.map { ($0[0], $0[1]) }
    }
    private func fix(_ s: String) -> String { SelfCorrector.apply(s).text }

    // MARK: los bancos (20 y 20)

    func testTwentyInventedRectificationsKeepOnlyTheFinalVersion() {
        let rows = pairs("nombres/rectificaciones.tsv")
        XCTAssertEqual(rows.count, 20)
        let bad = rows.filter { fix($0.0) != $0.1 }
        XCTAssertLessThanOrEqual(bad.count, 3, "exigido ≥ 17 de 20; fallan: \(bad)")
    }

    func testTwentyPhrasesWithNoPerdonMejorThatAreNotRectificationsStayTheSame() {      // control +
        let rows = pairs("nombres/no-rectificaciones.tsv")
        XCTAssertEqual(rows.count, 20)
        let bad = rows.filter { fix($0.0) != $0.1 }
        XCTAssertLessThanOrEqual(bad.count, 1, "exigido ≥ 19 de 20 iguales; cambian: \(bad)")
    }

    // MARK: cada regla

    func testTheFourSpokenExamplesOfTheBrief() {
        XCTAssertEqual(fix("Quedamos a las seis, no, a las siete."), "Quedamos a las siete.")
        XCTAssertEqual(fix("Mándaselo a Marta, perdón, a Lucía."), "Mándaselo a Lucía.")
        XCTAssertEqual(fix("Nos vemos el martes, mejor el jueves."), "Nos vemos el jueves.")
        XCTAssertEqual(fix("Nos vemos el martes, quiero decir el jueves."), "Nos vemos el jueves.")
    }

    func testRemovedPartIsReportedForTheHistory() {
        let r = SelfCorrector.apply("Quedamos a las seis, no, a las siete.")
        XCTAssertEqual(r.removed, ["a las seis, no,"])
        XCTAssertTrue(SelfCorrector.apply("Quedamos a las siete.").removed.isEmpty)
    }

    func testSpellingCorrectionReplacesTheWordBefore() {
        XCTAssertEqual(fix("Llama a Marnl, no se escribe así, se escribe Marnel."), "Llama a Marnel.")
        XCTAssertEqual(fix("Chiama Marnl, non si scrive così, si scrive Marnel."), "Chiama Marnel.")
    }

    func testNoNeedsACommaOnBothSides() {
        XCTAssertEqual(fix("Quedamos a las seis no, a las siete."), "Quedamos a las seis no, a las siete.")
        XCTAssertEqual(fix("Quedamos a las seis, no a las siete."), "Quedamos a las seis, no a las siete.")     // «no a las siete» contrasta
        XCTAssertEqual(fix("Es para la agencia, no para la app."), "Es para la agencia, no para la app.")
        XCTAssertEqual(fix("Esto lo haces tú, no lo delegues a nadie."), "Esto lo haces tú, no lo delegues a nadie.")
    }

    func testAMarkerWithNothingBeforeOrAfterDoesNothing() {
        XCTAssertEqual(fix("No, a las siete."), "No, a las siete.")
        XCTAssertEqual(fix("Quedamos a las seis, no,"), "Quedamos a las seis, no,")
        XCTAssertEqual(fix("Perdón."), "Perdón.")
    }

    func testWithoutASharedWordOnlyThingsOfTheSameKindAreReplaced() {
        XCTAssertEqual(fix("Llámame hoy, no, mañana."), "Llámame mañana.")
        XCTAssertEqual(fix("Vamos con Marta, no, Lucía."), "Vamos con Lucía.")
        XCTAssertEqual(fix("Compra dos, no, tres."), "Compra tres.")
        XCTAssertEqual(fix("Compra pan, no, leche."), "Compra pan, no, leche.")          // no son de la misma clase: no se toca
    }

    func testTheNewPartHasToBeAboutAsLongAsWhatItReplaces() {
        let text = "Nos vemos en la oficina de Marta, no, en Roma."
        XCTAssertEqual(fix(text), text)
        XCTAssertEqual(fix("Nos vemos en Milán, no, en Roma."), "Nos vemos en Roma.")
    }

    func testNegationsInsideTheNewPartBlockIt() {
        XCTAssertEqual(fix("Voy a ir al cine, no, a mí no me gusta esperar."), "Voy a ir al cine, no, a mí no me gusta esperar.")
    }

    func testANegationInTheNewPartAloneBlocksIt() {
        // Con ancla y de largo parecido: lo único que lo frena es el «no» de la parte nueva.
        XCTAssertEqual(fix("Mándaselo a Marta, perdón, a Lucía no."), "Mándaselo a Marta, perdón, a Lucía no.")
        XCTAssertEqual(fix("Mándaselo a Marta, perdón, a Lucía."), "Mándaselo a Lucía.")     // control positivo
    }

    func testTheCapitalOfTheSentenceIsKept() {
        XCTAssertEqual(fix("A las seis, no, a las siete nos vemos."), "A las siete nos vemos.")
    }

    func testTwoRectificationsInARow() {
        XCTAssertEqual(fix("Nos vemos el martes, mejor el jueves, a las seis, no, a las siete."), "Nos vemos el jueves, a las siete.")
    }

    func testOnlyRemovesWordsNeverAddsOrChanges() {
        let text = "Quedamos a las seis, no, a las siete en la oficina de Marta, perdón, de Lucía."
        let out = SelfCorrector.apply(text).text
        let inWords = WordMatch.normalize(text)
        var i = 0
        for w in WordMatch.normalize(out) { while i < inWords.count, inWords[i] != w { i += 1 }; XCTAssertLessThan(i, inWords.count, "«\(w)» no estaba"); i += 1 }
    }

    // MARK: comprobación de la limpieza con modelo

    func testCheckAcceptsOnlyTheRectifiedBlockRemoved() {
        let input = "quedamos a las seis no a las siete en la oficina"
        XCTAssertTrue(RectificationCheck.onlyRectifiedRemoved(input: input, output: "Quedamos a las siete en la oficina."))
        XCTAssertTrue(RectificationCheck.onlyRectifiedRemoved(input: input, output: "Quedamos a las seis no a las siete en la oficina."), "no quitar nada también vale")
    }

    func testCheckRejectsRemovingSomethingElseOrAddingWords() {
        let input = "quedamos a las seis no a las siete en la oficina"
        XCTAssertFalse(RectificationCheck.onlyRectifiedRemoved(input: input, output: "Quedamos a las seis, no, a las siete."), "quitó «en la oficina», lejos de la marca")
        XCTAssertFalse(RectificationCheck.onlyRectifiedRemoved(input: input, output: "Quedamos a las siete en la oficina principal."), "añadió una palabra")
        XCTAssertFalse(RectificationCheck.onlyRectifiedRemoved(input: input, output: "Quedamos a las nueve en la oficina."), "cambió una palabra")
        XCTAssertFalse(RectificationCheck.onlyRectifiedRemoved(input: input, output: "Quedamos en la oficina."), "quitó las dos versiones: el bloque no termina en la marca")
    }

    func testCheckIgnoresFillersAndRepeatedWords() {
        let input = "eh quedamos a las seis perdón a las siete este en la la oficina"
        XCTAssertTrue(RectificationCheck.onlyRectifiedRemoved(input: input, output: "Quedamos a las siete en la oficina."))
    }

    private func clean(_ rect: Bool, input: String, model: String) -> CleanupResult {
        var cfg = CleanupConfig(); cfg.rectification = rect
        return ModelCleaner(engine: StubEngine(responses: [model]), config: cfg).clean(input, language: "es", budgetMs: 1500)
    }

    func testTheGuardLetsAShortenedRectificationThroughOnlyWhenTheSwitchIsOn() {
        let input = "a las seis, no, a las siete"
        let withIt = clean(true, input: input, model: "A las siete")
        XCTAssertEqual(withIt.outcome, .model); XCTAssertEqual(withIt.text, "A las siete")
        let without = clean(false, input: input, model: "A las siete")                       // control −: la guarda de siempre la rechaza
        XCTAssertEqual(without.outcome, .guardRejected); XCTAssertEqual(without.text, "a las seis, no, a las siete")
    }

    func testAShortenedAnswerThatCutsSomethingElseIsRejectedWithTheSwitchOn() {
        let r = clean(true, input: "a las seis, no, a las siete en la oficina de Marta", model: "A las seis en la oficina")
        XCTAssertEqual(r.outcome, .guardRejected)
    }

    func testRectificationRuleIsAppendedToTheInstructionOnlyWhenOn() {
        var s = Settings(); s.cleanupPrompt = "la mía"
        XCTAssertTrue(SettingsApplier.instructionSent(s, modelRule: true).hasPrefix("la mía"))
        XCTAssertTrue(SettingsApplier.instructionSent(s, modelRule: true).contains(CleanupInstruction.rectification))
        XCTAssertTrue(SettingsApplier.guardRelaxed(s, modelRule: true))
        XCTAssertEqual(SettingsApplier.instructionSent(s, modelRule: false), "la mía")      // el modelo no recibe la regla
        XCTAssertFalse(SettingsApplier.guardRelaxed(s, modelRule: false))
        s.keepLast = false
        XCTAssertEqual(SettingsApplier.instructionSent(s, modelRule: true), "la mía")
        XCTAssertFalse(SettingsApplier.guardRelaxed(s, modelRule: true))
        XCTAssertEqual(SettingsApplier.effectiveInstruction(s), "la mía")
    }

    func testTheModelIsNotAskedToRectifyByDefault() {
        // Medido: el modelo no mejora a las reglas y con la consigna quita un «no,» legítimo (ver `modelHelpsRectify`).
        XCTAssertFalse(SettingsApplier.modelHelpsRectify)
        var s = Settings(); s.cleanupPrompt = "la mía"
        XCTAssertEqual(SettingsApplier.instructionSent(s), "la mía")
        XCTAssertFalse(SettingsApplier.guardRelaxed(s))
    }
}
