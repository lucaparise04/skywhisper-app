import XCTest
@testable import SkyWhisperCore

/// W2 · DictionaryModel. Todo con palabras inventadas.
final class DictionaryModelTests: XCTestCase {
    private func make(_ s: Settings = Settings(), issues: [SettingsIssue] = [], bannerSeconds: TimeInterval = 6,
                      onSave: ((Settings) -> Void)? = nil) -> (DictionaryModel, SettingsAccess.Box) {
        let (access, box) = SettingsAccess.inMemory(s, onSave: onSave)
        return (DictionaryModel(settings: access, issues: { issues }, bannerSeconds: bannerSeconds), box)
    }

    func testAddWordGoesOnTopAndIsSavedWithErrors() {
        let (m, box) = make()
        XCTAssertEqual(m.addWord("Quintarolo"), nil)
        XCTAssertNil(m.addWord("Brisal"))
        XCTAssertEqual(box.settings.vocabulary, ["Brisal", "Quintarolo"], "lo nuevo entra arriba")
        XCTAssertEqual(m.addWord("   "), .emptyWord); XCTAssertEqual(DictionaryError.emptyWord.message, "Escribe la palabra.")
        XCTAssertEqual(m.addWord("BRISAL"), .duplicate("BRISAL"), "sin distinguir mayúsculas")
        XCTAssertEqual(m.addWord("brisál"), .duplicate("brisál"), "ni acentos")
        XCTAssertEqual(DictionaryError.duplicate("Brisal").message, "«Brisal» ya está en la lista.")
        XCTAssertEqual(box.settings.vocabulary.count, 2, "el error no escribe nada")
    }

    func testAddReplacementValidatesAndKeepsIds() {
        let (m, box) = make()
        XCTAssertNil(m.addReplacement(original: "tras mare", with: "Trasmare"))
        XCTAssertEqual(m.addReplacement(original: "", with: "x"), .emptyOriginal)
        XCTAssertEqual(m.addReplacement(original: "algo", with: " "), .emptyReplacement)
        XCTAssertEqual(DictionaryError.emptyReplacement.message, "Escribe lo que tiene que salir.")
        XCTAssertEqual(m.addReplacement(original: "Tras Mare", with: "otro"), .duplicate("Tras Mare"))
        XCTAssertEqual(box.settings.replacements.count, 1)
        XCTAssertFalse(box.settings.replacements[0].id.isEmpty, "nunca una sustitución sin id (trampa conocida)")
    }

    func testWordsAreAlphabeticalIgnoringAccentsAndSearchFilters() {
        var s = Settings(); s.vocabulary = ["zeta", "Álamo", "beta", "alfa"]
        let (m, _) = make(s)
        XCTAssertEqual(m.visibleWords, ["Álamo", "alfa", "beta", "zeta"])
        m.search = "ALA"
        XCTAssertEqual(m.visibleWords, ["Álamo"], "la búsqueda no distingue mayúsculas ni acentos")
        XCTAssertEqual(m.counts, "4 palabras y 0 reemplazos")
    }

    func testDeleteWordUndoRestoresTheSamePlaceAndBannerExpires() {
        var s = Settings(); s.vocabulary = ["uno", "dos", "tres"]
        let (m, box) = make(s, bannerSeconds: 0.2)
        m.deleteWord("dos")
        XCTAssertEqual(box.settings.vocabulary, ["uno", "tres"]); XCTAssertEqual(m.undoMessage, "Borraste «dos».")
        m.undo()
        XCTAssertEqual(box.settings.vocabulary, ["uno", "dos", "tres"]); XCTAssertNil(m.undoMessage); XCTAssertFalse(m.canUndo)
        m.deleteWord("uno")
        XCTAssertNotNil(m.undoMessage)
        let gone = expectation(description: "la franja desaparece")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { gone.fulfill() }
        wait(for: [gone], timeout: 2)
        XCTAssertNil(m.undoMessage, "la franja se va sola")
        XCTAssertTrue(m.canUndo, "⌘Z sigue funcionando aunque la franja ya no esté")
    }

