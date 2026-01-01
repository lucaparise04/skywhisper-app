import XCTest
@testable import SkyWhisperCore

/// Idiomas: el «N de M» del encabezado (I1), la hora por región (M1), la etiqueta de idioma (M3), «Forever» (M5) y el registrador.
final class I18nA5Tests: XCTestCase {
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
    /// Los relojes de 12 h de macOS separan la hora de «PM» con un espacio fino (U+202F): se compara con un espacio normal.
    private func plain(_ s: String) -> String { s.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ") }
    private func format(_ region: String) -> LibraryFormat { LibraryFormat(calendar: utc, now: { self.date("2026-12-16T18:00:00Z") }, region: Locale(identifier: region)) }
    private let at1540 = "2026-12-16T15:40:00Z"

    // MARK: I1 · «60 de 196 dictations» no

    func testFilteredHeaderUsesTheLanguageOfTheApp() throws {
        let h = try LibraryModelTests().makeStore(rows: 196, bench: 0)
        let m = LibraryModel(history: h, format: LibraryModelTests.format, dispatch: .immediate); m.reload()
        m.setQuery("reservas")      // 20 de 196 (cada décimo)
        XCTAssertEqual(m.matching, 20)
        XCTAssertEqual(m.subtitle, "20 de 196 dictados")
        XCTAssertEqual(L10n.withLanguage("en") { m.subtitle }, "20 of 196 dictations")
        XCTAssertEqual(L10n.withLanguage("it") { m.subtitle }, "20 di 196 dettature")
        m.clearFilters()
        XCTAssertEqual(L10n.withLanguage("en") { m.subtitle }, "196 dictations", "sin filtro no lleva «of»")
    }

    func testCountOfTotalKeyTakesPositionalMarkers() {
        for (lang, want) in [("es", "60 de 196 dictados"), ("en", "60 of 196 dictations"), ("it", "60 di 196 dettature")] {
            XCTAssertEqual(L10n.withLanguage(lang) { L("library.countOfTotal", "60", "196 \(lang == "es" ? "dictados" : lang == "en" ? "dictations" : "dettature")") }, want)
        }
    }

    // MARK: M1 · la hora sigue a la región; los nombres, al idioma de la app

    func testTimeIs12HourInAPeruvianOrAmericanRegionAndInTheLanguageOfTheApp() {
        XCTAssertEqual(plain(L10n.withLanguage("es") { format("es_PE").time(date(at1540)) }), "3:40 p. m.")
        XCTAssertEqual(plain(L10n.withLanguage("en") { format("en_US").time(date(at1540)) }), "3:40 PM")
        XCTAssertEqual(plain(L10n.withLanguage("es") { format("en_US").time(date(at1540)) }), "3:40 p. m.", "región de 12 h con la app en español")
        XCTAssertEqual(plain(L10n.withLanguage("en") { format("es_PE").time(date(at1540)) }), "3:40 PM", "región de 12 h con la app en inglés")
        XCTAssertTrue(plain(L10n.withLanguage("it") { format("es_PE").time(date(at1540)) }).hasPrefix("3:40"), "región de 12 h con la app en italiano")
    }

    func testTimeIs24HourInASpanishBritishOrItalianRegion() {
        for lang in ["es", "en", "it"] {
            for region in ["es_ES", "en_GB", "it_IT"] {
                XCTAssertEqual(L10n.withLanguage(lang) { format(region).time(date(at1540)) }, "15:40", "app \(lang), región \(region)")
            }
        }
    }

    func testMorningHourKeepsItsZeroOnlyInTwentyFourHourClocks() {
        XCTAssertEqual(L10n.withLanguage("es") { format("es_ES").time(date("2026-12-16T09:05:00Z")) }, "9:05")
        XCTAssertEqual(plain(L10n.withLanguage("en") { format("en_US").time(date("2026-12-16T09:05:00Z")) }), "9:05 AM")
    }

    func testMonthAndDayNamesFollowTheAppLanguageNotTheRegion() {
        let d = date("2026-09-11T10:00:00Z")
        XCTAssertEqual(L10n.withLanguage("es") { format("en_GB").dayTitle(d) }, "Viernes 11 de septiembre")
        XCTAssertEqual(L10n.withLanguage("it") { format("en_US").dayTitle(d) }, "Venerdì 11 settembre")
        XCTAssertEqual(L10n.withLanguage("en") { format("es_ES").dayTitle(d) }, "Friday, September 11")
    }

    func testWhenLineCombinesTheDayOfTheAppWithTheClockOfTheRegion() {
        XCTAssertEqual(plain(L10n.withLanguage("en") { format("es_PE").when(date(at1540)) }), "Today at 3:40 PM")
        XCTAssertEqual(L10n.withLanguage("it") { format("it_IT").when(date(at1540)) }, "Oggi, 15:40")
    }

    func testHomeCardClockFollowsTheRegionToo() throws {
        let card = LastDictationCard(id: "a", text: "t", createdAt: date(at1540), durationMs: 6_000, wordCount: 10)
        func home(_ region: String) -> HomeModel {
            HomeModel(history: nil, hotkey: { HotkeyChoice.rightCommand.setting }, engineReady: { true }, permissions: { [] },
                      now: { self.date("2026-12-16T18:00:00Z") }, calendar: utc, region: Locale(identifier: region))
        }
        XCTAssertTrue(plain(L10n.withLanguage("es") { home("es_PE").lastMeta(card) }).hasPrefix("Hoy a las 3:40 p. m."))
        XCTAssertTrue(L10n.withLanguage("es") { home("es_ES").lastMeta(card) }.hasPrefix("Hoy a las 15:40"))
        XCTAssertTrue(plain(L10n.withLanguage("en") { home("en_US").lastMeta(card) }).hasPrefix("Today at 3:40 PM"))
    }

    // MARK: M3 · la etiqueta de idioma

    func testUnknownLanguageIsOneCapitalizedKeyInEveryLanguage() {
        for (lang, word) in [("es", "Desconocido"), ("en", "Unknown"), ("it", "Sconosciuta")] {
            L10n.withLanguage(lang) {
                XCTAssertEqual(LibraryFormat.languageTag(nil), word)
                XCTAssertEqual(LibraryFormat.languageTag(""), word)
                XCTAssertEqual(LibraryFormat.languageTag("  "), word)
                XCTAssertEqual(LibraryFormat.languageTag(nil), L("library.unknown"), "una sola clave")
            }
        }
        XCTAssertNil(L10n.raw("f2.lib.unknown", language: "es"), "la clave duplicada «f2.lib.unknown» ya no existe")
    }

    func testStrangeCodeIsTreatedTheSameInTheRowAndInTheCard() {
        // La fila (`LibraryRow`) y la ficha (`LibraryDetail`) pintan las dos `LibraryFormat.languageTag`: un código raro sale igual en las dos, en minúscula como es y it.
        XCTAssertEqual(LibraryFormat.languageTag("xx"), "xx")
        XCTAssertEqual(LibraryFormat.languageTag("XX"), "xx")
        XCTAssertEqual(LibraryFormat.languageTag("es+it"), "es + it")
        XCTAssertEqual(LibraryFormat.languageTag("zh-Hans"), "zh")
    }

    // MARK: M5 · «Forever»

    func testRetentionForeverReadsNaturallyInEveryLanguage() {
        XCTAssertEqual(L10n.withLanguage("en") { AudioRetention.forever.title }, "Forever")
        XCTAssertEqual(L10n.withLanguage("es") { AudioRetention.forever.title }, "Siempre")
        XCTAssertEqual(L10n.withLanguage("it") { AudioRetention.forever.title }, "Sempre")
    }

    // MARK: I4 · el registrador no cuenta lo que no se pinta

    func testRecorderSkipsHelpAndAccessibilityKeys() {
        L10n.startRecording()
        _ = L("home.today"); _ = L("library.row.pending.help"); _ = L("home.chart.a11y", "x"); _ = L("home.perm.a11yOn", "x"); _ = L("home.keyA11y", "x"); _ = L("dictionary.help.words"); _ = L("dictionary.help.learned", "x")
        XCTAssertEqual(L10n.stopRecording(), ["home.today", "dictionary.help.words"], "«dictionary.help.words» es un subtítulo visible; «….help.learned», un tooltip")
        XCTAssertFalse(L10n.isUnpainted("voice.help"), "voice.help es un subtítulo que SÍ se ve")
        XCTAssertFalse(L10n.isUnpainted("settings.mic.help")); XCTAssertFalse(L10n.isUnpainted("paste.help")); XCTAssertFalse(L10n.isUnpainted("engine.error.missingHelper"))
        XCTAssertTrue(L10n.isUnpainted("library.row.clip.help"))
    }

    /// Las ayudas de tooltip (`.help(L("…"))`) que lista el registrador son exactamente las del código: una nueva sin listar, o una listada que ya no es tooltip, falla.
    func testTooltipListMatchesTheCode() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let key = try NSRegularExpression(pattern: #"L\("([a-zA-Z0-9_.]+)""#)
        var used = Set<String>()
        for case let url as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)! where url.pathExtension == "swift" {
            for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
                guard let at = line.range(of: ".help(") else { continue }
                let tail = String(line[at.lowerBound...]) as NSString       // todas las claves de la expresión que va dentro de `.help(…)`
                for m in key.matches(in: tail as String, range: NSRange(location: 0, length: tail.length)) { used.insert(tail.substring(with: m.range(at: 1))) }
            }
        }
        XCTAssertFalse(used.isEmpty, "no se leyó ningún .help(L(…)) del código")
        XCTAssertEqual(used.filter { $0.hasSuffix(".help") || $0.contains(".help.") }, L10n.tooltipOnly, "los tooltips del código y la lista del registrador no coinciden")
    }
}
