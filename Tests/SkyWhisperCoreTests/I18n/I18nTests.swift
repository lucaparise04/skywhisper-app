import XCTest
@testable import SkyWhisperCore

/// El mecanismo de textos traducibles (idioma, respaldo, plurales, formatos).
final class I18nTests: XCTestCase {
    func testResourcesAreFoundInTests() {
        XCTAssertTrue(L10n.hasResources, "el paquete de recursos debe estar (Bundle.module en pruebas)")
    }

    func testDefaultLanguageInsideXCTestIsSpanish() {
        XCTAssertEqual(L10n.current, "es")
        XCTAssertEqual(L("section.home"), "Inicio")
    }

    func testResolveTheEightCombinations() {
        let cases: [([String], String)] = [
            (["it"], "it"), (["es"], "es"), (["en"], "en"),
            (["fr"], "en"), (["de"], "en"), (["pt-BR"], "en"), (["zh-Hans"], "en"),
            (["it-CH"], "it"), (["es-MX"], "es"), (["en-GB"], "en"), (["fr", "it"], "it"), (["fr", "de"], "en"),
        ]
        for (prefs, want) in cases { XCTAssertEqual(L10n.resolve(preferred: prefs), want, "preferencias \(prefs)") }
        XCTAssertEqual(L10n.resolve(preferred: []), "en")
    }

    func testWithLanguageSwitchesAndRestores() {
        XCTAssertEqual(L10n.withLanguage("it") { L("section.library") }, "Libreria")
        XCTAssertEqual(L10n.withLanguage("en") { L("section.library") }, "Library")
        XCTAssertEqual(L10n.withLanguage("es") { L("section.library") }, "Biblioteca")
        XCTAssertEqual(L10n.current, "es")
    }

    func testWithLanguageNests() {
        L10n.withLanguage("it") {
            XCTAssertEqual(L10n.current, "it")
            L10n.withLanguage("en") { XCTAssertEqual(L10n.current, "en") }
            XCTAssertEqual(L10n.current, "it")
        }
    }

    func testSixSectionsInTheThreeLanguages() {
        let want: [String: [String]] = [
            "es": ["Inicio", "Biblioteca", "Diccionario", "Estilo", "Ajustes", "Registros"],
            "en": ["Home", "Library", "Dictionary", "Style", "Settings", "Logs"],
            "it": ["Home", "Libreria", "Dizionario", "Stile", "Impostazioni", "Registri"],
        ]
        for (lang, titles) in want { XCTAssertEqual(L10n.withLanguage(lang) { AppSection.allCases.map(\.title) }, titles, lang) }
    }

    func testMissingKeyGivesTheKeyInBrackets() {
        XCTAssertEqual(L("section.no-existe"), "⟦section.no-existe⟧")
        XCTAssertEqual(L("inventada.clave"), "⟦inventada.clave⟧")
    }

    func testPluralInTheThreeLanguages() {
        XCTAssertEqual(L10n.withLanguage("es") { [L("home.dictations", 1), L("home.dictations", 3)] }, ["1 dictado", "3 dictados"])
        XCTAssertEqual(L10n.withLanguage("it") { [L("home.dictations", 1), L("home.dictations", 3)] }, ["1 dettatura", "3 dettature"])
        XCTAssertEqual(L10n.withLanguage("en") { [L("home.dictations", 1), L("home.dictations", 3)] }, ["1 dictation", "3 dictations"])
    }

    func testPluralZeroUsesOther() {
        XCTAssertEqual(L10n.withLanguage("it") { L("home.dictations", 0) }, "0 dettature")
    }

    func testNumbersFollowTheLanguage() {
        XCTAssertEqual(L10n.withLanguage("es") { L10n.number(1038) }, "1.038")
        XCTAssertEqual(L10n.withLanguage("it") { L10n.number(1038) }, "1.038")
        XCTAssertEqual(L10n.withLanguage("en") { L10n.number(1038) }, "1,038")
        XCTAssertEqual(L10n.withLanguage("es") { L10n.number(87) }, "87")
        XCTAssertEqual(L10n.withLanguage("en") { L10n.number(1_204_500) }, "1,204,500")
    }

    func testFullDayFollowsTheLanguage() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let d = cal.date(from: DateComponents(year: 2026, month: 9, day: 11, hour: 12))!   // un viernes
        XCTAssertEqual(L10n.withLanguage("es") { L10n.fullDay(d, calendar: cal) }, "Viernes 11 de septiembre")
        XCTAssertEqual(L10n.withLanguage("it") { L10n.fullDay(d, calendar: cal) }, "Venerdì 11 settembre")
        XCTAssertEqual(L10n.withLanguage("en") { L10n.fullDay(d, calendar: cal) }, "Friday, September 11")
    }

    func testPseudoLanguageWrapsAndLengthensEnglish() {
        let s = L10n.withLanguage("pseudo") { L("section.home") }
        XCTAssertTrue(s.hasPrefix("[Home") && s.hasSuffix("]"), s)
        XCTAssertGreaterThan(s.count, "[Home]".count)
        XCTAssertFalse(L10n.withLanguage("pseudo") { L("section.no-existe") }.hasPrefix("["))   // sin clave: ⟦…⟧, no un texto
    }

    func testTableOfAKeyIsItsFirstSegment() {
        XCTAssertEqual(L10n.table(of: "home.title"), "Home")
        XCTAssertEqual(L10n.table(of: "section.home"), "Section")
        XCTAssertEqual(L10n.table(of: "welcome.step.one"), "Welcome")
    }

    func testRecorderCollectsKeys() {
        L10n.startRecording()
        _ = L("section.home"); _ = L("section.logs")
        XCTAssertEqual(L10n.stopRecording(), ["section.home", "section.logs"])
        XCTAssertEqual(L10n.stopRecording(), [])
    }

    func testForceLanguageRejectsUnknown() {
        XCTAssertFalse(L10n.force(language: "klingon"))
        XCTAssertEqual(L10n.current, "es")
    }
}
