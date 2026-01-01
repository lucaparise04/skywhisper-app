import XCTest
@testable import SkyWhisperCore

/// Estilo, Biblioteca (lista y ficha), sus formatos y los avisos del dictado en es, it y en.
/// Dentro de XCTest el idioma por omisión es español; aquí se pide cada idioma con `withLanguage`.
final class I18nPhase3bTests: XCTestCase {
    private let langs = ["es", "it", "en"]
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
    private func plain(_ s: String) -> String { s.replacingOccurrences(of: "\u{202F}", with: " ") }
    private func ok(_ s: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(s.trimmingCharacters(in: .whitespaces).isEmpty, "\(what): vacío", file: file, line: line)
        XCTAssertFalse(s.contains("⟦"), "\(what): falta la clave → \(s)", file: file, line: line)
    }

    // MARK: Estilo

    private func style(source: String = "factory") -> StyleModel {
        let (access, _) = SettingsAccess.inMemory(Settings())
        switch source {
        case "imported": return StyleModel(settings: access, importedPrompt: { "instrucción anterior" }).also { $0.edit("instrucción anterior"); $0.flush() }
        case "user": return StyleModel(settings: access).also { $0.edit("la mía"); $0.flush() }
        default: return StyleModel(settings: access)
        }
    }

    func testStyleStatusLinesInThreeLanguages() {
        XCTAssertEqual(style().statusText, "Es la de fábrica de SkyWhisper.", "en español, igual que hoy")
        XCTAssertEqual(style(source: "user").statusText, "La has cambiado tú. Se guarda sola.")
        XCTAssertEqual(style(source: "imported").statusText, "Es la que usabas en otra app. Se guarda sola.")
        XCTAssertEqual(L10n.withLanguage("it") { style().statusText }, "È quella di fabbrica di SkyWhisper.")
        XCTAssertEqual(L10n.withLanguage("en") { style(source: "user").statusText }, "You changed it. It saves itself.")
        for l in langs { L10n.withLanguage(l) {
            for k in ["style.subtitle", "style.instruction.heading", "style.instruction.sent", "style.cleanup.title", "style.cleanup.subtitle", "style.cleanup.missing", "style.said",
                      "style.pasted", "style.slow", "style.useImported", "style.resetFactory", "style.names.title", "style.names.subtitle", "style.keepLast.title",
                      "style.keepLast.subtitle", "style.banner.imported", "style.banner.factory"] { ok(L(k), "\(l) \(k)") }
        } }
    }

    /// El ejemplo «Dices → Se pega» sale entero en cada idioma, con las mismas 6 piezas y lo tachado donde toca.
    func testStyleExampleIsCompleteInEachLanguage() {
        for l in langs { L10n.withLanguage(l) {
            let said = StyleModel.exampleSaid
            XCTAssertEqual(said.map(\.removed), [true, false, true, false, true, false], l)
            for s in said { ok(s.text, "\(l) ejemplo"); if s.removed { XCTAssertEqual(s.text, s.text.trimmingCharacters(in: .whitespaces), "\(l): el espacio no va dentro de la raya") } }
            ok(StyleModel.examplePasted, "\(l) resultado")
            XCTAssertNotEqual(said.map(\.text).joined(), StyleModel.examplePasted, l)
        } }
        XCTAssertEqual(StyleModel.exampleSaid.map(\.text).joined(), "eh, bueno, dile a Marta que, que la reunión pasa al jueves, o sea, a las diez")
        XCTAssertEqual(L10n.withLanguage("it") { StyleModel.examplePasted }, "Dì a Marta che la riunione è spostata a giovedì alle dieci.")
    }

    /// La lista de idiomas del menú sigue el idioma de la interfaz, con «Automático» primero.
    func testStyleLanguageListFollowsTheInterfaceLanguage() {
        XCTAssertEqual(StyleModel.languages.first, LanguageOption(code: "auto", name: "Automático"))
        XCTAssertEqual(StyleModel.languages.first { $0.code == "it" }?.name, "Italiano")
        XCTAssertEqual(L10n.withLanguage("en") { StyleModel.languages.map(\.name).prefix(4).joined(separator: ",") }, "Automatic,Spanish,Italian,English")
        XCTAssertEqual(L10n.withLanguage("it") { StyleModel.languages.map(\.name).prefix(4).joined(separator: ",") }, "Automatico,Spagnolo,Italiano,Inglese")
        XCTAssertEqual(StyleModel.languages.count, 17)
        XCTAssertEqual(L10n.withLanguage("it") { StyleModel.languageDisplayName("de") }, "Tedesco")
    }

    /// El banner de «Deshacer» sale en el idioma de quien lo ve.
    func testStyleBannerFollowsTheLanguage() {
        for (l, text) in [("es", "Has vuelto a la instrucción de fábrica."), ("it", "Hai ripristinato l'istruzione di fabbrica."), ("en", "You're back to the factory instruction.")] {
            let m: StyleModel = L10n.withLanguage(l) { let m = style(source: "user"); m.resetToFactory(); return m }
            XCTAssertEqual(m.undoMessage, text, l)
        }
    }

