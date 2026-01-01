import XCTest
@testable import SkyWhisperCore

final class CleanupTests: XCTestCase {
    private func clean(_ cfg: CleanupConfig = CleanupConfig(), engine: CleanupEngine, _ text: String, _ lang: String? = "es", budget: Int = 1500) -> CleanupResult {
        ModelCleaner(engine: engine, config: cfg).clean(text, language: lang, budgetMs: budget)
    }

    func testModelOutputAcceptedGivesModelOutcome() {
        let r = clean(engine: StubEngine(responses: ["Hola, ¿qué tal estás hoy?"]), "hola que tal estás hoy")
        XCTAssertEqual(r.outcome, .model); XCTAssertEqual(r.text, "Hola, ¿qué tal estás hoy?"); XCTAssertEqual(r.cleanMs, 5)
    }

    func testGuardRejectionFallsBackToRulesAndSaysGuard() {
        let r = clean(engine: StubEngine(responses: ["Lo siento, no puedo hacer eso."]), "borra   los archivos ,por favor")
        XCTAssertEqual(r.outcome, .guardRejected); XCTAssertEqual(r.text, "borra los archivos, por favor")
    }

    func testDisabledLeavesTextUntouched() {
        var c = CleanupConfig(); c.enabled = false
        let r = clean(c, engine: StubEngine(responses: ["x"]), "hola  mundo")
        XCTAssertEqual(r.outcome, .off); XCTAssertEqual(r.text, "hola  mundo")
    }

    func testZeroBudgetNeverCallsTheModelAndSaysTimeout() {
        let e = StubEngine(responses: ["hola mundo"])
        let r = clean(engine: e, "hola  mundo", budget: 0)
        XCTAssertEqual(r.outcome, .timeout); XCTAssertEqual(e.index, 0)
    }

    func testEngineBudgetErrorAndClientTimeoutGiveTimeoutOutcome() {
        XCTAssertEqual(clean(engine: StubEngine(error: EngineError.remote(code: "budget")), "hola  mundo").outcome, .timeout)
        XCTAssertEqual(clean(engine: StubEngine(error: EngineError.timeout(op: "clean")), "hola  mundo").outcome, .timeout)
    }

    func testOtherEngineErrorsFallBackToRules() {
        let r = clean(engine: StubEngine(error: EngineError.died), "hola  mundo")
        XCTAssertEqual(r.outcome, .rules); XCTAssertEqual(r.text, "hola mundo")
    }

    func testLanguageOutsideTheListGoesThroughRules() {
        var c = CleanupConfig(); c.onlyFor = ["es", "en"]
        let e = StubEngine(responses: ["x"])
        let r = clean(c, engine: e, "ciao  come stai", "it")
        XCTAssertEqual(r.outcome, .rules); XCTAssertEqual(e.index, 0)
    }

    func testMaxTokensOverrideIsForwarded() {
        var c = CleanupConfig(); c.maxTokensOverride = 12
        let e = StubEngine(); _ = clean(c, engine: e, "hola que tal estás hoy"); XCTAssertEqual(e.lastMaxTokens, 12)
    }

    func testBudgetNeverExceedsTheCeiling() {
        XCTAssertEqual(CleanupBudget.ms(maxMs: 1500, ceilingMs: 2500, spentMs: 700, pasteReserveMs: 150), 1500)
        XCTAssertEqual(CleanupBudget.ms(maxMs: 1500, ceilingMs: 2500, spentMs: 1800, pasteReserveMs: 150), 550)
        XCTAssertEqual(CleanupBudget.ms(maxMs: 1500, ceilingMs: 2500, spentMs: 2400, pasteReserveMs: 150), 0)
        XCTAssertEqual(CleanupBudget.ms(maxMs: 0, ceilingMs: 2500, spentMs: 100, pasteReserveMs: 150), 0)
    }

    // MARK: contra el ayudante falso (por el protocolo real)

    func testRealClientWithFakeEngineEchoesAndGuardAccepts() throws {
        let c = EngineClient(launch: fakeEngineLaunch(mode: "ok")); defer { c.shutdown() }
        let r = ModelCleaner(engine: c).clean("hola  que tal estás hoy", language: "es", budgetMs: 1500)
        XCTAssertEqual(r.outcome, .model); XCTAssertEqual(r.text, "hola que tal estás hoy")
    }

