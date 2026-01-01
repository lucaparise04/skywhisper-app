import XCTest
@testable import SkyWhisperCore

/// La segunda escucha: detector suelto, comprobación contra la segunda transcripción y enganche en el controlador.
final class SecondListenTests: XCTestCase {
    let words = commonWords + ["migré", "base", "datos", "web", "hoy", "migre", "firma", "versal", "contrato", "llegó", "por", "correo", "las", "webs",
                               "abre", "panel", "entra", "servidor", "guarda", "usa", "aloja", "estilos", "para", "global", "estado", "cursor", "ahora", "carpeta", "mira", "entran", "ya"]

    func finder(terms: [String] = [], base: [String] = ["Supabase", "Vercel", "Tailscale", "Hetzner", "Figma", "Grafana"], exceptions: [String] = [],
                frequent: FrequentWords? = nil, _ tweak: (inout SuspectFinder.Config) -> Void = { _ in }) -> SuspectFinder {
        var c = SuspectFinder.Config(); tweak(&c)
        return SuspectFinder(terms: terms, baseTerms: base, exceptions: exceptions, lexicon: FakeLexicon(ordinary: words, known: ["Marl"]), config: c, frequent: frequent)
    }

    // MARK: detector

    func testAnUnheardNameWithNoCommonLettersIsSuspect() {
        let s = finder().find(in: "migré la base a su pavase hoy")
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s.first?.from, "su pavase"); XCTAssertEqual(s.first?.candidates.first, "Supabase")
        XCTAssertTrue(s.first?.nonWord == true)
        XCTAssertTrue(finder().find(in: "hola mundo, esto es una prueba sin nada raro").isEmpty, "control −: sin nada raro no hay sospechosos")
    }

    func testAWordThatExistsIsNeverOfferedByDefault() {
        XCTAssertTrue(finder().find(in: "la firma del contrato").isEmpty)
        XCTAssertTrue(finder().find(in: "en letra versal").isEmpty)
        let on = finder { $0.weakEnabled = true }.find(in: "en letra versal")                      // control −: con el interruptor sí
        XCTAssertEqual(on.first?.candidates.first, "Vercel"); XCTAssertEqual(on.first?.nonWord, false)
    }

    func testAnAlreadyWrittenNameIsNotSuspectNorTheWordsNextToIt() {
        XCTAssertTrue(finder().find(in: "migré la base a Supabase hoy").isEmpty)
        XCTAssertTrue(finder().find(in: "alojado en Hetzner y a Vercel").isEmpty, "«a Vercel» no es un trozo raro: Vercel ya está")
    }

    func testTheShortWindowBeatsOneThatOnlyAddsAWord() {
        let s = finder().find(in: "entra por tayuskal y abre el panel")
        XCTAssertEqual(s.first?.from, "tayuskal"); XCTAssertEqual(s.first?.candidates.first, "Tailscale")
        let off = finder { $0.shortWins = -1 }.find(in: "entra por tayuskal y abre el panel")         // control −: sin la regla puede ganar el largo
        XCTAssertEqual(off.first?.from, "tayuskal y", "control −: sin la regla gana el largo")
    }

    func testAFrequentWordTheUserSaysIsNotSuspect() {
        let fw = FrequentWords(words: ["versal"])
        XCTAssertTrue(finder(frequent: fw) { $0.weakEnabled = true }.find(in: "en letra versal").isEmpty)
        XCTAssertFalse(finder { $0.weakEnabled = true }.find(in: "en letra versal").isEmpty, "control −: sin la lista sí desconfía")
    }

    func testThePluralOfAFrequentWordIsNotSuspectEither() {
        let fw = FrequentWords(words: ["proxy"])
        XCTAssertTrue(finder(base: ["Praxus"], frequent: fw).find(in: "los mejores proxys de hoy").isEmpty)
        XCTAssertEqual(finder(base: ["Praxus"]).find(in: "los mejores proxys de hoy").first?.candidates, ["Praxus"], "control −: sin la lista sí desconfía")
    }

    func testFormIsOnlyChecksWhenTheNameIsNotAWordAndTheFormIsOdd() {
        let f = finder(terms: ["Scalas AI", "CLAUDE.md"], base: ["Salesforce", "Retool", "Cursor"])
        XCTAssertEqual(f.find(in: "entran en SalesForce hoy").first?.form, true)
        XCTAssertEqual(f.find(in: "entran en SalesForce hoy").first?.candidates, ["Salesforce"])
        XCTAssertTrue(f.find(in: "entran en Salesforce hoy").isEmpty, "ya escrito: nada")
        XCTAssertTrue(f.find(in: "abre cursor ahora").isEmpty, "«cursor» es una palabra: no se ofrece")
        XCTAssertTrue(f.find(in: "mira CLAUDE ahora").isEmpty || f.find(in: "mira CLAUDE ahora").first?.candidates.first != "Claude")
        XCTAssertTrue(f.find(in: "la carpeta Scalas-AI hoy").isEmpty, "un guion que el nombre del usuario no lleva es de una carpeta")
        XCTAssertEqual(f.find(in: "el panel re-tool hoy").first?.candidates, ["Retool"], "en un nombre de la lista base el guion lo pone el oído")
        XCTAssertTrue(finder(terms: ["Retool"]) { _ in }.find(in: "el panel re-tool hoy").isEmpty, "control −: si Retool es del usuario, el guion es suyo")
    }

    func testAnAllCapsNameIsAnAcronymAndIsLeftAlone() {
        let f = finder(base: ["Salesforce"])
        XCTAssertTrue(f.find(in: "entran en SALESFORCE hoy").isEmpty)
        XCTAssertFalse(f.find(in: "entran en SalesForce hoy").isEmpty)
    }

    func testTheUsersExceptionsAndTheSpanLimitAreRespected() {
        XCTAssertTrue(finder(exceptions: ["su pavase"]).find(in: "migré la base a su pavase hoy").isEmpty)
        XCTAssertEqual(finder { $0.maxSpans = 1 }.find(in: "entra por tayuskal y a su pavase hoy").count, 1)
        XCTAssertEqual(finder().find(in: "entra por tayuskal y a su pavase hoy").count, 2)
    }

    // MARK: comprobación

    private func verify(_ first: String, _ second: String, maxDrift: Int = 0, strict: Bool = true, f: SuspectFinder? = nil) -> SecondListener.Verified {
        let spans = (f ?? finder()).find(in: first)
        return SecondListener.verify(first: first, second: second, spans: spans, maxDrift: maxDrift, strict: strict)
    }

    func testTheNameEntersOnlyWhereTheSecondListenWritesIt() {
        let v = verify("migré la base a su pavase hoy", "Migré la base a Supabase hoy.")
        XCTAssertEqual(v.verdict, .accepted); XCTAssertEqual(v.text, "migré la base a Supabase hoy")
        XCTAssertEqual(v.fixes.first?.from, "su pavase"); XCTAssertEqual(v.fixes.first?.to, "Supabase")
    }

    func testTheRestOfTheSentenceStaysTheFirstOneLetterForLetter() {
        let v = verify("Migré la base, a su pavase hoy.", "migré la base a Supabase hoy")
        XCTAssertEqual(v.text, "Migré la base, a Supabase hoy.", "puntuación y mayúsculas de la primera escucha")
    }

    func testAnUnchangedOrNameLessSecondListenChangesNothing() {
        XCTAssertEqual(verify("migré la base a su pavase hoy", "migré la base a su pavase hoy").verdict, .unchanged)
        let v = verify("migré la base a su pavase hoy", "migré la base a su pabase hoy")
        XCTAssertEqual(v.verdict, .noNameInSecond); XCTAssertEqual(v.text, "migré la base a su pavase hoy")
    }

    func testIfTheRestOfTheSentenceDiffersTheDoubtKeepsTheFirst() {
        let v = verify("migré la base a su pavase hoy", "migré las webs a Supabase hoy")
        XCTAssertEqual(v.verdict, .restDiffers); XCTAssertEqual(v.text, "migré la base a su pavase hoy")
        XCTAssertEqual(verify("migré la base a su pavase hoy", "migré las base a Supabase hoy", maxDrift: 1).verdict, .accepted, "control −: con holgura de 1 palabra pasa")
        XCTAssertEqual(verify("migré la base a su pavase hoy", "migré las webs a Supabase hoy", strict: false).verdict, .accepted, "control −: sin comprobar el resto, pasa")
    }

    func testANameWrittenSomewhereElseIsNotTheSuspect() {
        let v = verify("migré la base a su pavase hoy", "Supabase migré la base a su pavase hoy")
        XCTAssertEqual(v.verdict, .notAtSuspect); XCTAssertEqual(v.text, "migré la base a su pavase hoy")
    }

    func testOnlyTheOddWordsAreReplacedWhenTheNeighbourIsKept() {
        let f = finder(base: ["Hetzner", "Supabase"])
        let first = "aloja el servidor en sleer y guarda"
        XCTAssertEqual(f.find(in: first).first?.candidates.first, "Hetzner")
        let v = SecondListener.verify(first: first, second: "aloja el servidor en Hetzner y guarda", spans: f.find(in: first), maxDrift: 0, strict: true)
        XCTAssertEqual(v.text, "aloja el servidor en Hetzner y guarda")
    }

    func testFormOnlyIsConfirmedWithTheExactNameWritten() {
        let f = finder(base: ["Salesforce"])
        XCTAssertEqual(verify("entran en SalesForce hoy", "entran en Salesforce hoy", f: f).text, "entran en Salesforce hoy")
        XCTAssertEqual(verify("entran en SalesForce hoy", "entran en SalesForce hoy", f: f).text, "entran en SalesForce hoy", "control −: la segunda la escribe igual")
        XCTAssertEqual(verify("el panel re-tool hoy", "el panel Retool hoy", f: finder(base: ["Retool"])).text, "el panel Retool hoy")
    }

    func testTwoNamesInTheSameSentenceAreConfirmedOneByOne() {
        let v = verify("entra por tayuskal y abre grafana", "entra por Tailscale y abre grafana")
        XCTAssertEqual(v.verdict, .accepted); XCTAssertEqual(v.text, "entra por Tailscale y abre grafana")
        XCTAssertEqual(verify("entra por tayuskal y a su pavase hoy", "entra por Tailscale y a Supabase hoy").text, "entra por Tailscale y a Supabase hoy")
    }

    func testTokenDistanceCountsWordEdits() {
        XCTAssertEqual(SecondListener.tokenDistance(["a", "b", "c"], ["a", "b", "c"]), 0)
        XCTAssertEqual(SecondListener.tokenDistance(["a", "b", "c"], ["a", "x", "c"]), 1)
        XCTAssertEqual(SecondListener.tokenDistance(["a"], ["a", "b", "c"]), 2)
    }

    // MARK: la pista y el orquestador

    func testTheBiasHasOnlyTheFewNamesAndTheClearestFirst() {
        let spans = finder().find(in: "entra por tayuskal y a su pavase hoy")
        let list = SecondListener.bias(for: spans, maxNames: 6, style: .list)
        XCTAssertEqual(Set(list.components(separatedBy: ", ")), ["Tailscale", "Supabase"])
        XCTAssertTrue(list.hasPrefix("Supabase"), "el trozo más claro (distancia 0) va primero")
        XCTAssertEqual(SecondListener.bias(for: spans, maxNames: 1, style: .list), "Supabase")
        XCTAssertEqual(SecondListener.bias(for: spans, maxNames: 6, style: .sentence, language: "es"), "Hablamos de Supabase, Tailscale.")
        XCTAssertEqual(SecondListener.bias(for: spans, maxNames: 6, style: .sentence, language: "en"), "We talk about Supabase, Tailscale.")
        XCTAssertEqual(SecondListener.bias(for: spans, maxNames: 6, style: .glossary), "Glosario: Supabase, Tailscale.")
    }

    func testNothingSuspectMeansNoSecondListen() {
        var calls = 0
        let r = SecondListener(finder: finder()).refine("hola mundo, esto es una prueba") { _ in calls += 1; return "" }
        XCTAssertEqual(calls, 0); XCTAssertEqual(r.verdict, .noSuspects); XCTAssertEqual(r.text, "hola mundo, esto es una prueba")
    }

    func testAFailedSecondListenKeepsTheFirst() {
        let r = SecondListener(finder: finder()).refine("migré la base a su pavase hoy") { _ in throw EngineError.timeout(op: "transcribe") }
        XCTAssertEqual(r.verdict, .engineFailed); XCTAssertEqual(r.text, "migré la base a su pavase hoy"); XCTAssertTrue(r.fixes.isEmpty)
    }

    func testMakeFollowsTheNamesSwitch() {
        var s = Settings(); s.vocabulary = ["Quantora"]
        let lex = FakeLexicon(ordinary: words)
        XCTAssertNotNil(SecondListener.make(settings: s, lexicon: lex))
        s.fixNames = false
        XCTAssertNil(SecondListener.make(settings: s, lexicon: lex))
    }

    // MARK: retoques del corrector de nombres

    func testARareWordCloserToAFrequentOrdinaryWordIsNotMadeAName() {
        let lex = FakeLexicon(ordinary: commonWords + ["skill", "proxy"])
        let fw = FrequentWords(words: ["skill", "proxy"])
        let plain = NameCorrector(terms: ["Skool", "Praxus"], lexicon: lex)
        let withFreq = NameCorrector(terms: ["Skool", "Praxus"], lexicon: lex, frequent: fw)
        XCTAssertEqual(plain.apply("la Skiil de hoy").text, "la Skool de hoy", "control −: sin la lista, «Skiil» acaba en el nombre")
        XCTAssertEqual(withFreq.apply("la Skiil de hoy").text, "la Skiil de hoy")
        XCTAssertEqual(withFreq.apply("la esquil de hoy").text, "la esquil de hoy")
        XCTAssertEqual(plain.apply("los mejores proxys de hoy").text, "los mejores Praxus de hoy", "control −")
        XCTAssertEqual(withFreq.apply("los mejores proxys de hoy").text, "los mejores proxys de hoy", "«proxys» es el plural de «proxy», no un nombre")
        XCTAssertEqual(withFreq.apply("la Skool de hoy").text, "la Skool de hoy")
    }

    func testFrequentWordsKeepOnlyOrdinaryWordsSaidOften() {
        let lex = FakeLexicon(ordinary: ["skill", "hola"], known: [])
        let fw = FrequentWords.build(from: ["skill skill skill skill y hola", "skill hola", "xyzzy xyzzy xyzzy xyzzy xyzzy"], lexicon: lex, minCount: 4)
        XCTAssertTrue(fw.isKnownForm("skill")); XCTAssertTrue(fw.isKnownForm("skills")); XCTAssertTrue(fw.isKnownForm("skilles"))
        XCTAssertFalse(fw.isKnownForm("hola"), "solo 2 veces")
        XCTAssertFalse(fw.isKnownForm("xyzzy"), "no es una palabra corriente: una mala transcripción repetida no cuenta")
    }
}

