import XCTest
@testable import SkyWhisperCore

/// Funciones nuevas de esta noche: cada prueba afirma lo que el usuario esperaría; si falla, es un hallazgo.
final class FeatureExpectationsTests: XCTestCase {
    // MARK: ajustes (continuación de SettingsPersistenceTests)
    /// El modo privado, una vez encendido, no se apaga solo por otro cambio de ajustes en la misma sesión.
    func testPrivateModeStaysOnAfterAnUnrelatedChange() throws {
        let url = try makeTempDir("acceptp").appendingPathComponent("settings.json")
        let c = SettingsController(url: url)
        try c.update { $0.privateMode = true }
        try c.update { $0.sounds.enabled = true }          // El usuario activa los sonidos, por ejemplo
        XCTAssertTrue(c.settings.privateMode, "el modo privado se apagó solo en memoria")
    }

    // MARK: atajos de voz
    private func ap(_ text: String, _ s: [(String, String)]) -> String {
        VoiceShortcutApplier.apply(text, shortcuts: s.enumerated().map { VoiceShortcut(id: "s\($0.offset)", trigger: $0.element.0, expansion: $0.element.1) }).text
    }
    func testShortcutAloneAndInsideASentence() {
        XCTAssertEqual(ap("Mi firma.", [("mi firma", "Un saludo,\nAna")]), "Un saludo,\nAna")
        XCTAssertEqual(ap("Envíalo con mi firma, gracias.", [("mi firma", "el usuario P.")]), "Envíalo con el usuario P., gracias.")
        XCTAssertEqual(ap("¿Mi firma?", [("mi firma", "el usuario")]), "el usuario", "con signos de apertura/cierre: se pega la expansión sola")
    }
    func testShortcutNotInsideAnotherWord() {
        XCTAssertEqual(ap("Mi firmaré mañana.", [("mi firma", "X")]), "Mi firmaré mañana.")
        XCTAssertEqual(ap("Dime la confirma de hoy.", [("firma", "X")]), "Dime la confirma de hoy.")
        XCTAssertEqual(ap("Mi firma.", [("firma", "X")]), "Mi X.", "una palabra suelta sí casa dentro de la frase")
    }
    func testShortcutsOverlapLongestWins() {
        XCTAssertEqual(ap("Pon mi firma completa.", [("mi firma", "CORTA"), ("mi firma completa", "LARGA")]), "Pon LARGA.")
    }
    func testShortcutWithApostropheOrHyphenMatches() {
        XCTAssertEqual(ap("Escribe l'indirizzo grazie.", [("l'indirizzo", "Via Roma 1")]), "Escribe Via Roma 1 grazie.", "italiano: apóstrofo")
        XCTAssertEqual(ap("Pásame mi e-mail por favor.", [("mi e-mail", "ana@example.com")]), "Pásame ana@example.com por favor.", "guion")
    }
    func testExpansionContainingTheTriggerIsNotExpandedTwice() {
        XCTAssertEqual(ap("Mi firma y mi firma.", [("mi firma", "mi firma completa")]), "mi firma completa y mi firma completa.")
    }
    func testTriggerWithDigitsAndPunctuationInText() {
        XCTAssertEqual(ap("Oficina 2, por favor.", [("oficina 2", "Calle Uno 2")]), "Calle Uno 2, por favor.")
        XCTAssertEqual(ap("Mi firma. Gracias.", [("mi firma", "el usuario.")]), "el usuario. Gracias.", "no duplica el punto")
    }
    func testShortcutDoesNotCrossASentenceBoundary() {
        XCTAssertEqual(ap("Dame mi. Firma.", [("mi firma", "X")]), "Dame mi. Firma.")
    }
    func testAccentFoldingDoesNotMergeDifferentWords() {
        XCTAssertEqual(ap("Mi ano.", [("mi año", "X")]), "Mi ano.", "«ano» no es «año»")
    }

