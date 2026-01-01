import XCTest
@testable import SkyWhisperCore

/// Diccionario de palabras corrientes de prueba: `ordinary` = palabras en minúsculas; `known` = nombres propios que el corrector conoce con su mayúscula.
final class FakeLexicon: WordLexicon, @unchecked Sendable {
    var ordinary: Set<String>
    var known: Set<String>
    init(ordinary: [String] = [], known: [String] = []) { self.ordinary = Set(ordinary); self.known = Set(known) }
    func isCommonWord(_ word: String) -> Bool { known.contains(word) || ordinary.contains(word.lowercased()) }
    func isOrdinaryWord(_ word: String) -> Bool { ordinary.contains(word.lowercased()) }
}

/// Palabras corrientes que las pruebas necesitan (castellano, italiano, inglés).
let commonWords = ["skill", "a", "tener", "de", "no", "la", "el", "y", "o", "ya", "cuota", "cloud", "code", "team", "chat", "deep", "seek", "open",
                   "tail", "scale", "con", "en", "es", "una", "que", "sin", "cada", "vender", "me", "hablo", "quiero", "esto", "base",
                   "super", "hola", "mañana", "claude", "estudio", "mi", "polo", "gruta", "armonía", "ci", "scala", "sulla", "meta", "hoy"]

final class NameCorrectorTests: XCTestCase {
    func make(_ terms: [String], base: [String] = [], exceptions: [String] = [], protection: Bool = true,
              lexicon: FakeLexicon = FakeLexicon(ordinary: commonWords, known: ["Marl", "Claude"])) -> NameCorrector {
        var cfg = NameCorrector.Config(); cfg.protection = protection
        return NameCorrector(terms: terms, baseTerms: base, exceptions: exceptions, lexicon: lexicon, config: cfg)
    }
    func fix(_ c: NameCorrector, _ s: String) -> String { c.apply(s).text }

    // MARK: lo que se corrige

    func testCaseOnlyTakesTheDictionarySpelling() {
        let c = make(["BrisaMontes", "NotebookLM"])
        XCTAssertEqual(fix(c, "el VPS de Brisamontes y notebookLM"), "el VPS de BrisaMontes y NotebookLM")
        XCTAssertEqual(c.apply("Brisamontes").fixes, [NameFix(from: "Brisamontes", to: "BrisaMontes")])
    }

    func testAlreadyWrittenRightIsUntouched() {
        let c = make(["BrisaMontes", "Sonnet 5.5", "Sonnet"])
        XCTAssertEqual(fix(c, "BrisaMontes y Sonnet 5.5 con Sonnet"), "BrisaMontes y Sonnet 5.5 con Sonnet")
        XCTAssertTrue(c.apply("BrisaMontes y Sonnet 5.5").fixes.isEmpty)
    }

    func testSplitAndJoinedNamesTakeTheDictionarySpelling() {
        let c = make(["DeepSeek", "OpenAI", "Claude Code"], lexicon: FakeLexicon(ordinary: commonWords, known: ["OpenAI", "Claude"]))
        XCTAssertEqual(fix(c, "con Deep Seek y Open AI"), "con DeepSeek y OpenAI")
        XCTAssertEqual(fix(c, "usa claudecode hoy"), "usa Claude Code hoy")
    }

    func testCloseSoundingMisspellingsAreFixed() {
        let c = make(["Quantora", "Karuvex"], base: ["Vercel", "Supabase", "Zapier"])
        XCTAssertEqual(fix(c, "la web en Versel y Supabace con Zapir"), "la web en Vercel y Supabase con Zapier")
        XCTAssertEqual(fix(c, "con Cuantora y Caruvex"), "con Quantora y Karuvex")
    }

    func testSeveralWordsThatTogetherFormTheName() {
        let c = make(["Pelmora Labs", "Yumiko Tanaka"])
        XCTAssertEqual(fix(c, "con Pel Mora Labs y Yumico Tanaca"), "con Pelmora Labs y Yumiko Tanaka")
    }

    // MARK: protección: una palabra que existe no se cambia nunca

    func testARealWordIsNeverChangedEvenIfItLooksLikeAName() {
        let c = make(["Skool", "Atenex", "Prometex"], base: ["Blender", "Caddy"])
        XCTAssertEqual(fix(c, "mi skill para vender, cada cosa y a tener"), "mi skill para vender, cada cosa y a tener")
        XCTAssertTrue(c.apply("mi skill para vender, cada cosa y a tener").fixes.isEmpty)
    }