/// Un motor falso para el controlador: contesta según la pista que recibe.
final class BiasAwareTranscriber: Transcriber, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var biases: [String?] = []
    private(set) var languages: [String?] = []
    private(set) var timeouts: [TimeInterval] = []
    var language = "es"
    var first: String
    var second: (String?) throws -> String
    init(first: String, second: @escaping (String?) throws -> String) { self.first = first; self.second = second }
    var calls: Int { lock.lock(); defer { lock.unlock() }; return biases.count }
    func transcribe(wav: URL, language: String?, bias: String?, timeout: TimeInterval) throws -> TranscriptionResult {
        lock.lock(); let n = biases.count; biases.append(bias); languages.append(language); timeouts.append(timeout); lock.unlock()
        return TranscriptionResult(text: n == 0 ? first : try second(bias), language: self.language, engineMs: 5)
    }
}

final class SecondListenPipelineTests: XCTestCase {
    let lexicon = FakeLexicon(ordinary: commonWords + ["migré", "base", "datos", "web", "hoy", "la", "a", "su", "pásame", "lo", "mare", "tras"], known: [])

    private func dictate(first: String, second: @escaping (String?) throws -> String, names: Bool = true, secondListen: Bool = true,
                         replacements: [Replacement] = [], language: String = "es") throws -> (pasted: String, row: RecordingRow, engine: BiasAwareTranscriber) {
        let engine = BiasAwareTranscriber(first: first, second: second)
        engine.language = language
        var cfg = DictationController.Config()
        let terms = replacements.map(\.with)
        if names { cfg.names = NameCorrector(terms: terms, baseTerms: ["Supabase", "Vercel"], lexicon: lexicon) }
        if secondListen { cfg.secondListen = SecondListener(finder: SuspectFinder(terms: terms, baseTerms: ["Supabase", "Vercel"], lexicon: lexicon)) }
        cfg.replacements = replacements
        let paths = AppPaths(root: try makeTempDir("segunda"))
        try paths.ensureDirectories()
        let history = try HistoryStore(url: paths.history, reserveBytes: testReserveBytes)
        let sink = FakeSink()
        let controller = DictationController(paths: paths, history: history, transcriber: engine, sink: sink, makeSource: { FakeAudioSource() }, config: cfg)
        var id: String?
        controller.onResult = { id = $0.id }
        controller.perform(.startCapture, at: 0)
        Thread.sleep(forTimeInterval: 0.2)
        controller.perform(.stopAndTranscribe, at: 1)
        XCTAssertTrue(controller.waitIdle(timeout: 10))
        let rowId = try XCTUnwrap(id)
        return (try XCTUnwrap(sink.inserted.first), try XCTUnwrap(try history.fetch(id: rowId)), engine)
    }