    // MARK: Biblioteca

    private func format() -> LibraryFormat { LibraryFormat(calendar: utc, now: { self.date("2026-12-16T15:00:00Z") }, region: Locale(identifier: "es_ES")) }

    func testLibraryDayTitlesAndWhenInThreeLanguages() {
        let today = date("2026-12-16T13:41:00Z"), yesterday = date("2026-12-15T09:05:00Z"), older = date("2026-09-11T13:41:00Z"), old = date("2025-09-11T13:41:00Z")
        XCTAssertEqual(format().when(today), "Hoy a las 13:41")
        XCTAssertEqual(format().dayTitle(older), "Viernes 11 de septiembre")
        XCTAssertEqual(format().dayTitle(old), "Jueves 11 de septiembre de 2025")
        XCTAssertEqual(L10n.withLanguage("it") { format().when(today) }, "Oggi, 13:41")
        XCTAssertEqual(L10n.withLanguage("it") { format().dayTitle(yesterday) }, "Ieri")
        XCTAssertEqual(L10n.withLanguage("it") { format().dayTitle(older) }, "Venerdì 11 settembre")
        XCTAssertEqual(L10n.withLanguage("it") { format().dayTitle(old) }, "Giovedì 11 settembre 2025")
        XCTAssertEqual(plain(L10n.withLanguage("en") { format().when(today) }), "Today at 13:41", "la hora sigue a la región (aquí es_ES, 24 h), no al idioma de la app")
        XCTAssertEqual(L10n.withLanguage("en") { format().dayTitle(older) }, "Friday, September 11")
        XCTAssertEqual(L10n.withLanguage("en") { format().dayTitle(old) }, "Thursday, September 11, 2025")
    }

    func testLibraryTimeDurationAndCountsInThreeLanguages() {
        XCTAssertEqual(format().duration(ms: 12_400), "12,4 s"); XCTAssertEqual(format().duration(ms: 65_000), "1 min 05 s")
        XCTAssertEqual(L10n.withLanguage("it") { format().duration(ms: 12_400) }, "12,4 s")
        XCTAssertEqual(L10n.withLanguage("en") { format().duration(ms: 12_400) }, "12.4 s")
        XCTAssertEqual(L10n.withLanguage("en") { format().duration(ms: 125_000) }, "2 min 05 s")
        XCTAssertEqual(format().dictations(1), "1 dictado"); XCTAssertEqual(format().dictations(10_248), "10.248 dictados")
        XCTAssertEqual(L10n.withLanguage("it") { [1, 2, 1038].map { format().dictations($0) } }, ["1 dettatura", "2 dettature", "1.038 dettature"])
        XCTAssertEqual(L10n.withLanguage("en") { [1, 2, 1038].map { format().dictations($0) } }, ["1 dictation", "2 dictations", "1,038 dictations"])
        XCTAssertEqual(L10n.withLanguage("en") { format().count(10_248) }, "10,248")
    }

    func testLibraryOriginsAndNotesInThreeLanguages() {
        let after = date("2026-12-01T10:00:00Z"), before = date("2026-11-01T10:00:00Z")
        for l in langs { L10n.withLanguage(l) {
            for s in ["migrated", "recovered", "recorded"] { ok(format().origin(source: s), "\(l) origen \(s)") }
            ok(format().missingAudioNote(source: "migrated", createdAt: before), "\(l) sin audio, antiguo"); ok(format().missingAudioNote(source: "recorded", createdAt: after), "\(l) sin audio")
            XCTAssertNotEqual(format().missingAudioNote(source: "migrated", createdAt: before), format().missingAudioNote(source: "migrated", createdAt: after), l)
            ok(format().pasteDelay(source: "recovered", timingsJson: nil), "\(l) pegado recuperado"); ok(format().pasteDelay(source: "recorded", timingsJson: nil), "\(l) sin medir")
            ok(format().language(nil), "\(l) idioma desconocido"); ok(LibraryFormat.languageTag(nil), "\(l) etiqueta")
        } }
        XCTAssertEqual(format().origin(source: "recorded"), "Dictado con SkyWhisper")
        XCTAssertEqual(L10n.withLanguage("it") { format().missingAudioNote(source: "migrated", createdAt: before) }, "L'app di origine non salvava l'audio prima del 26 novembre: di questa dettatura resta solo il testo.")
        XCTAssertEqual(L10n.withLanguage("en") { format().language("it") }, "Italian")
        XCTAssertEqual(L10n.withLanguage("it") { format().language("en") }, "Inglese")
        XCTAssertEqual(L10n.withLanguage("it") { LibraryFormat.languageTag(nil) }, "Sconosciuta")
    }

