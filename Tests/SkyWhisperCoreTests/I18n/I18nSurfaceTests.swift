import XCTest
@testable import SkyWhisperCore

/// Cada superficie de texto migrada (motor, teclas, Diccionario, Ajustes, avisos de datos, píldora, F3a y F3b) en es, it y en.
/// Dentro de XCTest el idioma por omisión es español (las pruebas viejas siguen comparando español); aquí se pide cada idioma con `withLanguage`.
final class I18nSurfaceTests: XCTestCase {
    private let langs = ["es", "it", "en"]

    /// Un texto de la interfaz bien resuelto: no vacío y sin las marcas de «falta la clave».
    private func ok(_ s: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(s.trimmingCharacters(in: .whitespaces).isEmpty, "\(what): vacío", file: file, line: line)
        XCTAssertFalse(s.contains("⟦"), "\(what): falta la clave → \(s)", file: file, line: line)
    }

    // MARK: motor

    func testEngineStatusMessagesInThreeLanguages() {
        let all: [EngineStatus] = [.preparing, .ready, .restarting(.stuck), .restarting(.died), .down(.died), .down(.stuck), .down(.missingHelper),
                                   .down(.missingModel), .down(.tooManyRestarts), .down(.failing), .down(.tampered)]
        var seen: [String: Set<String>] = [:]
        for l in langs { L10n.withLanguage(l) {
            for s in all { ok(s.message, "\(l) message \(s)"); ok(s.short, "\(l) short \(s)"); seen[l, default: []].insert(s.message) }
            XCTAssertNotNil(EngineStatus.restarting(.died).pillNote); ok(EngineStatus.restarting(.died).pillNote ?? "", "\(l) pillNote")
        } }
        XCTAssertEqual(seen["es"]?.count, all.count - 0 - 0, "once estados, once frases (cada una distinta) en español")
        XCTAssertTrue(seen["it"]!.isDisjoint(with: seen["es"]!), "el italiano no repite ninguna frase del español")
        XCTAssertTrue(seen["en"]!.isDisjoint(with: seen["es"]!), "el inglés no repite ninguna frase del español")
        XCTAssertEqual(EngineStatus.down(.missingModel).message, "Falta el modelo de voz", "el español sigue igual que hoy")
        XCTAssertEqual(L10n.withLanguage("it") { EngineStatus.down(.missingModel).message }, "Manca il modello vocale")
        XCTAssertEqual(L10n.withLanguage("en") { EngineStatus.preparing.short }, "Preparing…")
    }

    func testEngineErrorsAndTranscriptionFailure() {
        let errors: [EngineError] = [.launchFailed("x"), .notRunning, .died, .timeout(op: "t"), .tooManyRestarts, .remote(code: "filenotfounderror"), .remote(code: "hfvalidation"), .badResponse, .sealBroken]
        for l in langs { L10n.withLanguage(l) { for e in errors { ok(e.userMessage, "\(l) \(e)"); ok(TranscriptionFailure.message(for: e), "\(l) failure") } } }
        XCTAssertEqual(TranscriptionFailure.message(for: EngineError.died), "El motor se cerró. Audio guardado: reintenta en la Biblioteca")
        XCTAssertEqual(L10n.withLanguage("it") { TranscriptionFailure.message(for: EngineError.died) }, "Il motore si è chiuso. Audio salvato: riprova dalla Libreria")
        XCTAssertEqual(L10n.withLanguage("en") { TranscriptionFailure.message(for: EngineError.died) }, "The engine quit. Audio saved: retry from the Library")
    }

    // MARK: teclas (T6: el símbolo no se traduce, solo la palabra)