    func testWithoutProtectionTheSameTextGetsWronglyChanged() {      // control −
        let c = make(["Skool", "Atenex"], base: ["Blender", "Caddy"], protection: false)
        let out = fix(c, "mi skill para vender, cada cosa y a tener")
        XCTAssertNotEqual(out, "mi skill para vender, cada cosa y a tener")
        XCTAssertTrue(out.contains("Skool") && out.contains("Blender") && out.contains("Caddy"))
    }

    func testKnownProperNameIsProtectedFromFuzzyChanges() {
        let c = make(["Marnel"])
        XCTAssertEqual(fix(c, "habla con Marl"), "habla con Marl")           // «Marl» existe (nombre propio)
    }

    func testCaseIsNotChangedWhenTheCandidateIsAlsoAnOrdinaryWord() {
        let c = make(["Cuota", "Armonía"])
        XCTAssertEqual(fix(c, "la cuota y la armonía"), "la cuota y la armonía")
        XCTAssertEqual(fix(c, "la sin ergia"), "la sin ergia", "tampoco se une para formar una palabra corriente")
    }

    func testOnlyTheCaseOfOrdinaryWordsIsNotChangedButSplitNamesAre() {
        let c = make(["Blue River"], lexicon: FakeLexicon(ordinary: commonWords + ["blue", "river"]))
        XCTAssertEqual(fix(c, "a blue river dollars"), "a blue river dollars")
        XCTAssertEqual(fix(c, "con BlueRiver y blueriver"), "con Blue River y Blue River")
    }

    func testWordsThatExistAreNotAbsorbedIntoAFuzzyWindow() {
        let c = make(["Claude Code"], lexicon: FakeLexicon(ordinary: commonWords + ["codes"], known: ["Claude"]))
        XCTAssertEqual(fix(c, "ya Claudecode y Claude codes"), "ya Claude Code y Claude codes")   // «ya» y «codes» siguen
    }

    func testJoiningOrdinaryWordsNeedsAtLeastSixLetters() {
        let c = make([], base: ["Deno", "TikTok"])
        XCTAssertEqual(fix(c, "algo de no hacer y Tik Tok"), "algo de no hacer y TikTok")
    }

    func testOrdinaryWordsOfTheWindowAreOnlyKeptWhenTheyBelongToTheName() {
        let c = make(["Claude Team"], lexicon: FakeLexicon(ordinary: commonWords, known: ["Claude"]))
        XCTAssertEqual(fix(c, "con Claude Teem hoy"), "con Claude Team hoy")
        XCTAssertEqual(fix(c, "con Cloud Team hoy"), "con Cloud Team hoy")        // todas corrientes: no se toca
    }

    // MARK: margen, letras, cifras, identificadores

    func testNoMarginMeansNoChange() {
        let c = make(["Kiluma", "Kilumo"])                                       // «Kilumi» está igual de cerca de los dos
        XCTAssertEqual(fix(c, "la campaña de Kilumi"), "la campaña de Kilumi")
    }

    func testShortCandidatesAreNotFuzzyMatched() {
        let c = make(["Qwen"])
        XCTAssertEqual(fix(c, "con Qwin y QWEN"), "con Qwin y Qwen")             // la caja sí; la letra, no
    }

    func testTheFirstLetterMustSoundTheSame() {
        let c = make([], base: ["Flutter"])
        XCTAssertEqual(fix(c, "el clúster de nodos"), "el clúster de nodos")
        XCTAssertEqual(fix(c, "con Flutar"), "con Flutter")
        XCTAssertEqual(fix(c, "con Glutter"), "con Glutter")                     // misma distancia, otra primera letra
    }

    func testDigitsMustMatch() {
        let c = make(["Claude"], base: [])
        XCTAssertEqual(fix(c, "con Claude 5 y Claude 5.5 Sonnet"), "con Claude 5 y Claude 5.5 Sonnet")
    }