    /// Cada texto de la lista y de la ficha de la Biblioteca existe en los tres idiomas, con sus plurales y argumentos.
    func testLibraryScreenTextsExistInThreeLanguages() {
        let keys = ["library.search.prompt", "library.list.a11y", "library.pick", "library.empty.title", "library.noresults.dates", "library.noresults.hint", "library.noresults.clear",
                    "library.row.pending", "library.row.pending.help", "library.row.pending.a11y", "library.row.silent", "library.row.copyThis", "library.row.retry", "library.row.secure",
                    "library.row.clip.help", "library.row.clip.a11y", "library.row.recovered.help", "library.row.recovered.a11y", "library.editor.a11y", "library.editor.hint.learn",
                    "library.editor.hint.noLearn", "library.saveCorrection", "library.edited.note", "library.edited.revert", "library.retry.note", "library.transcribing", "library.repaste",
                    "library.copyText", "library.fix", "library.fix.hint", "library.pending.unwritten", "library.retry.done", "library.retry.missing", "library.secure.note",
                    "library.destination.unknown", "library.repaste.copied", "library.repaste.failed", "library.fixed.noMore", "library.fixed.dont", "library.said.title", "library.said.copy",
                    "library.said.recovered", "library.said.raw", "library.cleaned.none", "library.data.duration", "library.data.words", "library.data.language", "library.data.pasteDelay",
                    "library.audio.pause", "library.audio.play"]
        for l in langs { L10n.withLanguage(l) {
            for k in keys { ok(L(k), "\(l) \(k)") }
            ok(L("library.empty.body", "⌥ derecho"), "\(l) cuerpo vacío"); XCTAssertTrue(L("library.empty.body", "⌥ X").contains("⌥ X"), l)
            ok(L("library.noresults.query", "marta"), "\(l) sin resultados"); XCTAssertTrue(L("library.noresults.query", "marta").contains("marta"), l)
            ok(L("library.dates.a11y", "Hoy"), "\(l) fechas"); ok(L("library.destination.app", "Notas"), "\(l) destino"); ok(L("library.repaste.done", "Notas"), "\(l) pegado")
            ok(L("library.fixed.name", "mal", "bien"), "\(l) corregí"); ok(L("library.fixed.rectified", "eh"), "\(l) rectificaste"); ok(L("library.learned.one", "Marta"), "\(l) aprendí")
            XCTAssertTrue(L("library.learned.more", "Marta", 3).contains("3"), l)
        } }
    }

    func testLibraryCleanupPluralInThreeLanguages() {
        XCTAssertEqual([1, 5].map { L("library.cleaned.n", $0) }, ["La limpieza quitó 1 palabra.", "La limpieza quitó 5 palabras."])
        XCTAssertEqual(L10n.withLanguage("it") { [1, 5].map { L("library.cleaned.n", $0) } }, ["La pulizia ha tolto 1 parola.", "La pulizia ha tolto 5 parole."])
        XCTAssertEqual(L10n.withLanguage("en") { [1, 5].map { L("library.cleaned.n", $0) } }, ["Cleanup removed 1 word.", "Cleanup removed 5 words."])
    }

    // MARK: avisos del dictado y disco

    func testDictationNoticesInThreeLanguages() {
        let keys = ["dictation.err.disk", "dictation.err.mic", "dictation.err.queueFull", "dictation.err.busy", "dictation.err.clipboard", "dictation.err.paste", "dictation.retrying"]
        XCTAssertEqual(L("dictation.err.paste"), "No se pudo pegar"); XCTAssertEqual(L("dictation.retrying"), "Reiniciando el motor…")
        XCTAssertEqual(L10n.withLanguage("it") { L("dictation.err.queueFull") }, "Coda piena: l'audio resta nella Libreria")
        XCTAssertEqual(L10n.withLanguage("en") { L("dictation.err.disk") }, "Couldn't save the audio: check the disk space")
        for l in langs { L10n.withLanguage(l) { for k in keys { ok(L(k), "\(l) \(k)") }; ok(L("disk.missing", "1,6 GB"), "\(l) disco") } }
        for k in keys { XCTAssertNotEqual(L10n.withLanguage("it") { L(k) }, L(k), "it \(k) sin traducir"); XCTAssertNotEqual(L10n.withLanguage("en") { L(k) }, L(k), "en \(k) sin traducir") }
    }

    /// Sobre mis tablas: una clave que falta en italiano no existe (el catálogo la nombra con su idioma).
    func testAMissingStyleKeyIsNotFoundInItalian() {
        XCTAssertNotNil(L10n.raw("style.cleanup.title", language: "it"))
        XCTAssertNil(L10n.raw("style.no.existe", language: "it"))
    }
}

private extension StyleModel { func also(_ f: (StyleModel) -> Void) -> StyleModel { f(self); return self } }