    func testHotkeyNamesTranslateOnlyTheWord() {
        XCTAssertEqual(HotkeySetting.rightCommand.displayName, "⌘ derecho")
        XCTAssertEqual(L10n.withLanguage("it") { HotkeySetting.rightCommand.displayName }, "⌘ destro")
        XCTAssertEqual(L10n.withLanguage("en") { HotkeySetting.rightCommand.displayName }, "⌘ right")
        XCTAssertEqual(L10n.withLanguage("it") { HotkeySetting.rightOption.displayName }, "⌥ destro")
        XCTAssertEqual(L10n.withLanguage("it") { HotkeySetting(keyCode: 55, deviceMask: 0x8).displayName }, "⌘ sinistro")
        for l in langs { L10n.withLanguage(l) {
            XCTAssertEqual(HotkeySetting(keyCode: 63, deviceMask: 0x800000).displayName, "fn")
            XCTAssertEqual(HotkeySetting(keyCode: 96, deviceMask: 0).displayName, "F5")
            ok(HotkeySetting(keyCode: 1, deviceMask: 1).displayName, "\(l) tu tecla")
            ok(HotkeyChoice.title(for: HotkeySetting(keyCode: 12, deviceMask: 1)), "\(l) tecla suelta")
            ok(HotkeyCapture.rejectionLetter, "\(l) letra"); ok(HotkeyCapture.rejectionCapsLock, "\(l) bloq")
            for k in [HotkeySetting.rightCommand, HotkeySetting(keyCode: 63, deviceMask: 0x800000), HotkeySetting(keyCode: 55, deviceMask: 0x8), HotkeySetting(keyCode: 122, deviceMask: 0)] {
                let advice = HotkeyCapture.advice(for: k); XCTAssertFalse(advice.isEmpty, "\(l) \(k)"); advice.forEach { ok($0, "\(l) aviso") }
            }
        } }
        XCTAssertEqual(HotkeyChoice.title(for: HotkeySetting(keyCode: 12, deviceMask: 1)), "Tecla 12")
        XCTAssertEqual(L10n.withLanguage("it") { HotkeyChoice.title(for: HotkeySetting(keyCode: 12, deviceMask: 1)) }, "Tasto 12")
    }

    // MARK: Diccionario

    private func dictionary(words: Int, reps: Int) -> DictionaryModel {
        var s = Settings(); s.vocabulary = (0..<words).map { "palabra\($0)" }
        s.replacements = (0..<reps).map { Replacement(original: "o\($0)", with: "w\($0)") }
        return DictionaryModel(settings: SettingsAccess.inMemory(s).access, issues: { [] })
    }

    func testDictionaryCountsPluralInThreeLanguages() {
        XCTAssertEqual(dictionary(words: 1, reps: 2).counts, "1 palabra y 2 reemplazos")
        XCTAssertEqual(L10n.withLanguage("it") { dictionary(words: 1, reps: 2).counts }, "1 parola e 2 sostituzioni")
        XCTAssertEqual(L10n.withLanguage("it") { dictionary(words: 3, reps: 1).counts }, "3 parole e 1 sostituzione")
        XCTAssertEqual(L10n.withLanguage("en") { dictionary(words: 1, reps: 1).counts }, "1 word and 1 replacement")
        XCTAssertEqual(L10n.withLanguage("en") { dictionary(words: 1038, reps: 0).counts }, "1,038 words and 0 replacements", "el número agrupado del idioma")
        XCTAssertEqual(dictionary(words: 1038, reps: 0).counts, "1.038 palabras y 0 reemplazos")
    }