    // MARK: pegar el último
    private func store() throws -> HistoryStore { try HistoryStore(url: try makeTempDir("accepth").appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes) }
    /// Lo que hace `AppModel.recent(1).first.map(finalText)` (AppDelegate.swift:272), sin la capa de la app.
    private func lastText(_ h: HistoryStore) -> String? { PasteLast.latestText(in: h) }
    func testPasteLastEmptyHistory() throws {
        let h = try store(); let sink = FakeSink()
        XCTAssertEqual(PasteLast.run(lastText: { self.lastText(h) }, sink: sink), .nothingToPaste); XCTAssertTrue(sink.inserted.isEmpty)
        try h.insert(RecordingRow(id: "a", durationMs: 1, modelName: "m", rawResult: "hola", result: "hola"))
        try h.delete(id: "a")
        XCTAssertEqual(PasteLast.run(lastText: { self.lastText(h) }, sink: sink), .nothingToPaste, "tras borrar la fila")
        // control +
        try h.insert(RecordingRow(id: "b", durationMs: 1, modelName: "m", rawResult: "hola", result: "hola"))
        XCTAssertEqual(PasteLast.run(lastText: { self.lastText(h) }, sink: sink), .pasted(.pasted)); XCTAssertEqual(sink.inserted, ["hola"])
    }
    /// El último dictado salió «Sin transcribir» (fila vacía): pegar el último debería pegar el último que sí tiene texto, no decir «no hay nada».
    func testPasteLastSkipsAFailedLastRow() throws {
        let h = try store(); let sink = FakeSink()
        try h.insert(RecordingRow(id: "1", createdAt: Date().addingTimeInterval(-60), durationMs: 1, modelName: "m", rawResult: "texto bueno", result: "texto bueno"))
        try h.insert(RecordingRow(id: "2", createdAt: Date(), durationMs: 5000, modelName: "m", rawResult: "", audioPath: "recordings/2/output.wav", pasteOutcome: PasteOutcome.failed.rawValue))
        XCTAssertEqual(PasteLast.run(lastText: { self.lastText(h) }, sink: sink), .pasted(.pasted), "había un dictado con texto justo antes")
    }

    // MARK: trozos en terminales
    func testChunksJoinExactlyAndStayWithinLimit() {
        var rng = SystemRandomNumberGenerator()
        let atoms = ["a", "bc", " ", "  ", "\n", "\r\n", "\t", "é", "e\u{301}", "🙂", "👨‍👩‍👧‍👦", "🇮🇹", "日本", "palabra", "https://ejemplo.com/una/ruta/larga/sin/espacios/" ]
        for round in 0..<200 {
            var s = ""; while s.count < Int.random(in: 401...5_000, using: &rng) { s += atoms.randomElement(using: &rng)! }
            let plan = PasteChunker.plan(s, frontBundleID: "com.apple.Terminal")
            XCTAssertEqual(plan.joined(), s, "ronda \(round): los trozos no dan el texto exacto")
            XCTAssertTrue(plan.allSatisfy { $0.count <= 240 && !$0.isEmpty }, "ronda \(round): trozo fuera de límite")
            XCTAssertEqual(PasteChunker.plan(s, frontBundleID: "com.apple.TextEdit"), [s], "fuera de terminal, de una vez")
        }
    }
    func testChunkBoundaryNeverSplitsAnEmojiOrCRLF() {
        let s = String(repeating: "x", count: 239) + "👨‍👩‍👧‍👦" + String(repeating: "y", count: 400)
        let p = PasteChunker.plan(s, frontBundleID: "com.googlecode.iterm2")
        XCTAssertEqual(p.joined(), s)
        for c in p { XCTAssertNotNil(c.unicodeScalars.last); XCTAssertFalse(c.hasSuffix("\u{200D}")); XCTAssertFalse(c.hasPrefix("\u{200D}")) }
        let crlf = String(repeating: "z", count: 239) + "\r\n" + String(repeating: "w", count: 300)
        XCTAssertEqual(PasteChunker.plan(crlf, frontBundleID: "com.apple.Terminal").joined(), crlf)
    }
    func testEdgeLengths() {
        for n in [399, 400, 401, 479, 480, 481, 5_000] {
            let s = String(repeating: "ab ", count: n / 3 + 1).prefix(n).description
            let p = PasteChunker.plan(s, frontBundleID: "com.apple.Terminal")
            XCTAssertEqual(p.joined(), s, "n=\(n)"); XCTAssertEqual(p.count == 1, n <= 400, "n=\(n) trozos=\(p.count)")
        }
        XCTAssertEqual(PasteChunker.plan("", frontBundleID: "com.apple.Terminal"), [""])
        // Terminales que el usuario puede usar y la tabla no conoce
        for id in ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92"] {
            let big = String(repeating: "palabra ", count: 100)
            print("aceptacion terminal-chunk \(id): \(PasteChunker.plan(big, frontBundleID: id).count) trozos")
        }
    }
}
