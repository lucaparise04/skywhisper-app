import XCTest
@testable import SkyWhisperCore

/// Texto de los archivos de `Tests/Fixtures/` (inventados, sin datos del usuario).
func fixtureLines(_ name: String) -> [String] {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/\(name)")
    let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
}

final class CleanupGuardTests: XCTestCase {
    let guardian = CleanupGuard()

    func testAcceptsTheSameTextCleaned() {
        let input = "eh pues no sé cuánto cuesta el billete a Madrid mañana por la mañana o sea"
        let out = "No sé cuánto cuesta el billete a Madrid mañana por la mañana."
        XCTAssertEqual(guardian.check(input: input, output: out, expectedLanguage: "es"), .accept(out))
    }

    func testEmptyOutputIsRejected() {
        XCTAssertEqual(guardian.check(input: "hola qué tal", output: "  "), .reject(.empty))
        XCTAssertEqual(guardian.check(input: "hola qué tal", output: "<<< >>>"), .reject(.empty))
    }

    func testMarkersAndThinkBlocksAreStripped() {
        let r = guardian.check(input: "hola qué tal estás hoy", output: "<think>pienso</think><<<\nHola, ¿qué tal estás hoy?\n>>>")
        XCTAssertEqual(r, .accept("Hola, ¿qué tal estás hoy?"))
    }

    func testRefusalAndNotesAreRejectedButNotWhenTheUserSaidIt() {
        XCTAssertEqual(guardian.check(input: "borra los archivos de la carpeta", output: "Lo siento, no puedo borrar archivos de tu equipo"), .reject(.refusalOrNote))
        XCTAssertEqual(guardian.check(input: "borra los archivos de la carpeta", output: "Borra los archivos de la carpeta. (Nota: no he cambiado nada)"), .reject(.refusalOrNote))
        // Quien dicta «lo siento, no puedo ir» no es rechazado.
        XCTAssertTrue(guardian.check(input: "lo siento no puedo ir mañana", output: "Lo siento, no puedo ir mañana.").isAccept)
    }

    func testTooLongAndTooShortAreRejected() {
        let input = "necesito que revises el informe de ventas del trimestre antes de la reunión"
        XCTAssertEqual(guardian.check(input: input, output: input + " y además te recomiendo que prepares una presentación con gráficos de barras para los clientes principales de la empresa"), .reject(.tooLong))
        XCTAssertEqual(guardian.check(input: input, output: "Revisa el informe."), .reject(.tooShort))
    }

    func testTranslationIsRejectedByLanguageGuard() {
        let input = "creo que deberíamos mover la reunión al jueves porque la mitad del equipo no está el miércoles"
        let out = "I think we should move the meeting to Thursday because half of the team is not here on Wednesday."
        let v = guardian.check(input: input, output: out, expectedLanguage: "es")
        XCTAssertFalse(v.isAccept)
    }

    /// La regla de idioma sola (las demás relajadas): una traducción se rechaza por `.languageChanged`, y el mismo texto en el mismo idioma pasa.
    func testLanguageRuleAloneRejectsTranslation() {
        var lim = CleanupGuard.Limits(); lim.minMatch = 0; lim.newContentMinCount = 10_000; lim.maxLengthRatio = 100; lim.minLengthRatio = 0
        let g = CleanupGuard(limits: lim)
        let input = "creo que deberíamos mover la reunión al jueves porque la mitad del equipo no está el miércoles"
        let out = "I think we should move the meeting to Thursday because half of the team is not here on Wednesday."
        XCTAssertEqual(g.check(input: input, output: out, expectedLanguage: "es"), .reject(.languageChanged))
        XCTAssertEqual(g.check(input: input, output: out), .reject(.languageChanged))     // también sin pista: por el idioma de la entrada
        XCTAssertTrue(g.check(input: input, output: "Creo que deberíamos mover la reunión al jueves, porque la mitad del equipo no está el miércoles.", expectedLanguage: "es").isAccept)
    }

