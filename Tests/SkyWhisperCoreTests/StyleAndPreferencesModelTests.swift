import XCTest
@testable import SkyWhisperCore

/// W2 · StyleModel y PreferencesModel.
final class StyleAndPreferencesModelTests: XCTestCase {
    private let wm = "Instrucción inventada importada: limpia el texto."

    private func style(_ s: Settings = Settings(), wm: String? = nil) -> (StyleModel, SettingsAccess.Box) {
        let (a, b) = SettingsAccess.inMemory(s)
        return (StyleModel(settings: a, importedPrompt: { wm }, saveDelay: 0.05), b)
    }

    func testFactoryIsStoredEmptyAndShownAsFactory() {
        let (m, box) = style()
        XCTAssertEqual(m.source, .factory); XCTAssertEqual(m.draft, CleanupInstruction.default)
        XCTAssertEqual(m.statusText, "Es la de fábrica de SkyWhisper.")
        XCTAssertFalse(m.canResetToFactory, "el botón de la que ya está puesta sale desactivado")
        m.edit("Mi instrucción"); m.flush()
        XCTAssertEqual(box.settings.cleanupPrompt, "Mi instrucción"); XCTAssertEqual(m.source, .user)
        XCTAssertEqual(m.statusText, "La has cambiado tú. Se guarda sola.")
        m.resetToFactory()
        XCTAssertEqual(box.settings.cleanupPrompt, "", "volver a la de fábrica guarda vacío")
        XCTAssertEqual(m.source, .factory)
    }

