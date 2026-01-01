import XCTest
@testable import SkyWhisperCore

/// F3b · 5.9 estilo por tipo de app: qué instrucción recibe cada dictado según la app donde se dictó. Limpiador falso que apunta lo que recibe.
final class CategoryStyleTests: XCTestCase {
    private final class StyleFake: InstructionCleaner, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var calls: [(general: Bool, instruction: String?)] = []
        func clean(_ text: String, language: String?, budgetMs: Int) -> CleanupResult { rec(true, nil); return CleanupResult(text: "G:" + text, outcome: .model) }
        func clean(_ text: String, language: String?, budgetMs: Int, style: String?) -> CleanupResult {
            rec(false, style); return CleanupResult(text: "\(style ?? "-"):" + text, outcome: .model)
        }
        private func rec(_ g: Bool, _ i: String?) { lock.lock(); calls.append((g, i)); lock.unlock() }
    }

    private func dictate(in app: String?, table: [StyleCategory: String], readContext: Bool = true, text: String = "hola mundo bonito",
                         onlyIfNeeded: Bool = true) throws -> (inserted: [String], fake: StyleFake) {
        var cfg = DictationController.Config()
        cfg.cleanupEnabled = true; cfg.cleanupOnlyIfNeeded = onlyIfNeeded
        cfg.categoryInstructions = table; cfg.readContext = readContext
        let fake = StyleFake()
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: [text]), config: cfg, cleaner: fake)
        rig.controller.frontBundleID = { app }
        rig.down(); rig.wait(0.6); rig.up(); rig.wait(0.6); rig.tick(); rig.settle()
        return (rig.sink.inserted, fake)
    }

    private let table: [StyleCategory: String] = [.email: "EMAIL", .messaging: "MSG", .code: "CODE"]

    func testEachCategoryGetsItsOwnInstructionEvenWithoutFillers() throws {
        for (app, want) in [("com.apple.mail", "EMAIL"), ("com.apple.MobileSMS", "MSG"), ("com.microsoft.VSCode", "CODE"), ("com.apple.Terminal", "CODE")] {
            let r = try dictate(in: app, table: table)
            XCTAssertEqual(r.fake.calls.count, 1, app); XCTAssertEqual(r.fake.calls.first?.instruction, want, app)
            XCTAssertEqual(r.inserted, ["\(want):hola mundo bonito"], "el texto que se pega sale de esa instrucción")
        }
    }

    /// Sin categoría (Safari, desconocida, sin app) o sin instrucción propia: como hoy. Un texto sin muletillas no llama al modelo (no se ralentiza).
    func testAppsWithoutACustomStyleBehaveAsToday() throws {
        for app in ["com.apple.Safari", "com.example.nueva", nil] {
            let r = try dictate(in: app, table: table)
            XCTAssertEqual(r.fake.calls.count, 0, "sin muletillas y sin estilo propio el modelo no corre: igual que hoy")
            XCTAssertEqual(r.inserted, ["hola mundo bonito"])
        }
        let r = try dictate(in: "com.apple.MobileSMS", table: [.email: "EMAIL"])
        XCTAssertEqual(r.fake.calls.count, 0, "mensajería sin instrucción propia usa la general: sin muletillas no corre")
        let r2 = try dictate(in: "com.apple.MobileSMS", table: [.messaging: "   \n "])
        XCTAssertEqual(r2.fake.calls.count, 0, "una instrucción en blanco = vacía")
    }

    func testFactoryTableChangesNothing() throws {
        for app in ["com.apple.mail", "com.apple.MobileSMS", "com.microsoft.VSCode"] {
            let r = try dictate(in: app, table: [:])
            XCTAssertEqual(r.fake.calls.count, 0); XCTAssertEqual(r.inserted, ["hola mundo bonito"])
            let f = try dictate(in: app, table: [:], text: "eh, hola mundo")
            XCTAssertEqual(f.fake.calls.map(\.general), [true], "con muletillas, la limpieza general de siempre")
        }
    }

    func testReadContextOffUsesTheGeneralOneEverywhere() throws {
        let r = try dictate(in: "com.apple.mail", table: table, readContext: false, text: "eh, hola mundo")
        XCTAssertEqual(r.fake.calls.map(\.general), [true]); XCTAssertEqual(r.inserted, ["G:eh, hola mundo"])
    }

    /// Control −: la misma instrucción en las tres categorías da lo mismo en las tres.
    func testControlNegativeSameInstructionGivesSameOutput() throws {
        let same: [StyleCategory: String] = [.email: "X", .messaging: "X", .code: "X"]
        let outs = try ["com.apple.mail", "com.apple.MobileSMS", "com.apple.Terminal"].map { try dictate(in: $0, table: same).inserted }
        XCTAssertEqual(Set(outs.map { $0.joined() }).count, 1)
        let diff = try ["com.apple.mail", "com.apple.MobileSMS", "com.apple.Terminal"].map { try dictate(in: $0, table: table).inserted.joined() }
        XCTAssertEqual(Set(diff).count, 3, "con instrucciones distintas, salidas distintas")
    }

    // MARK: final de cada categoría y mezcla con la instrucción general

    func testEndingRules() {
        XCTAssertEqual(StyleEnding.none.apply("Voy para allá."), "Voy para allá")
        XCTAssertEqual(StyleEnding.none.apply("Voy para allá.  \n"), "Voy para allá")
        XCTAssertEqual(StyleEnding.none.apply("¿Vienes?"), "¿Vienes?"); XCTAssertEqual(StyleEnding.none.apply("Vale..."), "Vale...", "los puntos suspensivos no son un final")
        XCTAssertEqual(StyleEnding.always.apply("Hola, mañana te llamo"), "Hola, mañana te llamo.")
        XCTAssertEqual(StyleEnding.always.apply("¿Vienes?"), "¿Vienes?"); XCTAssertEqual(StyleEnding.always.apply("Dijo «sí»"), "Dijo «sí».")
        XCTAssertEqual(StyleEnding.asModel.apply("Igual."), "Igual."); XCTAssertEqual(StyleEnding.always.apply(""), "")
    }

    func testComposeAddsTheStyleAfterTheGeneralOne() {
        XCTAssertEqual(StyleInstructions.compose(general: "GENERAL", style: nil), "GENERAL", "control −: sin estilo, la instrucción de hoy sin tocar")
        XCTAssertEqual(StyleInstructions.compose(general: "GENERAL", style: "  \n"), "GENERAL")
        let c = StyleInstructions.compose(general: "GENERAL", style: "SIN PUNTO")
        XCTAssertTrue(c.hasPrefix("GENERAL")); XCTAssertTrue(c.contains("SIN PUNTO"))
    }

    private final class SpyEngine: StyledCleanupEngine {
        var calls: [(instruction: String, fewShot: Bool?)] = []
        func clean(text: String, language: String?, instruction: String, budgetMs: Int, useCache: Bool, maxTokens: Int?, hint: Bool) throws -> EngineCleanResult {
            calls.append((instruction, nil)); return EngineCleanResult(text: text, cleanMs: 1)
        }
        func clean(text: String, language: String?, instruction: String, budgetMs: Int, useCache: Bool, maxTokens: Int?, hint: Bool, fewShot: Bool) throws -> EngineCleanResult {
            calls.append((instruction, fewShot)); return EngineCleanResult(text: text, cleanMs: 1)
        }
    }

    /// Con estilo, el modelo recibe la general + el estilo y sin ejemplos fijos; sin estilo, la ruta de siempre (con ejemplos).
    func testModelCleanerSendsStyleWithoutFixedExamplesAndPlainRouteUntouched() {
        let spy = SpyEngine(); var cfg = CleanupConfig(); cfg.instruction = "GENERAL"
        let c = ModelCleaner(engine: spy, config: cfg)
        _ = c.clean("hola mundo bonito", language: "es", budgetMs: 1000)
        _ = c.clean("hola mundo bonito", language: "es", budgetMs: 1000, style: "ESTILO")
        XCTAssertEqual(spy.calls.count, 2)
        XCTAssertEqual(spy.calls[0].instruction, "GENERAL"); XCTAssertNil(spy.calls[0].fewShot, "sin estilo: la llamada de siempre")
        XCTAssertTrue(spy.calls[1].instruction.hasPrefix("GENERAL") && spy.calls[1].instruction.contains("ESTILO")); XCTAssertEqual(spy.calls[1].fewShot, false)
    }

    func testControllerAppliesTheEndingOfTheCategoryAfterCleaning() throws {
        var cfg = DictationController.Config()
        cfg.categoryEndings = [.messaging: .none, .email: .always]
        for (app, text, want) in [("com.apple.MobileSMS", "Voy para allá.", "Voy para allá"), ("com.apple.mail", "Hola, mañana te llamo", "Hola, mañana te llamo."),
                                  ("com.apple.Safari", "Sin cambio.", "Sin cambio."), (nil, "Sin cambio.", "Sin cambio.")] {
            let rig = try GestureRig(transcriber: FakeTranscriber(texts: [text]), config: cfg)
            rig.controller.frontBundleID = { app }
            rig.down(); rig.wait(0.6); rig.up(); rig.wait(0.6); rig.tick(); rig.settle()
            XCTAssertEqual(rig.sink.inserted, [want], app ?? "ninguna")
        }
        // Con la lectura del contexto apagada, ningún final se aplica.
        cfg.readContext = false
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["Voy para allá."]), config: cfg)
        rig.controller.frontBundleID = { "com.apple.MobileSMS" }
        rig.down(); rig.wait(0.6); rig.up(); rig.wait(0.6); rig.tick(); rig.settle()
        XCTAssertEqual(rig.sink.inserted, ["Voy para allá."])
    }

    func testEndingsRoundTripAndModel() throws {
        var s = Settings(); s.categoryEndings = ["email": "always", "code": "none"]
        let url = try makeTempDir("context-endings").appendingPathComponent("settings.json")
        try SettingsStore.save(s, to: url)
        XCTAssertEqual(SettingsStore.load(from: url).settings.categoryEndings, ["email": "always", "code": "none"])
        XCTAssertEqual(StyleInstructions.endings(from: ["email": "always", "code": "asModel", "x": "none", "messaging": "raro"]), [.email: .always])
        let (access, box) = SettingsAccess.inMemory()
        let m = CategoryStyleModel(settings: access, saveDelay: 0.01)
        XCTAssertEqual(m.ending(.email), .asModel); XCTAssertFalse(m.isCustom(.email))
        m.fillExample(.messaging)
        XCTAssertEqual(box.settings.categoryEndings["messaging"], "none"); XCTAssertEqual(box.settings.categoryPrompts["messaging"], CategoryStyleTexts.example(.messaging))
        m.clear(.messaging)
        XCTAssertNil(box.settings.categoryEndings["messaging"]); XCTAssertNil(box.settings.categoryPrompts["messaging"])
    }

    func testTableFromSettingsIgnoresUnknownAndBlank() {
        let t = StyleInstructions.table(from: ["email": "A", "messaging": "  ", "code": "C", "otra": "Z"])
        XCTAssertEqual(t, [.email: "A", .code: "C"])
    }

    /// «Sin ralentizar»: resolver la categoría cuesta microsegundos, y se hace al empezar a dictar, no al pegar.
    func testResolvingTheCategoryIsCheap() {
        let ctx = AppContext.factory
        let t0 = Date()
        for i in 0..<20_000 { _ = ctx.profile(forBundleID: i % 2 == 0 ? "com.apple.mail" : "com.example.x") }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 0.25, "20.000 consultas en menos de 250 ms (≤ 12 µs cada una)")
    }

    func testCategoryStyleModelSavesAndClears() throws {
        let (access, box) = SettingsAccess.inMemory()
        let m = CategoryStyleModel(settings: access, saveDelay: 0.01)
        m.edit(.email, "Saluda y termina con punto."); m.flush()
        XCTAssertEqual(box.settings.categoryPrompts["email"], "Saluda y termina con punto.")
        XCTAssertTrue(m.isCustom(.email)); XCTAssertFalse(m.isCustom(.code))
        m.clear(.email)
        XCTAssertNil(box.settings.categoryPrompts["email"]); XCTAssertEqual(m.text(.email), "")
        XCTAssertEqual(CategoryStyleTexts.title(.code), "Código y terminal"); XCTAssertEqual(StyleCategory.allCases.count, 3)
    }

    func testPrivacyModelWritesBothSwitches() {
        let (access, box) = SettingsAccess.inMemory()
        let m = PrivacyModel(settings: access)
        XCTAssertFalse(m.privateMode); XCTAssertTrue(m.readContext)
        m.setPrivateMode(true); m.setReadContext(false)
        XCTAssertTrue(box.settings.privateMode); XCTAssertFalse(box.settings.readAppContext)
        var c = DictationController.Config(); c.readContext = true
        // SettingsApplier lleva los tres ajustes al controlador sin reiniciar.
        let rig = try? GestureRig()
        if let rig {
            SettingsApplier.apply(box.settings, to: rig.controller, cleaner: nil, cleanerAvailable: false)
            XCTAssertTrue(rig.controller.config.noSave); XCTAssertFalse(rig.controller.config.readContext)
        } else { XCTFail("no se pudo armar la prueba") }
    }
}
