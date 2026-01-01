import XCTest
@testable import SkyWhisperCore

/// · de punta a punta con el motor falso: lo aprendido vale en el siguiente dictado, deshecho deja de valer y no se vuelve a aprender;
/// y nada de lo que se lee del campo acaba en disco.
final class LearningFlowTests: XCTestCase {
    private let said = "abre brisa montes hoy"
    private let fixed = "abre BrisaMontes hoy"

    private func dictate(_ rig: GestureRig) { rig.down(); rig.wait(0.5); rig.up(); rig.settle() }

    /// El cableado de `AppDelegate`: al cambiar un ajuste, se lleva al controlador del dictado. `reload = false` es el control negativo.
    private func wired(reload: Bool) throws -> (GestureRig, SettingsController, LearningService, SettingsController.Subscription?) {
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: [said]))
        let sc = SettingsController(url: rig.paths.settings)
        let apply: (Settings) -> Void = { SettingsApplier.apply($0, to: rig.controller, cleaner: nil, cleanerAvailable: false, lexicon: learningLexicon) }
        apply(sc.settings)
        return (rig, sc, LearningService(settings: sc, lexicon: learningLexicon), reload ? sc.subscribe(apply) : nil)
    }

    func testWhatWasLearnedWorksInTheNextDictationAndUndoneStopsAndIsNotLearnedAgain() throws {
        let (rig, sc, learning, sub) = try wired(reload: true); defer { sub?.cancel() }
        dictate(rig); XCTAssertEqual(rig.sink.inserted.last, said, "antes de aprender sale como se oyó")
        XCTAssertEqual(learning.learn(pasted: said, corrected: fixed).count, 1)
        dictate(rig); XCTAssertEqual(rig.sink.inserted.last, fixed, "desde el siguiente dictado sale bien")
        try sc.update { _ = $0.unlearn(word: "BrisaMontes") }
        dictate(rig); XCTAssertEqual(rig.sink.inserted.last, said, "deshecho, deja de valer")
        XCTAssertEqual(learning.learn(pasted: said, corrected: fixed), [], "y no se vuelve a aprender")
        dictate(rig); XCTAssertEqual(rig.sink.inserted.last, said)
    }

    /// Control −: sin llevar los ajustes al controlador (sin recargar), lo aprendido no llega al dictado.
    func testControlNegative_withoutReloadingSettingsTheNextDictationDoesNotChange() throws {
        let (rig, _, learning, _) = try wired(reload: false)
        XCTAssertEqual(learning.learn(pasted: said, corrected: fixed).count, 1)
        dictate(rig); XCTAssertEqual(rig.sink.inserted.last, said, "sin recargar ajustes, falla")
    }

    func testSwitchOffLearnsNothingAndReportsNothing() throws {
        let (_, sc, learning, sub) = try wired(reload: true); defer { sub?.cancel() }
        try sc.update { $0.learnFromCorrections = false }
        var told = 0; learning.onLearned = { _ in told += 1 }
        XCTAssertEqual(learning.learn(pasted: said, corrected: fixed), []); XCTAssertEqual(told, 0); XCTAssertEqual(sc.settings.vocabulary, [])
    }

    func testOnLearnedReportsTheNewWords() throws {
        let (_, _, learning, sub) = try wired(reload: true); defer { sub?.cancel() }
        var words: [String] = []; learning.onLearned = { words += $0.map(\.word) }
        learning.learn(pasted: said, corrected: fixed); XCTAssertEqual(words, ["BrisaMontes"])
        learning.learn(pasted: said, corrected: fixed); XCTAssertEqual(words, ["BrisaMontes"], "lo que ya sabe no se vuelve a anunciar")
    }

    // MARK: criterio 4 · nada leído del campo llega a disco

    private let canary = "canariozorro"

    /// Corre todo el camino con un campo que lleva una palabra canario alrededor de lo pegado (en el registro, el historial y los ajustes reales).
    private func fullRun(leak: ((String, URL) -> Void)? = nil) throws -> URL {
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["abre brisa montes hoy"]))
        let log = Log(category: .pipeline, directory: rig.paths.logs)
        let sc = SettingsController(url: rig.paths.settings)
        let learning = LearningService(settings: sc, lexicon: learningLexicon, log: log)
        let access = FakeAccess(); let field = FakeField("\(canary)antes abre brisa montes hoy \(canary)despues"); access.field = field
        let clock = ManualClock(start: 5)
        let watcher = CorrectionWatcher(access: access, clock: clock, autoPoll: false, enabled: { true }, log: log) { p, c in
            leak?(field.value ?? "", rig.paths.root); learning.learn(pasted: p, corrected: c)
        }
        dictate(rig)                                              // un dictado real con historial
        watcher.begin(pasted: "abre brisa montes hoy"); watcher.tick()
        field.value = "\(canary)antes abre BrisaMontes hoy \(canary)despues"
        clock.advance(1); watcher.tick(); clock.advance(5); watcher.tick()
        XCTAssertEqual(sc.settings.vocabulary, ["BrisaMontes"], "aprendió")
        return rig.paths.root
    }

    func testNoTextReadFromTheFieldEndsUpInTheLogTheHistoryOrTheSettings() throws {
        let root = try fullRun()
        XCTAssertEqual(LeakScanner.hits(of: canary, in: root), [], "0 apariciones del canario en disco")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("logs").path).isEmpty, "el registro sí se escribió (la búsqueda mira algo)")
    }

    /// Control −: una fuga puesta a propósito (guarda lo leído en un archivo) se detecta.
    func testControlNegative_aDeliberateLeakIsDetected() throws {
        let root = try fullRun { fieldText, root in
            try? fieldText.write(to: root.appendingPathComponent("fuga.txt"), atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(LeakScanner.hits(of: canary, in: root), ["fuga.txt"], "la fuga puesta a propósito se detecta")
    }
}