    func testEditingSavesAloneAfterAPause() {
        let (m, box) = style()
        m.edit("a"); m.edit("ab")
        XCTAssertEqual(box.saves, 0, "no escribe en cada pulsación")
        let e = expectation(description: "guarda sola"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { e.fulfill() }
        wait(for: [e], timeout: 2)
        XCTAssertEqual(box.settings.cleanupPrompt, "ab"); XCTAssertEqual(box.saves, 1)
    }

    func testImportedPromptIsOfferedNotActivatedAndReplacingAUserOneOffersUndo() {
        var s = Settings(); s.cleanupPrompt = "La mía"
        let (m, box) = style(s, wm: wm)
        XCTAssertTrue(m.canUseImported); XCTAssertEqual(m.source, .user)
        m.useImported()
        XCTAssertEqual(box.settings.cleanupPrompt, wm); XCTAssertEqual(m.source, .imported)
        XCTAssertEqual(m.statusText, "Es la que usabas en otra app. Se guarda sola."); XCTAssertFalse(m.canUseImported)
        XCTAssertEqual(m.undoMessage, "Ahora usas la instrucción importada.")
        m.undoReplace()
        XCTAssertEqual(box.settings.cleanupPrompt, "La mía"); XCTAssertEqual(m.draft, "La mía"); XCTAssertNil(m.undoMessage)
    }

    func testReplacingTheFactoryOrImportedOneHasNoUndoBanner() {
        let (m, _) = style(wm: wm)
        m.useImported()
        XCTAssertNil(m.undoMessage, "la de fábrica no se pierde: no hace falta deshacer")
        m.resetToFactory(); XCTAssertNil(m.undoMessage)
    }

    func testNoImportedPromptMeansNoButton() {
        let (m, _) = style()
        XCTAssertFalse(m.importedAvailable); XCTAssertFalse(m.canUseImported)
        m.useImported(); XCTAssertEqual(m.source, .factory)
    }

    func testCleanupOffDisablesEditorAndButtonsAndExampleShowsRaw() {
        var s = Settings(); s.cleanupPrompt = "La mía"
        let (m, box) = style(s, wm: wm)
        m.setCleanupEnabled(false)
        XCTAssertFalse(box.settings.cleanupEnabled); XCTAssertFalse(m.editorEnabled)
        XCTAssertFalse(m.canUseImported); XCTAssertFalse(m.canResetToFactory)
        XCTAssertEqual(m.examplePasteResult, m.exampleSaidPlain, "apagada, se pega tal cual")
        m.setCleanupEnabled(true); XCTAssertEqual(m.examplePasteResult, StyleModel.examplePasted)
        XCTAssertEqual(box.settings.cleanupPrompt, "La mía", "apagar y encender no pierde la instrucción")
    }

    func testLanguage() {
        let (m, box) = style()
        XCTAssertEqual(m.languageName, "Automático")
        m.setLanguage("it"); XCTAssertEqual(box.settings.language, "it"); XCTAssertEqual(m.languageName, "Italiano")
        m.setLanguage("xx-inventado"); XCTAssertEqual(box.settings.language, "it", "un código fuera de la lista no se guarda")
        XCTAssertEqual(StyleModel.languages.first?.code, "auto")
    }

    // MARK: Ajustes

    func testHotkeyChoiceWritesTheRightCodesAndNothingElse() {
        var s = Settings(); s.hotkey = HotkeySetting(keyCode: 54, deviceMask: 0x10); s.vocabulary = ["a", "b"]
        let (a, box) = SettingsAccess.inMemory(s)
        let p = PreferencesModel(settings: a, paths: AppPaths(root: URL(fileURLWithPath: "/tmp/x")))
        XCTAssertEqual(p.choice, .rightCommand)
        p.choose(.rightOption)
        XCTAssertEqual(box.settings.hotkey, HotkeySetting(keyCode: 61, deviceMask: 0x40)); XCTAssertEqual(p.choice, .rightOption)
        XCTAssertEqual(box.settings.vocabulary, ["a", "b"])
        p.choose(.rightCommand)
        XCTAssertEqual(box.settings.hotkey, HotkeySetting(keyCode: 54, deviceMask: 0x10))
        XCTAssertEqual(HotkeyChoice.title(for: HotkeySetting(keyCode: 99, deviceMask: 1)), "Tecla 99")
    }

    func testMicrophoneAndFooter() {
        let (a, _) = SettingsAccess.inMemory()
        let paths = AppPaths(root: URL(fileURLWithPath: "/tmp/x"))
        let none = PreferencesModel(settings: a, paths: paths, microphoneName: { nil })
        XCTAssertEqual(none.microphoneLabel, "Ninguno"); XCTAssertFalse(none.hasMicrophone)
        let some = PreferencesModel(settings: a, paths: paths, microphoneName: { "Auriculares inventados" })
        XCTAssertEqual(some.microphoneLabel, "Auriculares inventados")
        XCTAssertEqual(some.footer, "Transcribe Whisper large-v3 turbo y limpia Qwen3 4B, los dos aquí, en esta Mac.")
    }

    // MARK: criterio W2 — escribir un ajuste conserva el diccionario y las claves desconocidas

    /// Con `SettingsStore` (que solo conoce sus claves). La versión con claves desconocidas y el escritor real (`SettingsController`) llega al integrar a W1.
    func testHotkeyChangeKeepsBigDictionaryOnDisk() throws {
        let dir = try makeTempDir("prefs"); let url = dir.appendingPathComponent("settings.json")
        var s = Settings()
        s.vocabulary = (1...61).map { "palabra\($0)" }
        s.replacements = (1...44).map { Replacement(id: "id-\($0)", original: "dice \($0)", with: "escribe \($0)") }
        try SettingsStore.save(s, to: url)
        let access = SettingsAccess(read: { SettingsStore.load(from: url).settings },
                                    update: { change in var x = SettingsStore.load(from: url).settings; change(&x); try SettingsStore.save(x, to: url) })
        let p = PreferencesModel(settings: access, paths: AppPaths(root: dir))
        p.choose(.rightCommand)
        let back = SettingsStore.load(from: url)
        XCTAssertEqual(back.settings.vocabulary.count, 61); XCTAssertEqual(back.settings.replacements.count, 44)
        XCTAssertEqual(back.settings.hotkey, HotkeySetting(keyCode: 54, deviceMask: 0x10)); XCTAssertTrue(back.issues.isEmpty)
    }
}

final class StyleModelReloadTests: XCTestCase {
    /// Un aviso de ajustes (la propia escritura) no pisa lo que se está tecleando, ni siquiera un editor en blanco.
    func testReloadDoesNotOverwriteWhatIsBeingTyped() {
        let (a, _) = SettingsAccess.inMemory()
        let m = StyleModel(settings: a, saveDelay: 5)
        m.edit("")                      // el editor en blanco: se guardaría como «de fábrica» (vacío)
        m.reload()
        XCTAssertEqual(m.draft, "", "mientras hay un guardado pendiente no se repone el editor")
        m.edit("Borrador a medias"); m.flush(); m.reload()
        XCTAssertEqual(m.draft, "Borrador a medias")
    }

    func testReloadPicksUpAnExternalChange() {
        let (a, box) = SettingsAccess.inMemory()
        let m = StyleModel(settings: a)
        box.settings.cleanupPrompt = "Cambiada desde fuera"; box.settings.language = "fr"
        m.reload()
        XCTAssertEqual(m.draft, "Cambiada desde fuera"); XCTAssertEqual(m.language, "fr")
    }

    // MARK: (c) · «Aprender de mis correcciones»

    func testLearnSwitchIsOnByFactoryPersistsAndReloads() {
        let (a, box) = SettingsAccess.inMemory()
        let p = PreferencesModel(settings: a, paths: AppPaths(root: URL(fileURLWithPath: "/tmp/x")))
        XCTAssertTrue(p.learnFromCorrections, "encendido de fábrica")
        p.setLearnFromCorrections(false)
        XCTAssertFalse(box.settings.learnFromCorrections); XCTAssertFalse(p.learnFromCorrections)
        box.settings.learnFromCorrections = true; p.reload()
        XCTAssertTrue(p.learnFromCorrections)
        XCTAssertEqual(PreferencesModel.learnTitle, "Aprender de mis correcciones")
    }
}
