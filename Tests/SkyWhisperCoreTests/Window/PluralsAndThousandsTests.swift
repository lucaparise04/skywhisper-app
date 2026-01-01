import XCTest
@testable import SkyWhisperCore

/// Los plurales nuevos con 1, 2, 5, 21 y 100 en los tres idiomas, y «La limpieza quitó N palabras» con 999, 1.000, 12.345 y 1.000.000.
/// Lo que se aprende son palabras («parola», femenino en italiano, GLOSARIO): la concordancia tiene que ser la misma en la Biblioteca y en la píldora.
final class PluralsAndThousandsTests: XCTestCase {
    private func say(_ lang: String, _ key: String, _ args: CVarArg...) -> String { L10n.withLanguage(lang) { L10n.string(key, args) } }

    func testLibraryLearnedMoreWithOneTwoFiveTwentyOneAndHundred() {
        let gold: [String: [Int: String]] = [
            "es": [1: "Aprendí «Marta» y 1 más. Desde el próximo dictado salen bien.", 2: "Aprendí «Marta» y 2 más. Desde el próximo dictado salen bien.", 100: "Aprendí «Marta» y 100 más. Desde el próximo dictado salen bien."],
            "it": [1: "Ho imparato «Marta» e un'altra. Dalla prossima dettatura vengono scritti bene.", 2: "Ho imparato «Marta» e altre 2. Dalla prossima dettatura vengono scritti bene.",
                   21: "Ho imparato «Marta» e altre 21. Dalla prossima dettatura vengono scritti bene.", 100: "Ho imparato «Marta» e altre 100. Dalla prossima dettatura vengono scritti bene."],
            "en": [1: "I learned “Marta” and 1 more. From the next dictation they come out right.", 5: "I learned “Marta” and 5 more. From the next dictation they come out right.", 21: "I learned “Marta” and 21 more. From the next dictation they come out right."],
        ]
        for (lang, cases) in gold { for (n, want) in cases { XCTAssertEqual(say(lang, "library.learned.more", "Marta", n), want, "[\(lang)] \(n)") } }
    }

    /// La píldora dice lo mismo que la Biblioteca: las dos hablan de palabras (femenino en italiano).
    func testPillMoreAgreesWithLibraryInItalian() {
        XCTAssertEqual(say("it", "pill.more", "Marta", 1), "«Marta» e un'altra")
        for n in [2, 5, 21, 100] { XCTAssertEqual(say("it", "pill.more", "Marta", n), "«Marta» e altre \(n)", "it \(n)") }
    }

    func testPillMoreEnglishAndSpanish() {
        for n in [1, 2, 5, 21, 100] {
            XCTAssertEqual(say("es", "pill.more", "Marta", n), "«Marta» y \(n) más")
            XCTAssertEqual(say("en", "pill.more", "Marta", n), "“Marta” and \(n) more")
        }
    }

    func testCleanedCountWithBoundaries() {
        let gold: [String: [Int: String]] = [
            "es": [999: "La limpieza quitó 999 palabras.", 1_000: "La limpieza quitó 1.000 palabras.", 12_345: "La limpieza quitó 12.345 palabras.", 1_000_000: "La limpieza quitó 1.000.000 palabras."],
            "it": [999: "La pulizia ha tolto 999 parole.", 1_000: "La pulizia ha tolto 1.000 parole.", 12_345: "La pulizia ha tolto 12.345 parole.", 1_000_000: "La pulizia ha tolto 1.000.000 parole."],
            "en": [999: "Cleanup removed 999 words.", 1_000: "Cleanup removed 1,000 words.", 12_345: "Cleanup removed 12,345 words.", 1_000_000: "Cleanup removed 1,000,000 words."],
        ]
        for (lang, cases) in gold { for (n, want) in cases { XCTAssertEqual(L10n.withLanguage(lang) { LibraryDiff.cleanedNote(removed: n) }, want, "[\(lang)] \(n)") } }
    }
}
