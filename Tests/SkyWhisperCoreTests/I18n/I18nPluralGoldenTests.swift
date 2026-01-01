import XCTest
@testable import SkyWhisperCore

/// Los plurales de la interfaz: TODAS las claves con plural, pintadas con 1, 2 y 5 en es, en e it, contra una lista de oro
/// escrita aquí a mano. Si alguien cambia una forma (`one` con la del plural, `other` con la del singular, las dos iguales) o añade un plural
/// sin su fila de oro, falla. Los espacios entre número y palabra de «home.nb.*» son espacios duros (U+00A0): no parten la línea.
final class I18nPluralGoldenTests: XCTestCase {
    /// clave → idioma → lo que sale con 1, 2 y 5.
    private static let gold: [String: [String: [String]]] = [
        "dictionary.learned.count": [
            "es": ["1 aprendida de tus correcciones", "2 aprendidas de tus correcciones", "5 aprendidas de tus correcciones"],
            "en": ["1 learned from your corrections", "2 learned from your corrections", "5 learned from your corrections"],
            "it": ["1 imparata dalle tue correzioni", "2 imparate dalle tue correzioni", "5 imparate dalle tue correzioni"],
        ],
        "dictionary.replacements": [
            "es": ["1 reemplazo", "2 reemplazos", "5 reemplazos"],
            "en": ["1 replacement", "2 replacements", "5 replacements"],
            "it": ["1 sostituzione", "2 sostituzioni", "5 sostituzioni"],
        ],
        "dictionary.words": [
            "es": ["1 palabra", "2 palabras", "5 palabras"],
            "en": ["1 word", "2 words", "5 words"],
            "it": ["1 parola", "2 parole", "5 parole"],
        ],
        "home.dictations": [
            "es": ["1 dictado", "2 dictados", "5 dictados"],
            "en": ["1 dictation", "2 dictations", "5 dictations"],
            "it": ["1 dettatura", "2 dettature", "5 dettature"],
        ],
        "home.nb.dictations": [
            "es": ["1\u{00A0}dictado", "2\u{00A0}dictados", "5\u{00A0}dictados"],
            "en": ["1\u{00A0}dictation", "2\u{00A0}dictations", "5\u{00A0}dictations"],
            "it": ["1\u{00A0}dettatura", "2\u{00A0}dettature", "5\u{00A0}dettature"],
        ],
        "home.nb.minutes": [
            "es": ["1\u{00A0}minuto", "2\u{00A0}minutos", "5\u{00A0}minutos"],
            "en": ["1\u{00A0}minute", "2\u{00A0}minutes", "5\u{00A0}minutes"],
            "it": ["1\u{00A0}minuto", "2\u{00A0}minuti", "5\u{00A0}minuti"],
        ],
        "home.nb.words": [
            "es": ["1\u{00A0}palabra", "2\u{00A0}palabras", "5\u{00A0}palabras"],
            "en": ["1\u{00A0}word", "2\u{00A0}words", "5\u{00A0}words"],
            "it": ["1\u{00A0}parola", "2\u{00A0}parole", "5\u{00A0}parole"],
        ],
        "library.cleaned.n": [
            "es": ["La limpieza quitó 1 palabra.", "La limpieza quitó 2 palabras.", "La limpieza quitó 5 palabras."],
            "en": ["Cleanup removed 1 word.", "Cleanup removed 2 words.", "Cleanup removed 5 words."],
            "it": ["La pulizia ha tolto 1 parola.", "La pulizia ha tolto 2 parole.", "La pulizia ha tolto 5 parole."],
        ],
        "library.dictations": [
            "es": ["1 dictado", "2 dictados", "5 dictados"],
            "en": ["1 dictation", "2 dictations", "5 dictations"],
            "it": ["1 dettatura", "2 dettature", "5 dettature"],
        ],
        "logs.lines": [
            "es": ["1 línea", "2 líneas", "5 líneas"],
            "en": ["1 line", "2 lines", "5 lines"],
            "it": ["1 riga", "2 righe", "5 righe"],
        ],
        "import.count.audios": [
            "es": ["1 audio", "2 audios", "5 audios"],
            "en": ["1 audio", "2 audios", "5 audios"],
            "it": ["1 audio", "2 audio", "5 audio"],
        ],
        "import.count.dictations": [
            "es": ["1 dictado", "2 dictados", "5 dictados"],
            "en": ["1 dictation", "2 dictations", "5 dictations"],
            "it": ["1 dettatura", "2 dettature", "5 dettature"],
        ],
        "import.count.replacements": [
            "es": ["1 reemplazo", "2 reemplazos", "5 reemplazos"],
            "en": ["1 replacement", "2 replacements", "5 replacements"],
            "it": ["1 sostituzione", "2 sostituzioni", "5 sostituzioni"],
        ],
        "import.count.words": [
            "es": ["1 palabra", "2 palabras", "5 palabras"],
            "en": ["1 word", "2 words", "5 words"],
            "it": ["1 parola", "2 parole", "5 parole"],
        ],
        "import.done.conflicts": [
            "es": ["1 reemplazo ya existía con otro valor: se conservó el tuyo", "2 reemplazos ya existían con otro valor: se conservó el tuyo", "5 reemplazos ya existían con otro valor: se conservó el tuyo"],
            "en": ["1 replacement already existed with another value: yours was kept", "2 replacements already existed with another value: yours were kept", "5 replacements already existed with another value: yours were kept"],
            "it": ["1 sostituzione esisteva già con un altro valore: è stato conservato il tuo", "2 sostituzioni esistevano già con un altro valore: è stato conservato il tuo", "5 sostituzioni esistevano già con un altro valore: è stato conservato il tuo"],
        ],
        "pill.pasted": [
            "es": ["1 palabra", "2 palabras", "5 palabras"],
            "en": ["1 word", "2 words", "5 words"],
            "it": ["1 parola", "2 parole", "5 parole"],
        ],
        "settings.audio.count": [
            "es": ["1 audio", "2 audios", "5 audios"],
            "en": ["1 audio file", "2 audio files", "5 audio files"],
            "it": ["1 audio", "2 audio", "5 audio"],
        ],
        "settings.history.pendingWhat": [
            "es": ["Un dictado no se ha podido guardar todavía en el historial", "2 dictados no se han podido guardar todavía en el historial", "5 dictados no se han podido guardar todavía en el historial"],
            "en": ["One dictation hasn't been saved to the history yet", "2 dictations haven't been saved to the history yet", "5 dictations haven't been saved to the history yet"],
            "it": ["Una dettatura non è ancora stata salvata nella cronologia", "2 dettature non sono ancora state salvate nella cronologia", "5 dettature non sono ancora state salvate nella cronologia"],
        ],
        "settings.limit.minutes": [
            "es": ["1 minuto", "2 minutos", "5 minutos"],
            "en": ["1 minute", "2 minutes", "5 minutes"],
            "it": ["1 minuto", "2 minuti", "5 minuti"],
        ],
        "settings.limit.seconds": [
            "es": ["1 segundo", "2 segundos", "5 segundos"],
            "en": ["1 second", "2 seconds", "5 seconds"],
            "it": ["1 secondo", "2 secondi", "5 secondi"],
        ],
    ]