    func testDeleteReplacementUndoAndEdit() {
        var s = Settings(); s.replacements = [Replacement(id: "a", original: "uno", with: "1"), Replacement(id: "b", original: "dos", with: "2")]
        let (m, box) = make(s)
        XCTAssertNil(m.editReplacement(id: "b", original: "dos!", with: "II"))
        XCTAssertEqual(box.settings.replacements[1], Replacement(id: "b", original: "dos!", with: "II"), "edita en su sitio y conserva el id")
        XCTAssertEqual(m.editReplacement(id: "b", original: "UNO", with: "x"), .duplicate("UNO"))
        XCTAssertEqual(m.editReplacement(id: "b", original: "dos!", with: ""), .emptyReplacement)
        m.deleteReplacement(id: "a")
        XCTAssertEqual(box.settings.replacements.map(\.id), ["b"])
        m.undo()
        XCTAssertEqual(box.settings.replacements.map(\.id), ["a", "b"]); XCTAssertEqual(m.tab, .replacements)
    }

    func testEditWord() {
        var s = Settings(); s.vocabulary = ["uno", "dos"]
        let (m, box) = make(s)
        XCTAssertNil(m.editWord("uno", to: "Uno")); XCTAssertEqual(box.settings.vocabulary, ["Uno", "dos"], "cambiar solo la mayúscula vale")
        XCTAssertEqual(m.editWord("Uno", to: "DOS"), .duplicate("DOS"))
        XCTAssertNil(m.editWord("Uno", to: "  ")); XCTAssertEqual(box.settings.vocabulary, ["Uno", "dos"], "vacía = no cambia")
    }

    func testReadWarningsGiveIndexAndReasonNeverContent() {
        let (m, _) = make(issues: [.replacementDropped(index: 16, reason: "missing_id"), .replacementDropped(index: 2, reason: "not_object"), .missingFile])
        XCTAssertEqual(m.warnings.count, 2)
        XCTAssertEqual(m.warnings[0], "No se pudo leer el reemplazo n.º 17 de tus ajustes: le falta su identificador. Los demás funcionan. Vuelve a añadirlo aquí y quedará bien guardado.")
        XCTAssertTrue(m.warnings[1].contains("n.º 3") && m.warnings[1].contains("no tiene forma de reemplazo"))
    }

    func testFailedSaveShowsErrorAndKeepsWhatWasWritten() {
        struct Boom: Error {}
        var s = Settings(); s.vocabulary = ["uno"]
        let box = SettingsAccess.Box.make(s)
        let m = DictionaryModel(settings: SettingsAccess(read: { box.settings }, update: { _ in throw Boom() }))
        XCTAssertEqual(m.addWord("dos"), .saveFailed)
        XCTAssertEqual(m.vocabulary, ["uno"])
    }

    // MARK: cupo

    func testQuotaSentencesAndOutsideWords() throws {
        let dir = try makeTempDir("quota"); let paths = AppPaths(root: dir); try paths.ensureDirectories()
        let h = try HistoryStore(url: paths.history, reserveBytes: testReserveBytes)
        for _ in 0..<3 { try h.insert(RecordingRow(durationMs: 1000, modelName: "m", rawResult: "digo gamma otra vez", source: "dictation")) }
        var s = Settings(); s.vocabulary = ["alfa", "beta", "gamma"]
        let (access, _) = SettingsAccess.inMemory(s)
        // «Tokenizador» falso: una pieza por término.
        let count: (String) throws -> Int = { $0.split(separator: ",").count }
        let tight = DictionaryModel(settings: access, historyURL: paths.history, countTokens: count, maxTokens: 2)
        let q = try XCTUnwrap(tight.computeQuota())
        XCTAssertEqual(q.used, 3); XCTAssertEqual(q.limit, 2); XCTAssertEqual(q.outside.count, 1)
        XCTAssertFalse(q.outside.contains("gamma"), "el más dicho se queda")
        XCTAssertEqual(q.sentence, "Quedan fuera 1, las que menos dices (con borde de puntos): al motor le caben 2 piezas de palabra y estas usan 3.")
        let roomy = DictionaryModel(settings: access, historyURL: paths.history, countTokens: count, maxTokens: 223)
        let r = try XCTUnwrap(roomy.computeQuota())
        XCTAssertFalse(r.overflows); XCTAssertEqual(r.sentence, "Le caben todas al motor: usan 3 de las 223 piezas de palabra que admite.")
        let none = DictionaryModel(settings: access)
        XCTAssertNil(none.computeQuota(), "sin motor no se inventa un cupo")
    }

    // MARK: criterio W2 — el siguiente dictado usa lo nuevo (cadena real: SettingsController → SettingsApplier → DictationController)