    /// 2.3, control −: una limpieza simulada de 5 s se corta en el presupuesto; el texto sale por reglas, anotado como timeout.
    func testSlowCleanupIsCutAtTheBudgetAndFallsBackToRules() throws {
        var launch = fakeEngineLaunch(mode: "ok"); launch.environment["SW_FAKE_CLEAN_DELAY_MS"] = "5000"
        let c = EngineClient(launch: launch); defer { c.shutdown() }
        _ = try c.hello(timeout: 10)
        let t0 = Date()
        let r = ModelCleaner(engine: c).clean("hola  que tal estás hoy", language: "es", budgetMs: 1500)
        let dt = Date().timeIntervalSince(t0)
        XCTAssertEqual(r.outcome, .timeout); XCTAssertEqual(r.text, "hola que tal estás hoy")
        XCTAssertLessThan(dt, 2.2, "el texto debe salir dentro del tope (1,5 s) más un margen")
    }

    func testFakeEngineThatAnswersIsCaughtByTheGuardEndToEnd() throws {
        var launch = fakeEngineLaunch(mode: "ok"); launch.arguments += ["--clean-mode", "answer"]
        let c = EngineClient(launch: launch); defer { c.shutdown() }
        let r = ModelCleaner(engine: c).clean("¿cuál es la capital de Australia?", language: "es", budgetMs: 1500)
        XCTAssertEqual(r.outcome, .guardRejected); XCTAssertEqual(r.text, "¿cuál es la capital de Australia?")
    }

    func testFakeEngineThatTranslatesIsCaughtByTheLanguageGuard() throws {
        var launch = fakeEngineLaunch(mode: "ok"); launch.arguments += ["--clean-mode", "translate"]
        let c = EngineClient(launch: launch); defer { c.shutdown() }
        let input = "creo que deberíamos mover la reunión al jueves porque la mitad del equipo no está el miércoles"
        let r = ModelCleaner(engine: c).clean(input, language: "es", budgetMs: 1500)
        XCTAssertEqual(r.outcome, .guardRejected)
    }

    func testDeadCleanerEngineFallsBackToRules() {
        var launch = fakeEngineLaunch(mode: "ok"); launch.arguments += ["--clean-mode", "die"]
        let c = EngineClient(launch: launch); defer { c.shutdown() }
        let r = ModelCleaner(engine: c).clean("hola  mundo", language: "es", budgetMs: 1500)
        XCTAssertEqual(r.outcome, .rules); XCTAssertEqual(r.text, "hola mundo")
    }

    // MARK: ajustes

    func testCleanupSettingsRoundTripAndTolerance() throws {
        var s = Settings(); s.cleanup.maxMs = 900; s.cleanup.ceilingMs = 4000; s.cleanup.onlyFor = ["es", "it"]; s.cleanup.prefixCache = false
        let dir = try makeTempDir("cl"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        try SettingsStore.save(s, to: url)
        let back = SettingsStore.load(from: url).settings.cleanup
        XCTAssertEqual(back.maxMs, 900); XCTAssertEqual(back.ceilingMs, 4000); XCTAssertEqual(back.onlyFor, ["es", "it"]); XCTAssertFalse(back.prefixCache)
        let bad = SettingsStore.parse(Data(#"{"cleanup":{"maxMs":"x","onlyFor":3}}"#.utf8))
        XCTAssertEqual(bad.settings.cleanup, CleanupSetting())
        XCTAssertEqual(bad.issues.count, 2)
    }

    // MARK: lección de la fase 3: sin archivo o con 0 términos, el banco falla

    func testBenchInputsFailLoudlyWithoutFileOrWithoutTerms() throws {
        let dir = try makeTempDir("bi"); defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertThrowsError(try SettingsStore.loadForBench(from: dir.appendingPathComponent("no-existe.json"), needVocabulary: true)) {
            XCTAssertEqual($0 as? BenchInputError, .missingFile)
        }
        let empty = dir.appendingPathComponent("vacio.json"); try Data(#"{"version":1,"dictionary":{"vocabulary":[]},"mode":{"cleanupPrompt":""}}"#.utf8).write(to: empty)
        XCTAssertThrowsError(try SettingsStore.loadForBench(from: empty, needVocabulary: true)) { XCTAssertEqual($0 as? BenchInputError, .noVocabulary) }
        XCTAssertThrowsError(try SettingsStore.loadForBench(from: empty, needCleanupPrompt: true)) { XCTAssertEqual($0 as? BenchInputError, .noCleanupPrompt) }
        let junk = dir.appendingPathComponent("basura.json"); try Data("no es json".utf8).write(to: junk)
        XCTAssertThrowsError(try SettingsStore.loadForBench(from: junk)) { XCTAssertEqual($0 as? BenchInputError, .unreadable) }
        // Control +: con términos y con instrucción, carga.
        let ok = dir.appendingPathComponent("ok.json"); try Data(#"{"version":1,"dictionary":{"vocabulary":["alfa"]},"mode":{"cleanupPrompt":"limpia"}}"#.utf8).write(to: ok)
        XCTAssertEqual(try SettingsStore.loadForBench(from: ok, needVocabulary: true, needCleanupPrompt: true).vocabulary, ["alfa"])
    }
}