    func testIdentifiersAndAddressesAreNeverTouched() {
        let c = make(["Scalas AI", "Ana Vera", "BrisaMontes"])
        let text = "mira scalasai.com y ana.vera@example.com en Scalas-AI o /Users/x/brisamontes/a_brisamontes"
        XCTAssertEqual(fix(c, text), text)
        // Cada guarda por separado: solo el vecino de la izquierda, solo el de la derecha.
        XCTAssertEqual(fix(c, "en ruta/brisamontes ok"), "en ruta/brisamontes ok")
        XCTAssertEqual(fix(c, "en x_brisamontes ok"), "en x_brisamontes ok")
        XCTAssertEqual(fix(c, "en @brisamontes ok"), "en @brisamontes ok")
        XCTAssertEqual(fix(c, "en brisamontes/api ok"), "en brisamontes/api ok")
        XCTAssertEqual(fix(c, "en brisamontes@correo ok"), "en brisamontes@correo ok")
        XCTAssertEqual(fix(c, "en brisamontes_x ok"), "en brisamontes_x ok")
        XCTAssertEqual(fix(c, "en brisamontes ok"), "en BrisaMontes ok")          // control positivo
    }

    func testASeparatorIsKeptOnlyWhenTheCandidateHasIt() {
        let c = make(["CLAUDE.md", "Fly.io"])
        XCTAssertEqual(fix(c, "abre claude.md y fly.io"), "abre CLAUDE.md y Fly.io")
    }

    func testDistanceIsStricterForTheBaseListThanForTheUsersTerms() {
        let user = make(["Praxus"]), base = make([], base: ["Praxus"])
        XCTAssertEqual(fix(user, "mi Praksus"), "mi Praxus")                     // d 0 (x = ks)
        XCTAssertEqual(fix(user, "mi Prexos"), "mi Praxus")                      // un cambio de vocal y uno de consonante: solo para los términos del usuario
        XCTAssertEqual(fix(base, "mi Prexos"), "mi Prexos")
    }

    // MARK: excepciones

    func testExceptionsAreRespected() {
        let c = make(["Vercel"], exceptions: ["Versel"])
        XCTAssertEqual(fix(c, "en Versel"), "en Versel")
        XCTAssertEqual(fix(make(["Vercel"]), "en Versel"), "en Vercel")
    }

    func testAddNameExceptionKeepsOneEntryPerHeardText() {
        var s = Settings()
        s.addNameException(heard: "Versel"); s.addNameException(heard: "  versel "); s.addNameException(heard: "Pel Mora")
        XCTAssertEqual(s.nameExceptions, ["Versel", "Pel Mora"])
    }

    // MARK: de los ajustes

    func testMakeFromSettingsUsesVocabularyReplacementsAndBaseAndHonoursTheSwitch() {
        var s = Settings()
        s.vocabulary = ["Quantora"]; s.replacements = [Replacement(original: "pelmora", with: "Pelmora Labs")]
        let lex = FakeLexicon(ordinary: commonWords)
        let c = NameCorrector.make(settings: s, lexicon: lex)!
        XCTAssertEqual(fix(c, "con Cuantora, Pel Mora Labs y Versel"), "con Quantora, Pelmora Labs y Vercel")
        s.fixNames = false
        XCTAssertNil(NameCorrector.make(settings: s, lexicon: lex))
    }

    func testBaseListHasBetween200And400Names() {
        XCTAssertGreaterThanOrEqual(BaseNames.all.count, 200); XCTAssertLessThanOrEqual(BaseNames.all.count, 400)
        XCTAssertEqual(Set(BaseNames.all).count, BaseNames.all.count, "sin repetidos")
    }

    // MARK: el banco de texto (60 nombres) con diccionario de prueba

    func testTextBankWithAFakeLexiconStillFixesMostNames() {
        let vocab = fixtureLines("nombres/vocabulario-inventado.txt")
        let c = make(vocab, base: BaseNames.all, lexicon: FakeLexicon(ordinary: commonWords + ["cod", "estudio", "bravo", "lis", "hugin"], known: ["Hugin"]))
        let rows = fixtureLines("nombres/banco-nombres.tsv").filter { !$0.hasPrefix("#") }.map { $0.components(separatedBy: "\t") }
        XCTAssertEqual(rows.count, 60)
        let ok = rows.filter { c.apply($0[0]).text == $0[1] }.count
        XCTAssertGreaterThanOrEqual(ok, 50, "con un diccionario de pruebas pequeño; la cifra con el real la mide `bench nombres banco`")
    }
}