    func testDictionaryErrorsQuotaAndWarnings() {
        let errors: [DictionaryError] = [.emptyWord, .emptyOriginal, .emptyReplacement, .duplicate("Brisal"), .saveFailed]
        for l in langs { L10n.withLanguage(l) {
            for e in errors { ok(e.message, "\(l) \(e)") }
            ok(DictionaryQuota(used: 90, limit: 100, outside: []).sentence, "\(l) cupo cabe")
            ok(DictionaryQuota(used: 120, limit: 100, outside: ["a", "b"]).sentence, "\(l) cupo fuera")
            for r in ["missing_id", "missing_original", "missing_with", "not_object", "otra"] {
                ok(DictionaryModel.warning(for: .replacementDropped(index: 2, reason: r)) ?? "", "\(l) aviso \(r)")
            }
            ok(DictionaryModel.warning(for: .vocabularyEntryDropped(index: 0)) ?? "", "\(l) aviso palabra")
        } }
        XCTAssertEqual(L10n.withLanguage("it") { DictionaryError.duplicate("Brisal").message }, "«Brisal» è già nell'elenco.")
        XCTAssertEqual(L10n.withLanguage("en") { DictionaryError.emptyWord.message }, "Type the word.")
        XCTAssertEqual(DictionaryQuota(used: 90, limit: 100, outside: []).sentence, "Le caben todas al motor: usan 90 de las 100 piezas de palabra que admite.")
        XCTAssertEqual(L10n.withLanguage("it") { DictionaryQuota(used: 120, limit: 100, outside: ["a", "b"]).sentence },
                       "Restano fuori 2, quelle che dici meno (con il bordo a puntini): il motore contiene 100 pezzi di parola e queste ne usano 120.")
    }

    func testLearnedNoteUsesTheDateOfTheLanguage() {
        var s = Settings(); s.vocabulary = ["Scalas"]
        s.learned = [LearnedEntry(word: "Scalas", from: "esca las", addedWord: true, date: Date(timeIntervalSince1970: 1_797_000_000))]   // 2026-12-11
        let m = DictionaryModel(settings: SettingsAccess.inMemory(s).access, issues: { [] })
        let es = m.learnedNote(word: "Scalas") ?? "", it = L10n.withLanguage("it") { m.learnedNote(word: "Scalas") ?? "" }, en = L10n.withLanguage("en") { m.learnedNote(word: "Scalas") ?? "" }
        XCTAssertTrue(es.hasPrefix("Aprendida el ") && es.hasSuffix("de «esca las»"), es)
        XCTAssertTrue(it.hasPrefix("Imparata il ") && it.hasSuffix("da «esca las»"), it)
        XCTAssertTrue(en.hasPrefix("Learned on ") && en.hasSuffix("from “esca las”"), en)
        XCTAssertTrue(en.contains("Dec"), "el mes en inglés: \(en)"); XCTAssertTrue(es.contains("dic"), "el mes en español: \(es)")
    }

    // MARK: Ajustes

    func testRetentionTitlesAndCaptureLimitsPlural() {
        XCTAssertEqual(AudioRetention.days30.title, "30 días")
        XCTAssertEqual(L10n.withLanguage("it") { AudioRetention.days30.title }, "30 giorni")
        XCTAssertEqual(L10n.withLanguage("en") { AudioRetention.never.title }, "Never")
        XCTAssertEqual(DurationLimit.warning(remainingSec: 60), "Queda 1 minuto de grabación")
        XCTAssertEqual(DurationLimit.warning(remainingSec: 120), "Quedan 2 minutos de grabación")
        XCTAssertEqual(DurationLimit.warning(remainingSec: 30), "Quedan 30 segundos de grabación")
        XCTAssertEqual(L10n.withLanguage("it") { DurationLimit.warning(remainingSec: 60) }, "Resta 1 minuto di registrazione")
        XCTAssertEqual(L10n.withLanguage("it") { DurationLimit.warning(remainingSec: 120) }, "Restano 2 minuti di registrazione")
        XCTAssertEqual(L10n.withLanguage("en") { DurationLimit.warning(remainingSec: 60) }, "1 minute of recording left")
        XCTAssertEqual(L10n.withLanguage("en") { DurationLimit.reached(maxSec: 600) }, "Limit of 10 minutes reached: transcribing what was recorded")
        XCTAssertEqual(DurationLimit.reached(maxSec: 600), "Límite de 10 minutos: transcribo lo grabado")
        for l in langs { L10n.withLanguage(l) { ok(DiskFull.truncatedMessage, "\(l) disco") } }
    }