    func testTheSecondListenFixesTheNameAndRawResultKeepsTheFirst() throws {
        let r = try dictate(first: "migré la base a su pavase hoy") { _ in "migré la base a Supabase hoy" }
        XCTAssertEqual(r.pasted, "migré la base a Supabase hoy")
        XCTAssertEqual(r.row.rawResult, "migré la base a su pavase hoy", "la primera escucha se guarda tal cual")
        XCTAssertEqual(Corrections.names(r.row.correctionsJson), [CorrectionItem(kind: .name, from: "su pavase", to: "Supabase")])
        XCTAssertEqual(r.engine.calls, 2)
        XCTAssertEqual(r.engine.calls, 2)
        if r.engine.calls == 2 { XCTAssertEqual(r.engine.biases[1], "Hablamos de Supabase.", "solo los pocos nombres, no el sesgo de siempre") }
        XCTAssertNil(r.engine.biases.first ?? nil)
    }

    func testTheSecondListenGetsTheLanguageAndAShortDeadline() throws {
        let r = try dictate(first: "we moved the base to su pavase today", second: { _ in "we moved the base to Supabase today" }, language: "en")
        XCTAssertEqual(r.engine.calls, 2)
        if r.engine.calls == 2 {
            XCTAssertEqual(r.engine.biases[1], "We talk about Supabase.", "la pista habla el idioma de la primera escucha")
            XCTAssertEqual(r.engine.languages[1], "en", "no se vuelve a detectar el idioma")
            XCTAssertLessThanOrEqual(r.engine.timeouts[1], 4, "la segunda escucha tiene su propio plazo corto")
        }
    }