    /// Los plurales que llevan antes una palabra (`%1$@`) y después el número (`%2$#@more@`): «e un'altra» / «e altre 4». El número es
    /// lo que pasa el código: las palabras aprendidas menos la primera. Clave → idioma → lo que sale con la palabra «Marta» y 1, 2 y 5 de ese número.
    private static let goldWithWord: [String: [String: [String]]] = [
        "library.learned.more": [
            "es": ["Aprendí «Marta» y 1 más. Desde el próximo dictado salen bien.", "Aprendí «Marta» y 2 más. Desde el próximo dictado salen bien.", "Aprendí «Marta» y 5 más. Desde el próximo dictado salen bien."],
            "en": ["I learned “Marta” and 1 more. From the next dictation they come out right.", "I learned “Marta” and 2 more. From the next dictation they come out right.", "I learned “Marta” and 5 more. From the next dictation they come out right."],
            "it": ["Ho imparato «Marta» e un'altra. Dalla prossima dettatura vengono scritti bene.", "Ho imparato «Marta» e altre 2. Dalla prossima dettatura vengono scritti bene.", "Ho imparato «Marta» e altre 5. Dalla prossima dettatura vengono scritti bene."],
        ],
        "pill.more": [
            "es": ["«Marta» y 1 más", "«Marta» y 2 más", "«Marta» y 5 más"],
            "en": ["“Marta” and 1 more", "“Marta” and 2 more", "“Marta” and 5 more"],
            "it": ["«Marta» e un'altra", "«Marta» e altre 2", "«Marta» e altre 5"],
        ],
    ]