    private func dictate(_ rig: GestureRig, _ n: Int) {
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        XCTAssertEqual(rig.sink.inserted.count, n)
    }

    private func realChain(subscribe: Bool) throws -> (GestureRig, DictionaryModel, SettingsController.Subscription?) {
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["quiero ir a tras mare"]))
        let controller = SettingsController(url: try makeTempDir("chain").appendingPathComponent("settings.json"))
        let sub = subscribe ? controller.subscribe { s in
            SettingsApplier.apply(s, to: rig.controller, cleaner: nil, cleanerAvailable: false)     // la «recarga de ajustes» de AppDelegate
        } : nil
        return (rig, DictionaryModel(settings: SettingsAccess(controller: controller)), sub)
    }

    /// Añadir un reemplazo en el modelo cambia el texto del siguiente dictado, y borrarlo lo devuelve.
    func testAddingAReplacementChangesTheNextDictationAndDeletingRestoresIt() throws {
        let (rig, m, sub) = try realChain(subscribe: true); defer { sub?.cancel() }
        dictate(rig, 1)
        XCTAssertNil(m.addReplacement(original: "tras mare", with: "Trasmare"))
        dictate(rig, 2)
        let id = try XCTUnwrap(m.replacements.first?.id)
        m.deleteReplacement(id: id)
        dictate(rig, 3)
        XCTAssertEqual(rig.sink.inserted, ["quiero ir a tras mare", "quiero ir a Trasmare", "quiero ir a tras mare"])
    }

    /// Control −: sin la recarga de ajustes (nadie aplica el cambio al controlador), el reemplazo NO llega al dictado.
    func testWithoutTheSettingsReloadTheNextDictationDoesNotChange() throws {
        let (rig, m, _) = try realChain(subscribe: false)
        XCTAssertNil(m.addReplacement(original: "tras mare", with: "Trasmare"))
        XCTAssertEqual(m.replacements.count, 1, "el reemplazo sí quedó guardado…")
        dictate(rig, 1)
        XCTAssertEqual(rig.sink.inserted, ["quiero ir a tras mare"], "…pero sin la recarga el dictado no lo usa")
        XCTAssertNotEqual(rig.sink.inserted, ["quiero ir a Trasmare"])
    }
}

/// Lo mismo con el ayudante falso de verdad (`Tests/Fixtures/fake_engine.py` por `EngineClient`), que contesta «hola mundo desde el ayudante falso».
final class DictionaryModelFakeEngineTests: XCTestCase {
    private final class Rig {
        let client = EngineClient(launch: fakeEngineLaunch(mode: "ok"))
        let sink = FakeSink(), clock = ManualClock(start: 100), scheduler = ManualScheduler()
        let controller: DictationController
        let driver: HotkeyDriver
        init() throws {
            let paths = AppPaths(root: try makeTempDir("fakeeng")); try paths.ensureDirectories()
            controller = DictationController(paths: paths, history: try HistoryStore(url: paths.history, reserveBytes: testReserveBytes), transcriber: client, sink: sink,
                                             makeSource: { FakeAudioSource() }, clock: clock, config: DictationController.Config(), cleaner: nil)
            driver = HotkeyDriver(gesture: KeyGesture(constants: GestureConstants()), controller: controller, scheduler: scheduler, clock: clock)
        }
        func dictate() {
            driver.feed(.modifierDown(at: clock.now, othersHeld: false)); clock.advance(0.5); driver.feed(.modifierUp(at: clock.now))
            _ = controller.waitIdle(timeout: 15)
        }
        deinit { client.shutdown() }
    }

    private func model(_ rig: Rig, reload: Bool) throws -> (DictionaryModel, SettingsController.Subscription?) {
        let controller = SettingsController(url: try makeTempDir("fakeeng-s").appendingPathComponent("settings.json"))
        let sub = reload ? controller.subscribe { s in SettingsApplier.apply(s, to: rig.controller, cleaner: nil, cleanerAvailable: false) } : nil
        return (DictionaryModel(settings: SettingsAccess(controller: controller)), sub)
    }

