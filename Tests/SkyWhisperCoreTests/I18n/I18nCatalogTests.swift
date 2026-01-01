import XCTest
@testable import SkyWhisperCore

/// El catálogo desde dentro: mismas claves y mismos marcadores de formato en es, en e it (la misma comprobación que `scripts/i18n/verificar.sh catalogo`
/// hace sobre los archivos, aquí sobre lo que de verdad lee `L`).
final class I18nCatalogTests: XCTestCase {
    static let sectionKeys = AppSection.allCases.map { "section.\($0.rawValue)" }

    private func placeholders(_ s: String) -> [String] {
        let re = try! NSRegularExpression(pattern: "%(?:\\d+\\$)?[-+ 0#]*\\d*(?:\\.\\d+)?(?:ll|l|h)?[@dDuUxXfeEgGcCsSp]")
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) }.sorted()
    }

    func testSectionKeysExistInTheThreeLanguages() {
        for lang in L10n.supported { for k in Self.sectionKeys { XCTAssertNotNil(L10n.raw(k, language: lang), "\(k) en \(lang)") } }
    }

    func testNoSectionTextIsEmptyOrBracketed() {
        for lang in L10n.supported { for k in Self.sectionKeys {
            let s = L10n.raw(k, language: lang) ?? ""
            XCTAssertFalse(s.trimmingCharacters(in: .whitespaces).isEmpty, "\(k) vacía en \(lang)"); XCTAssertFalse(s.contains("⟦"))
        } }
    }

    func testEnglishAndItalianDifferFromSpanish() {
        for k in Self.sectionKeys where k != "section.home" {   // «Home» (it/en) es el término fijo del glosario
            let es = L10n.raw(k, language: "es")
            XCTAssertNotEqual(L10n.raw(k, language: "en"), es, k); XCTAssertNotEqual(L10n.raw(k, language: "it"), es, k)
        }
    }

    func testPlaceholdersMatchAcrossLanguages() {
        for lang in ["en", "it"] {
            XCTAssertEqual(placeholders(L10n.raw("home.dictations", language: lang) ?? ""), placeholders(L10n.raw("home.dictations", language: "es") ?? ""), lang)
        }
    }
}