    /// Las claves con plural que traen las tablas, leídas de los `.stringsdict` del paquete (no de la lista de oro).
    private func pluralKeys(language: String) throws -> Set<String> {
        let bundle = try XCTUnwrap(L10n.resourcesBundle)
        var keys = Set<String>()
        for url in bundle.urls(forResourcesWithExtension: "stringsdict", subdirectory: nil, localization: language) ?? [] {
            let dict = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: Any])
            keys.formUnion(dict.keys)
        }
        return keys
    }

    func testEveryPluralKeyHasItsGoldRowInEveryLanguage() throws {
        let gold = Set(Self.gold.keys).union(Self.goldWithWord.keys)
        for lang in ["es", "en", "it"] {
            let found = try pluralKeys(language: lang)
            XCTAssertFalse(found.isEmpty, "no se leyó ningún plural de \(lang)")
            XCTAssertEqual(found, gold, "\(lang): las claves con plural no coinciden con la lista de oro (¿un plural nuevo sin fila?)")
        }
    }

    func testPluralsPaintOneTwoAndFiveAsGold() {
        for (key, byLang) in Self.gold.sorted(by: { $0.key < $1.key }) {
            for lang in ["es", "en", "it"] {
                guard let want = byLang[lang] else { XCTFail("\(key): sin oro en \(lang)"); continue }
                for (i, n) in [1, 2, 5].enumerated() {
                    let got = L10n.withLanguage(lang) { L10n.string(key, [n]) }
                    XCTAssertEqual(got, want[i], "\(key) en \(lang) con \(n)")
                }
            }
        }
    }

    /// Con 2 palabras aprendidas el aviso decía «e altre 1». Se pinta como lo pide el código (`words.count - 1`) con 2, 3 y 6 palabras aprendidas.
    func testLearnedWordsNoticeReadsRightWithTwoThreeAndSixWordsLearned() {
        for (key, byLang) in Self.goldWithWord.sorted(by: { $0.key < $1.key }) {
            for lang in ["es", "en", "it"] {
                guard let want = byLang[lang] else { XCTFail("\(key): sin oro en \(lang)"); continue }
                for (i, learned) in [2, 3, 6].enumerated() {
                    let n = [1, 2, 5][i]
                    XCTAssertEqual(learned - 1, n)
                    let got = L10n.withLanguage(lang) { L10n.string(key, ["Marta", learned - 1]) }
                    XCTAssertEqual(got, want[i], "\(key) en \(lang) con \(learned) palabras aprendidas")
                }
            }
        }
    }

    func testOneAndOtherDifferInEveryPluralExceptTheInvariantOnes() {
        let invariant: Set<String> = ["dictionary.learned.count@en", "settings.audio.count@it", "import.count.audios@it"]     // la palabra no cambia con el número (permitidos.txt)
        for (key, byLang) in Self.gold {
            for lang in ["es", "en", "it"] where !invariant.contains("\(key)@\(lang)") {
                let w = byLang[lang] ?? []
                XCTAssertEqual(w.count, 3)
                XCTAssertNotEqual(w[0], w[1], "\(key) en \(lang): 1 y 2 salen iguales")
                XCTAssertEqual(w[1], w[2].replacingOccurrences(of: "5", with: "2"), "\(key) en \(lang): 2 y 5 deben ser del mismo plural")
            }
        }
    }
}