    /// Criterio W2: añadir un reemplazo en el modelo cambia el texto del siguiente dictado (ayudante falso) y borrarlo lo devuelve.
    func testAddingAndDeletingAReplacementChangesTheNextDictationWithTheFakeEngine() throws {
        let rig = try Rig(); let (m, sub) = try model(rig, reload: true); defer { sub?.cancel() }
        rig.dictate()
        XCTAssertNil(m.addReplacement(original: "ayudante falso", with: "motor de pruebas"))
        rig.dictate()
        m.deleteReplacement(id: try XCTUnwrap(m.replacements.first?.id))
        rig.dictate()
        XCTAssertEqual(rig.sink.inserted, ["hola mundo desde el ayudante falso", "hola mundo desde el motor de pruebas", "hola mundo desde el ayudante falso"])
    }

    /// Control −: sin la recarga de ajustes, el reemplazo guardado no llega al siguiente dictado.
    func testWithoutTheReloadTheFakeEngineDictationDoesNotChange() throws {
        let rig = try Rig(); let (m, _) = try model(rig, reload: false)
        XCTAssertNil(m.addReplacement(original: "ayudante falso", with: "motor de pruebas"))
        rig.dictate()
        XCTAssertEqual(rig.sink.inserted, ["hola mundo desde el ayudante falso"], "sin recarga no cambia")
    }
}

extension SettingsAccess.Box {
    static func make(_ s: Settings) -> SettingsAccess.Box { SettingsAccess.inMemory(s).box }
}

/// · lo aprendido en el Diccionario: marca, filtro, quitar con un clic (con deshacer) y que no vuelva.
final class DictionaryLearnedTests: XCTestCase {
    private func model() -> (DictionaryModel, SettingsAccess.Box) {
        var s = Settings(); s.vocabulary = ["Alfa"]
        s.learn([Lesson(from: "Quintarola", to: "Quintarolo")], lexicon: learningLexicon, now: Date(timeIntervalSince1970: 1_800_000_000))
        let (access, box) = SettingsAccess.inMemory(s)
        return (DictionaryModel(settings: access, bannerSeconds: 6), box)
    }

    func testLearnedWordsAndReplacementsAreMarkedFilteredAndCounted() {
        let (m, _) = model()
        XCTAssertTrue(m.isLearned("Quintarolo")); XCTAssertFalse(m.isLearned("Alfa"), "lo del usuario no lleva marca")
        XCTAssertEqual(m.learnedWordCount, 1); XCTAssertEqual(m.learnedReplacementCount, 1)
        XCTAssertEqual(m.visibleWords.count, 2)
        m.onlyLearned = true
        XCTAssertEqual(m.visibleWords, ["Quintarolo"]); XCTAssertEqual(m.visibleReplacements.map(\.original), ["Quintarola"])
        XCTAssertNotNil(m.learnedNote(word: "Quintarolo")); XCTAssertTrue(m.learnedNote(word: "Quintarolo")!.contains("Quintarola"))
    }

    func testRemovingALearnedWordIsOneClickRemovesItsReplacementAndItDoesNotComeBack() {
        let (m, box) = model()
        m.deleteWord("Quintarolo")                                   // la ⓧ de la ficha
        XCTAssertEqual(box.settings.vocabulary, ["Alfa"]); XCTAssertEqual(box.settings.replacements, []); XCTAssertEqual(box.settings.learned, [])
        XCTAssertEqual(m.undoMessage, "Quitaste «Quintarolo»: no la vuelvo a aprender.")
        XCTAssertEqual(box.settings.learn([Lesson(from: "Quintarola", to: "Quintarolo")], lexicon: learningLexicon), [], "no se vuelve a aprender")
        m.undo()
        XCTAssertEqual(box.settings.vocabulary, ["Quintarolo", "Alfa"]); XCTAssertEqual(box.settings.replacements.count, 1)
        XCTAssertTrue(m.isLearned("Quintarolo")); XCTAssertEqual(box.settings.learnedBlocked, [])
    }

    func testDeletingAHandWordStaysAnOrdinaryDelete() {
        let (m, box) = model()
        m.deleteWord("Alfa")
        XCTAssertEqual(box.settings.learnedBlocked, [], "borrar una palabra del usuario no bloquea nada")
        XCTAssertEqual(m.undoMessage, "Borraste «Alfa».")
    }

    func testRemovingALearnedReplacementFromItsRow() {
        let (m, box) = model()
        m.deleteReplacement(id: box.settings.replacements[0].id)
        XCTAssertEqual(box.settings.replacements, []); XCTAssertFalse(box.settings.learnedBlocked.isEmpty)
        XCTAssertNotNil(m.undoMessage)
    }
}