    func testSettingsStaticTextsAndFooter() {
        for l in langs { L10n.withLanguage(l) {
            ok(PreferencesModel.learnTitle, "\(l) learnTitle"); ok(PreferencesModel.learnHelp, "\(l) learnHelp"); ok(PreferencesModel.microphoneHelp, "\(l) micHelp")
            ok(PreferencesModel.noMicrophoneWarning, "\(l) noMic"); ok(PreferencesModel.coexistenceNote, "\(l) coexistence"); ok(LaunchAtLoginModel.approvalText, "\(l) approval")
        } }
        XCTAssertEqual(PreferencesModel.learnTitle, "Aprender de mis correcciones")
        XCTAssertEqual(L10n.withLanguage("it") { PreferencesModel.learnTitle }, "Impara dalle mie correzioni")
        XCTAssertEqual(L10n.withLanguage("it") { LaunchAtLoginModel.approvalText }, "macOS lo tiene bloccato finché non lo approvi in Impostazioni di Sistema › Generali › Elementi login.")
    }

    func testSettingsFileNoticesSpeakTheLanguage() throws {
        func notice(_ lang: String) throws -> String {
            let dir = try makeTempDir("i18n-set-\(lang)"); let url = dir.appendingPathComponent("settings.json")
            try Data("{esto no es json".utf8).write(to: url)
            let n = NoticeCenter()
            L10n.withLanguage(lang) { _ = SettingsController(url: url, notices: n) }
            return try XCTUnwrap(n.items.first { $0.key == "settings.recovered" }).message
        }
        XCTAssertTrue(try notice("es").hasPrefix("El archivo de tus ajustes estaba dañado"))
        XCTAssertTrue(try notice("it").hasPrefix("Il file delle tue impostazioni era danneggiato"))
        XCTAssertTrue(try notice("en").hasPrefix("Your settings file was damaged"))
    }

    // MARK: píldora, F3a y F3b

    func testPillTextsPluralAndPace() {
        XCTAssertEqual(PillTexts.pasted(words: 1, wpm: nil), "1 palabra")
        XCTAssertEqual(PillTexts.pasted(words: 38, wpm: 142), "38 palabras · 142 ppm")
        XCTAssertEqual(L10n.withLanguage("it") { PillTexts.pasted(words: 1, wpm: nil) }, "1 parola")
        XCTAssertEqual(L10n.withLanguage("it") { PillTexts.pasted(words: 38, wpm: 142) }, "38 parole · 142 par./min")
        XCTAssertEqual(L10n.withLanguage("en") { PillTexts.pasted(words: 38, wpm: 142) }, "38 words · 142 wpm")
        XCTAssertEqual(L10n.withLanguage("en") { PillTexts.pasted(words: 1200, wpm: nil) }, "1,200 words")
    }