    func testTheSecondListenGoesThroughTheSameReplacementsAsTheFirst() throws {
        let r = try dictate(first: "migré la base a su pavase hoy", second: { _ in "migré la base a Supabase hoy" },
                            replacements: [Replacement(original: "hoy", with: "ya")])
        XCTAssertEqual(r.pasted, "migré la base a Supabase ya", "sin pasar la segunda por los reemplazos, el resto «no coincidiría» y se quedaría la primera")
    }

    func testNoSuspectsMeansOneEngineCallAndNothingChanges() throws {
        let r = try dictate(first: "hola mundo, esto es una prueba") { _ in XCTFail("no debía escuchar otra vez"); return "" }
        XCTAssertEqual(r.pasted, "hola mundo, esto es una prueba"); XCTAssertEqual(r.engine.calls, 1); XCTAssertNil(r.row.correctionsJson)
    }

    func testWhenTheSecondListenDisagreesTheFirstIsPastedLetterForLetter() throws {
        let r = try dictate(first: "migré la base a su pavase hoy") { _ in "migré las webs a Supabase hoy" }
        XCTAssertEqual(r.pasted, "migré la base a su pavase hoy"); XCTAssertNil(r.row.correctionsJson); XCTAssertEqual(r.engine.calls, 2)
    }