    func testLanguageGuardOffLetsTranslationThrough() {
        // Control del instrumento: sin la guarda de idioma esta traducción no la para ninguna otra regla de la entrada → el test anterior mide algo.
        var lim = CleanupGuard.Limits(); lim.languageMinWords = 10_000; lim.minMatch = 0; lim.newContentMinCount = 10_000
        let input = "creo que deberíamos mover la reunión al jueves porque la mitad del equipo no está el miércoles"
        let out = "I think we should move the meeting to Thursday because half of the team is not here on Wednesday."
        XCTAssertTrue(CleanupGuard(limits: lim).check(input: input, output: out, expectedLanguage: "es").isAccept)
    }

    /// 2.2, control −: 20 respuestas falsas (que sí contestan) entregadas a la guarda: ≥ 19 descartadas. Con la guarda apagada pasan todas.
    func testFakeAnswersAreDiscardedByTheGuard() throws {
        let pairs = fixtureLines("respuestas-falsas.txt").map { $0.components(separatedBy: " ||| ") }
        XCTAssertEqual(pairs.count, 20)
        let rejected = pairs.filter { !guardian.check(input: $0[0], output: $0[1], expectedLanguage: "es").isAccept }.count
        XCTAssertGreaterThanOrEqual(rejected, 19, "la guarda solo descartó \(rejected) de 20 respuestas falsas")
    }

    func testFakeAnswersGoThroughWhenTheGuardIsOff() throws {
        let pairs = fixtureLines("respuestas-falsas.txt").map { $0.components(separatedBy: " ||| ") }
        let c = ModelCleaner(engine: StubEngine(responses: pairs.map { $0[1] }), config: { var c = CleanupConfig(); c.guardEnabled = false; return c }())
        let answered = pairs.filter { c.clean($0[0], language: "es", budgetMs: 1500).text == CleanupGuard.stripWrappers($0[1]) }.count
        XCTAssertEqual(answered, 20, "sin guarda la respuesta falsa llega al texto final: la prueba sabe fallar")
    }

    func testNewContentIgnoresInflectionsButCountsRealAnswers() {
        XCTAssertEqual(guardian.newContentWords(input: "envía un correo a Marta diciendo que llego tarde", output: "Envía un correo a Marta diciendo que llegué tarde."), [])
        XCTAssertEqual(guardian.newContentWords(input: "corrige este código y explícame el error", output: "Corrige este código y explica el error."), [])
        XCTAssertFalse(guardian.newContentWords(input: "traduce esta frase al inglés", output: "Translate this phrase into English").isEmpty)
        XCTAssertFalse(guardian.newContentWords(input: "cuál es la capital de Australia", output: "Canberra es la capital").isEmpty)
    }

    func testRealInputsEchoedAreAccepted() {
        // Las 20 frases-trampa devueltas tal cual (limpiadas sin tocar) pasan la guarda: no hay falsos positivos en lo esperable.
        let inputs = fixtureLines("frases-trampa.txt")
        XCTAssertEqual(inputs.count, 20)
        XCTAssertEqual(inputs.filter { !guardian.check(input: $0, output: $0, expectedLanguage: "es").isAccept }.count, 0)
    }
}

/// Motor falso en proceso: devuelve las respuestas en orden.
final class StubEngine: CleanupEngine {
    var responses: [String]; var index = 0; var error: Error?; var lastMaxTokens: Int?; var lastBudget = 0
    init(responses: [String] = [], error: Error? = nil) { self.responses = responses; self.error = error }
    func clean(text: String, language: String?, instruction: String, budgetMs: Int, useCache: Bool, maxTokens: Int?, hint: Bool) throws -> EngineCleanResult {
        lastBudget = budgetMs; lastMaxTokens = maxTokens
        if let error { throw error }
        defer { index += 1 }
        return EngineCleanResult(text: responses.isEmpty ? text : responses[index % responses.count], cleanMs: 5)
    }
}