    func testF3aAndF3bTextsExistInThreeLanguages() {
        for l in langs { L10n.withLanguage(l) {
            let v = [VoiceShortcutsText.tabTitle, VoiceShortcutsText.help, VoiceShortcutsText.emptyTitle, VoiceShortcutsText.emptyText, VoiceShortcutsText.triggerLabel,
                     VoiceShortcutsText.expansionLabel, VoiceShortcutsText.triggerHint, VoiceShortcutsText.expansionHint, VoiceShortcutsText.add, VoiceShortcutsText.edit,
                     VoiceShortcutsText.delete, VoiceShortcutsText.save, VoiceShortcutsText.cancel, VoiceShortcutsText.emptyTrigger, VoiceShortcutsText.emptyExpansion,
                     VoiceShortcutsText.duplicate("mi firma"), VoiceShortcutsText.saveFailed, VoiceShortcutsText.errorLabel("x"), VoiceShortcutsText.deleted("mi firma")]
            let p = [PasteLastText.title, PasteLastText.help, PasteLastText.listening, PasteLastText.listeningChip, PasteLastText.noShortcut, PasteLastText.change,
                     PasteLastText.turnOff, PasteLastText.cancel, PasteLastText.current("⌃⇧V"), PasteLastText.restore("⌃⇧V"), PasteLastText.saveFailed, PasteLastText.noHistory,
                     PasteLastText.rejectionKey, PasteLastText.rejectionNoModifier, PasteLastText.rejectionReserved("⌘Q"), PasteLastText.rejectionDictation("⌘ derecho"),
                     PasteLastText.unknownKey(7)]
            var c = [CategoryStyleTexts.heading, CategoryStyleTexts.intro, CategoryStyleTexts.emptyHelp, CategoryStyleTexts.customHelp, CategoryStyleTexts.useGeneral,
                     CategoryStyleTexts.exampleButton, CategoryStyleTexts.endingTitle, PrivacyTexts.privateTitle, PrivacyTexts.privateHelp, PrivacyTexts.contextTitle, PrivacyTexts.contextHelp]
            for cat in StyleCategory.allCases { c += [CategoryStyleTexts.title(cat), CategoryStyleTexts.apps(cat), CategoryStyleTexts.example(cat)] }
            for e in [StyleEnding.asModel, .none, .always] { c.append(CategoryStyleTexts.endingName(e)) }
            for (i, s) in (v + p + c).enumerated() { ok(s, "\(l) F3 #\(i)") }
        } }
        XCTAssertEqual(VoiceShortcutsText.tabTitle, "Atajos de voz"); XCTAssertEqual(VoiceShortcutsText.duplicate("mi firma"), "Ya tienes un atajo para «mi firma».")
        XCTAssertEqual(L10n.withLanguage("it") { VoiceShortcutsText.tabTitle }, "Scorciatoie vocali")
        XCTAssertEqual(L10n.withLanguage("en") { PasteLastText.title }, "Paste last dictation")
        XCTAssertTrue(L10n.withLanguage("it") { CategoryStyleTexts.example(.email) }.hasPrefix("Inizia con un saluto («Ciao,»"))
        XCTAssertTrue(L10n.withLanguage("en") { CategoryStyleTexts.example(.email) }.hasPrefix("Start with a greeting (“Hi,”"))
        XCTAssertEqual(CategoryStyleTexts.apps(.email), "Mail, Outlook", "los nombres de las apps no se traducen")
    }

    // MARK: fechas y números

    func testNumbersAndDatesFollowTheLanguage() {
        XCTAssertEqual(Spanish.group(1038), "1.038")
        XCTAssertEqual(L10n.withLanguage("it") { Spanish.group(1038) }, "1.038")
        XCTAssertEqual(L10n.withLanguage("en") { Spanish.group(1038) }, "1,038")
        XCTAssertEqual(AudioStorageModel.size(1_572_864), "1,5 MB")
        XCTAssertEqual(L10n.withLanguage("en") { AudioStorageModel.size(1_572_864) }, "1.5 MB")
        XCTAssertEqual(L10n.withLanguage("it") { AudioStorageModel.size(3 * 1_073_741_824) }, "3,0 GB")
        XCTAssertEqual(LibraryDateRange.month(year: 2026, month: 9).title, "Septiembre 2026")
        XCTAssertEqual(L10n.withLanguage("it") { LibraryDateRange.month(year: 2026, month: 9).title }, "Settembre 2026")
        XCTAssertEqual(L10n.withLanguage("en") { LibraryDateRange.month(year: 2026, month: 9).title }, "September 2026")
        XCTAssertEqual(L10n.withLanguage("it") { LibraryDateRange.yesterday.title }, "Ieri")
        XCTAssertEqual(L10n.withLanguage("en") { LibraryDateRange.last7.title }, "Last 7 days")
        XCTAssertEqual(LibraryDateRange.last30.title, "Últimos 30 días")
    }
}