    func testAFailingSecondListenStillPastesTheFirst() throws {
        let r = try dictate(first: "migré la base a su pavase hoy") { _ in throw EngineError.timeout(op: "transcribe") }
        XCTAssertEqual(r.pasted, "migré la base a su pavase hoy"); XCTAssertEqual(r.engine.calls, 2)
    }

    func testWithoutTheNamesSwitchThereIsNoSecondListen() throws {                      // control −
        let r = try dictate(first: "migré la base a su pavase hoy", second: { _ in "migré la base a Supabase hoy" }, names: false)
        XCTAssertEqual(r.pasted, "migré la base a su pavase hoy"); XCTAssertEqual(r.engine.calls, 1)
    }

    func testWithoutASecondListenerThereIsNoSecondCall() throws {                       // control −
        let r = try dictate(first: "migré la base a su pavase hoy", second: { _ in "migré la base a Supabase hoy" }, secondListen: false)
        XCTAssertEqual(r.pasted, "migré la base a su pavase hoy"); XCTAssertEqual(r.engine.calls, 1)
    }

    func testTheSecondTextGoesThroughTheSameReplacementsAsTheFirst() throws {
        let rep = [Replacement(original: "tras mare", with: "Trasmare")]
        let r = try dictate(first: "pásame lo de tras mare y su pavase", second: { _ in "pásame lo de tras mare y Supabase" }, replacements: rep)
        XCTAssertEqual(r.pasted, "pásame lo de Trasmare y Supabase")
    }
}
