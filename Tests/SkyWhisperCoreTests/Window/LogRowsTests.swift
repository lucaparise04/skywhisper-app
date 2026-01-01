import XCTest
@testable import SkyWhisperCore

/// En Registros la frase de «Qué pasó» puede no caber en la columna; la ayuda emergente debe traerla ENTERA, en los tres idiomas,
/// para TODOS los códigos del catálogo. Y el recuento de «La limpieza quitó N palabras» agrupa los miles con el separador del idioma.
final class LogRowsTests: XCTestCase {
    private static func catalogCodes() throws -> (events: [String], whys: [String]) {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/SkyWhisperCore/Resources/es.lproj/Logs.strings")
        let src = try String(contentsOf: url, encoding: .utf8)
        func codes(_ prefix: String) -> [String] {
            src.split(separator: "\n").compactMap { l in
                guard l.hasPrefix("\"\(prefix)") else { return nil }
                return l.dropFirst(prefix.count + 2).prefix { $0 != "\"" }.description
            }
        }
        return (codes("logs.msg"), codes("logs.discard").filter { $0 != "unknown" })
    }

    func testTooltipCarriesTheWholePhraseOfEveryCodeInEveryLanguage() throws {
        let (events, whys) = try Self.catalogCodes()
        XCTAssertGreaterThanOrEqual(events.count, 50, "el catálogo se leyó mal")
        var lines = events.enumerated().map { "2026-12-15T12:00:\(String(format: "%02d", $0.offset % 60)).000Z info app \($0.element) x=1" }
        lines += whys.map { "2026-12-15T12:30:00.000Z info pipeline capture_discarded why=\($0)" }
        let dir = try makeTempDir("tmp")
        try (lines.joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent("skywhisper.log"), atomically: true, encoding: .utf8)
        for lang in ["es", "it", "en"] {
            L10n.withLanguage(lang) {
                let m = LogModel(directory: dir)
                XCTAssertEqual(m.entries.count, lines.count)
                var longest = 0
                for e in m.entries {
                    let full = e.message
                    XCTAssertFalse(full.isEmpty); XCTAssertNotEqual(full, e.event, "[\(lang)] «\(e.event)» sin frase")
                    XCTAssertEqual(m.messageHelp(e), full, "[\(lang)] la ayuda emergente de «\(e.event)» no trae la frase entera")
                    longest = max(longest, full.count)
                }
                XCTAssertGreaterThan(longest, 60, "[\(lang)] el control no mide: ninguna frase larga")
            }
        }
    }

    func testCleanedCountGroupsThousandsInEveryLanguage() {
        let gold: [String: [Int: String]] = [
            "es": [1: "La limpieza quitó 1 palabra.", 1_000: "La limpieza quitó 1.000 palabras.", 12_345: "La limpieza quitó 12.345 palabras."],
            "it": [1: "La pulizia ha tolto 1 parola.", 1_000: "La pulizia ha tolto 1.000 parole.", 12_345: "La pulizia ha tolto 12.345 parole."],
            "en": [1: "Cleanup removed 1 word.", 1_000: "Cleanup removed 1,000 words.", 12_345: "Cleanup removed 12,345 words."],
        ]
        for (lang, cases) in gold {
            for (n, expected) in cases {
                XCTAssertEqual(L10n.withLanguage(lang) { LibraryDiff.cleanedNote(removed: n) }, expected, "[\(lang)] \(n)")
            }
            XCTAssertEqual(L10n.withLanguage(lang) { LibraryDiff.cleanedNote(removed: 0) }, L10n.withLanguage(lang) { L("library.cleaned.none") })
        }
    }
}
