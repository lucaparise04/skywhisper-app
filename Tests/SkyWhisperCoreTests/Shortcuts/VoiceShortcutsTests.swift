import XCTest
@testable import SkyWhisperCore

/// F3a · 5.3 atajos de voz. Todo inventado (`Tests/Fixtures/atajos/`).
final class VoiceShortcutsTests: XCTestCase {
    static func fixture(_ name: String) throws -> [[String]] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/atajos/\(name)")
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init).filter { !$0.hasPrefix("#") }
            .map { $0.components(separatedBy: "\t").map { $0.replacingOccurrences(of: "\\n", with: "\n") } }
    }

    static func shortcuts() throws -> [VoiceShortcut] {
        try fixture("atajos.tsv").map { VoiceShortcut(id: $0[0], trigger: $0[0], expansion: $0[1]) }
    }

    /// Criterio 5.3: 20 casos (10 sueltos, 10 en frase) sobre el texto que sale del motor: ≥ 19 de 20.
    func testTwentyCasesFromEngineText() throws {
        let sc = try Self.shortcuts()
        let cases = try Self.fixture("casos.tsv")
        XCTAssertEqual(cases.count, 20); XCTAssertEqual(sc.count, 10)
        var ok = 0
        for c in cases {
            let got = VoiceShortcutApplier.apply(c[2], shortcuts: sc).text
            if got == c[3] { ok += 1 } else { XCTFail("«\(c[2])» → «\(got)», esperado «\(c[3])»") }
        }
        print("F3A 5.3 texto del motor: \(ok)/20")
        XCTAssertGreaterThanOrEqual(ok, 19)
    }

    /// Control −: 10 palabras parecidas pero no exactas → 0 expandidas, el texto queda igual.
    func testControlNearMissesAreNeverExpanded() throws {
        let sc = try Self.shortcuts()
        let near = try Self.fixture("parecidas.txt").map { $0[0] }
        XCTAssertEqual(near.count, 10)
        var expanded = 0
        for t in near {
            let r = VoiceShortcutApplier.apply(t, shortcuts: sc)
            if r.text != t || !r.used.isEmpty { expanded += 1; XCTFail("se expandió «\(t)» → «\(r.text)»") }
            let inSentence = "Por favor revisa \(t.lowercased()) hoy"
            XCTAssertEqual(VoiceShortcutApplier.apply(inSentence, shortcuts: sc).text, inSentence)
        }
        print("F3A 5.3 control −: \(expanded)/10 expandidas")
        XCTAssertEqual(expanded, 0)
    }

    func testStandaloneDropsTheEnginesClosingPunctuationButInSentenceKeepsIt() {
        let s = [VoiceShortcut(trigger: "mi firma", expansion: "Un saludo, Ana Ejemplo")]
        for t in ["Mi firma.", "mi firma", "  Mi firma!  ", "Mi firma…", "MI FIRMA,"] {
            XCTAssertEqual(VoiceShortcutApplier.apply(t, shortcuts: s).text, "Un saludo, Ana Ejemplo", t)
        }
        XCTAssertEqual(VoiceShortcutApplier.apply("Gracias. Mi firma.", shortcuts: s).text, "Gracias. Un saludo, Ana Ejemplo.")
        XCTAssertEqual(VoiceShortcutApplier.apply("Mi firma. Gracias.", shortcuts: s).text, "Un saludo, Ana Ejemplo. Gracias.")
    }

    func testCaseAndAccentsDoNotMatterButWholeWordsDo() {
        let s = [VoiceShortcut(trigger: "Mi Dirección", expansion: "Calle Falsa 123")]
        XCTAssertEqual(VoiceShortcutApplier.apply("voy a mi direccion ahora", shortcuts: s).text, "voy a Calle Falsa 123 ahora")
        XCTAssertEqual(VoiceShortcutApplier.apply("voy a MI DIRECCIÓN ahora", shortcuts: s).text, "voy a Calle Falsa 123 ahora")
        XCTAssertEqual(VoiceShortcutApplier.apply("voy a mi direcciones ahora", shortcuts: s).text, "voy a mi direcciones ahora")
        XCTAssertEqual(VoiceShortcutApplier.apply("voy a ami dirección ahora", shortcuts: s).text, "voy a ami dirección ahora", "no empieza dentro de otra palabra")
    }

    func testTheLongestShortcutWinsAndSeveralInOnePhraseAreAllExpanded() {
        let s = [VoiceShortcut(trigger: "mi firma", expansion: "CORTA"), VoiceShortcut(trigger: "mi firma completa", expansion: "LARGA"),
                 VoiceShortcut(trigger: "mi web", expansion: "https://ejemplo.test")]
        XCTAssertEqual(VoiceShortcutApplier.apply("Pon mi firma completa y mi web.", shortcuts: s).text, "Pon LARGA y https://ejemplo.test.")
        XCTAssertEqual(VoiceShortcutApplier.apply("Mi firma completa.", shortcuts: s).text, "LARGA")
    }

    func testAPeriodBetweenTheWordsIsAnotherSentenceButACommaIsNot() {
        let s = [VoiceShortcut(trigger: "buenos días equipo", expansion: "X")]
        XCTAssertEqual(VoiceShortcutApplier.apply("Buenos días, equipo.", shortcuts: s).text, "X")
        XCTAssertEqual(VoiceShortcutApplier.apply("Buenos días. Equipo.", shortcuts: s).text, "Buenos días. Equipo.")
    }

    func testEmptyListOrEmptyTriggerDoNothing() {
        XCTAssertEqual(VoiceShortcutApplier.apply("Mi firma.", shortcuts: []).text, "Mi firma.")
        XCTAssertEqual(VoiceShortcutApplier.apply("Mi firma.", shortcuts: [VoiceShortcut(trigger: "  ", expansion: "X")]).text, "Mi firma.")
    }

    // MARK: en el controlador (lo que se pega y lo que queda en el historial)

    private func dictate(_ said: String, shortcuts: [VoiceShortcut], cleaner: Cleaner? = nil) throws -> (pasted: String, row: RecordingRow) {
        var cfg = DictationController.Config()
        cfg.voiceShortcuts = shortcuts; cfg.cleanupEnabled = cleaner != nil
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: [said]), config: cfg, cleaner: cleaner)
        var id: String?
        rig.controller.onResult = { id = $0.id }
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        return (try XCTUnwrap(rig.sink.inserted.first), try XCTUnwrap(try rig.history.fetch(id: XCTUnwrap(id))))
    }

    func testTheControllerPastesTheExpansionOnceAndKeepsWhatWasSaid() throws {
        let sc = try Self.shortcuts()
        let r = try dictate("Mi firma.", shortcuts: sc)
        XCTAssertEqual(r.pasted, "Un saludo, Ana Ejemplo")
        XCTAssertEqual(r.row.rawResult, "Mi firma.", "lo que oyó el motor no se toca")
        XCTAssertEqual(r.row.result, "Un saludo, Ana Ejemplo")
    }

    func testControlWithoutShortcutsThePhraseIsPastedAsHeard() throws {
        let r = try dictate("Mi firma.", shortcuts: [])
        XCTAssertEqual(r.pasted, "Mi firma.")
    }

    /// La limpieza (aunque cambie el texto) no puede estropear lo que sale de un atajo: se aplica después.
    func testTheCleanerNeverSeesTheExpansion() throws {
        let sc = [VoiceShortcut(trigger: "mi firma", expansion: "Un saludo, Ana Ejemplo")]
        let cleaner = FakeCleaner { text in CleanupResult(text: text.uppercased(), outcome: .model, cleanMs: 1) }
        let r = try dictate("termina con mi firma", shortcuts: sc, cleaner: cleaner)
        XCTAssertEqual(r.pasted, "TERMINA CON MI FIRMA".replacingOccurrences(of: "MI FIRMA", with: "Un saludo, Ana Ejemplo"))
        XCTAssertEqual(cleaner.inputs, ["termina con mi firma"])
    }

    /// «Reintentar» de la Biblioteca también expande el atajo (la fila queda con la expansión, lo oído en `rawResult`).
    func testRetryTranscriptionAlsoExpandsTheShortcut() throws {
        var cfg = DictationController.Config()
        cfg.voiceShortcuts = [VoiceShortcut(trigger: "mi firma", expansion: "Un saludo, Ana Ejemplo")]
        let t = FakeTranscriber(texts: ["Mi firma."]); t.shouldFail = true
        let rig = try GestureRig(transcriber: t, config: cfg)
        var id: String?
        rig.controller.onResult = { id = $0.id }
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        let row = try XCTUnwrap(try rig.history.fetch(id: XCTUnwrap(id)))
        XCTAssertTrue(row.awaitsTranscription)
        t.shouldFail = false
        let done = expectation(description: "retry"); var outcome: RetryOutcome?
        rig.controller.retryTranscription(id: row.id) { outcome = $0; done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(outcome, .done("Un saludo, Ana Ejemplo"))
        let now = try XCTUnwrap(try rig.history.fetch(id: row.id))
        XCTAssertEqual(now.result, "Un saludo, Ana Ejemplo"); XCTAssertEqual(now.rawResult, "Mi firma.")
    }

    /// Lo que se guarda en Diccionario llega al controlador sin reiniciar la app (`SettingsApplier`).
    func testSettingsApplierHandsTheShortcutsToTheController() throws {
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["x"]), config: DictationController.Config())
        var s = Settings(); s.voiceShortcuts = try Self.shortcuts()
        SettingsApplier.apply(s, to: rig.controller, cleaner: nil, cleanerAvailable: false)
        XCTAssertEqual(rig.controller.config.voiceShortcuts, s.voiceShortcuts)
        s.voiceShortcuts = []
        SettingsApplier.apply(s, to: rig.controller, cleaner: nil, cleanerAvailable: false)
        XCTAssertTrue(rig.controller.config.voiceShortcuts.isEmpty, "quitarlos los quita")
    }

    // MARK: ajustes y pantalla

    func testSettingsRoundTripKeepsShortcutsAndPasteLastAndUnknownKeys() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shortcuts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        try Data(#"{"version":1,"claveDesconocida":{"a":1}}"#.utf8).write(to: url)
        var s = Settings()
        s.voiceShortcuts = try Self.shortcuts()
        s.pasteLast = PasteLastSetting(enabled: false, key: ShortcutKey(keyCode: 0, mods: [.control, .option]))
        try SettingsStore.saveMerging(s, to: url)
        let back = SettingsStore.load(from: url)
        XCTAssertEqual(back.settings.voiceShortcuts, s.voiceShortcuts)
        XCTAssertEqual(back.settings.pasteLast, s.pasteLast)
        XCTAssertTrue(back.issues.isEmpty, "\(back.issues)")
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        XCTAssertNotNil(root?["claveDesconocida"], "lo desconocido sobrevive")
        XCTAssertEqual(Settings().pasteLast, PasteLastSetting(), "de fábrica: encendido y ⌃⇧V")
        XCTAssertEqual(Settings().pasteLast.key.displayName, "⌃⇧V")
    }

    func testABrokenShortcutIsDroppedAndTheRestLoad() throws {
        let json = #"{"version":1,"voiceShortcuts":[{"id":"a","trigger":"mi firma","expansion":"X"},{"trigger":"","expansion":"Y"},{"trigger":"b"},7],"shortcuts":{"pasteLast":{"enabled":true,"keyCode":999,"modifiers":3}}}"#
        let l = SettingsStore.parse(Data(json.utf8))
        XCTAssertEqual(l.settings.voiceShortcuts.map(\.trigger), ["mi firma"])
        XCTAssertEqual(l.settings.pasteLast.key, .factory, "una tecla que no se entiende deja la de fábrica")
        XCTAssertEqual(l.issues.count, 4)
    }

    func testTheDictionaryModelAddsEditsDeletesAndUndoes() {
        let (access, box) = SettingsAccess.inMemory()
        let m = VoiceShortcutsModel(settings: access)
        XCTAssertEqual(m.add(trigger: "  ", expansion: "x"), .emptyTrigger)
        XCTAssertEqual(m.add(trigger: "mi firma", expansion: "  "), .emptyExpansion)
        XCTAssertNil(m.add(trigger: " Mi Firma ", expansion: "Un saludo"))
        XCTAssertEqual(m.add(trigger: "mi FIRMA", expansion: "otro"), .duplicate("mi FIRMA"), "sin distinguir mayúsculas ni acentos")
        XCTAssertEqual(m.add(trigger: "mi dirección", expansion: "a"), nil)
        XCTAssertEqual(box.settings.voiceShortcuts.map(\.trigger), ["mi dirección", "Mi Firma"], "los nuevos, arriba")
        let id = m.shortcuts[1].id
        XCTAssertEqual(m.edit(id: id, trigger: "mi direccion", expansion: "b"), .duplicate("mi direccion"))
        XCTAssertNil(m.edit(id: id, trigger: "mi firma larga", expansion: "Un saludo largo"))
        XCTAssertNil(m.delete(id: id))
        XCTAssertEqual(m.count, 1)
        m.undoDelete()
        XCTAssertEqual(box.settings.voiceShortcuts.map(\.trigger), ["mi dirección", "mi firma larga"])
        XCTAssertEqual(box.settings.voiceShortcuts.last?.expansion, "Un saludo largo")
    }

    func testAShortcutThatCannotBeSavedSaysSo() {
        let access = SettingsAccess(read: { Settings() }, update: { _ in throw CocoaError(.fileWriteOutOfSpace) })
        XCTAssertEqual(VoiceShortcutsModel(settings: access).add(trigger: "a", expansion: "b"), .saveFailed)
    }
}
