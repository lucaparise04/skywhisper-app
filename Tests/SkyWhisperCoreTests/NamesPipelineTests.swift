import XCTest
@testable import SkyWhisperCore

/// De punta a punta en el controlador: transcribir → sustituciones → nombres → rectificación → limpieza → pegar → historial.
final class NamesPipelineTests: XCTestCase {
    private func corrector(_ exceptions: [String] = []) -> NameCorrector {
        NameCorrector(terms: ["Quantora"], baseTerms: ["Vercel", "Supabase"], exceptions: exceptions,
                      lexicon: FakeLexicon(ordinary: commonWords, known: ["Claude"]))
    }

    private func dictate(_ text: String, names: NameCorrector? = nil, selfCorrect: Bool = false, replacements: [Replacement] = [],
                         cleaner: Cleaner? = nil, cleanup: Bool = false) throws -> (pasted: String, row: RecordingRow) {
        var cfg = DictationController.Config()
        cfg.names = names; cfg.selfCorrect = selfCorrect; cfg.replacements = replacements; cfg.cleanupEnabled = cleanup
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: [text]), config: cfg, cleaner: cleaner)
        var id: String?
        rig.controller.onResult = { id = $0.id }
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        let rowId = try XCTUnwrap(id)
        return (try XCTUnwrap(rig.sink.inserted.first), try XCTUnwrap(try rig.history.fetch(id: rowId)))
    }

    func testANameIsPastedRightAndRawResultKeepsWhatWasTranscribed() throws {
        let r = try dictate("la web está en Versel y Cuantora la pidió", names: corrector())
        XCTAssertEqual(r.pasted, "la web está en Vercel y Quantora la pidió")
        XCTAssertEqual(r.row.rawResult, "la web está en Versel y Cuantora la pidió", "lo transcrito no se toca")
        XCTAssertEqual(r.row.result, r.pasted)
        XCTAssertEqual(Corrections.names(r.row.correctionsJson), [CorrectionItem(kind: .name, from: "Versel", to: "Vercel"),
                                                                    CorrectionItem(kind: .name, from: "Cuantora", to: "Quantora")])
    }

    func testNothingElseChangesAndNoCorrectionsAreStoredWhenThereIsNothingToFix() throws {
        let text = "hola mundo, esto es una prueba sin nada raro"
        let r = try dictate(text, names: corrector(), selfCorrect: true)
        XCTAssertEqual(r.pasted, text); XCTAssertEqual(r.row.rawResult, text); XCTAssertNil(r.row.correctionsJson)
    }

    func testTheSwitchOffLeavesTheNameAlone() throws {                                   // control −
        let r = try dictate("la web está en Versel", names: nil)
        XCTAssertEqual(r.pasted, "la web está en Versel"); XCTAssertNil(r.row.correctionsJson)
    }

    func testAnExceptionStopsTheCorrection() throws {
        let r = try dictate("la web está en Versel", names: corrector(["Versel"]))
        XCTAssertEqual(r.pasted, "la web está en Versel")
    }

    func testReplacementsRunBeforeNames() throws {
        let r = try dictate("pásame el de tras mare en Versel", names: corrector(), replacements: [Replacement(original: "tras mare", with: "Trasmare")])
        XCTAssertEqual(r.pasted, "pásame el de Trasmare en Vercel")
    }

    func testSelfCorrectionPastesOnlyTheFinalVersionAndStoresWhatWasRemoved() throws {
        let r = try dictate("Quedamos a las seis, no, a las siete.", selfCorrect: true)
        XCTAssertEqual(r.pasted, "Quedamos a las siete."); XCTAssertEqual(r.row.rawResult, "Quedamos a las seis, no, a las siete.")
        XCTAssertEqual(Corrections.decode(r.row.correctionsJson), [CorrectionItem(kind: .rectification, from: "a las seis, no,")])
        XCTAssertEqual(try dictate("Quedamos a las seis, no, a las siete.", selfCorrect: false).pasted, "Quedamos a las seis, no, a las siete.")   // control −
    }

    func testCleanupCannotBreakAnAlreadyFixedName() throws {
        let cleaner = FakeCleaner { t in CleanupResult(text: t.replacingOccurrences(of: "Vercel", with: "Bercel") + ".", outcome: .model, cleanMs: 3) }
        let r = try dictate("la web está en Versel", names: corrector(), cleaner: cleaner, cleanup: true)
        XCTAssertEqual(cleaner.inputs, ["la web está en Vercel"], "la limpieza recibe el nombre ya arreglado")
        XCTAssertEqual(r.pasted, "la web está en Vercel.", "si la limpieza lo estropea, el nombre final es el que vale")
        XCTAssertEqual(r.row.llmResult, "la web está en Vercel.")
    }

    func testTheCleanedTextIsPastedWhenTheCleanupKeepsTheName() throws {
        let cleaner = FakeCleaner { t in CleanupResult(text: "La web está en Vercel.", outcome: .model, cleanMs: 3) }
        let r = try dictate("la web está en Versel", names: corrector(), cleaner: cleaner, cleanup: true)
        XCTAssertEqual(r.pasted, "La web está en Vercel."); XCTAssertEqual(Corrections.names(r.row.correctionsJson).count, 1)
    }

    // MARK: ajustes → siguiente dictado (cadena real)

    func testNoCorregirEstoTakesEffectOnTheNextDictation() throws {
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["la web está en Versel"]))
        let controller = SettingsController(url: try makeTempDir("exc").appendingPathComponent("settings.json"))
        let lex = FakeLexicon(ordinary: commonWords)
        let sub = controller.subscribe { SettingsApplier.apply($0, to: rig.controller, cleaner: nil, cleanerAvailable: false, lexicon: lex) }
        defer { sub.cancel() }
        func dictate(_ n: Int) { rig.down(); rig.wait(0.5); rig.up(); rig.settle(); XCTAssertEqual(rig.sink.inserted.count, n) }
        try controller.update { $0.vocabulary = ["Vercel"] }
        dictate(1)
        try controller.update { $0.addNameException(heard: "Versel") }
        dictate(2)
        try controller.update { $0.fixNames = false; $0.nameExceptions = [] }
        dictate(3)
        XCTAssertEqual(rig.sink.inserted, ["la web está en Vercel", "la web está en Versel", "la web está en Versel"])
    }

    func testTheSwitchesTravelWithTheSettings() throws {
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["Quedamos a las seis, no, a las siete."]))
        var s = Settings(); let lex = FakeLexicon(ordinary: commonWords)
        SettingsApplier.apply(s, to: rig.controller, cleaner: nil, cleanerAvailable: false, lexicon: lex)
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        s.keepLast = false
        SettingsApplier.apply(s, to: rig.controller, cleaner: nil, cleanerAvailable: false, lexicon: lex)
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        XCTAssertEqual(rig.sink.inserted, ["Quedamos a las siete.", "Quedamos a las seis, no, a las siete."])
    }
}
