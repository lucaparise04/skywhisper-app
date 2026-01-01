import XCTest
@testable import SkyWhisperCore

/// Diccionario del usuario: sustituciones, sesgo y su cableado al dictado. Todo con palabras inventadas.
final class DictionaryTests: XCTestCase {
    private func rep(_ o: String, _ w: String, id: String = UUID().uuidString) -> Replacement { Replacement(id: id, original: o, with: w) }

    // MARK: sustituciones

    func testReplacementIsCaseInsensitiveAndWholeWord() {
        let r = [rep("super whisper", "Superwhisper"), rep("onet", "onnet")]
        XCTAssertEqual(ReplacementApplier.apply("uso Super Whisper y SUPER WHISPER hoy", replacements: r), "uso Superwhisper y Superwhisper hoy")
        XCTAssertEqual(ReplacementApplier.apply("el onet, no onetera ni donetsk ni monet", replacements: r), "el onnet, no onetera ni donetsk ni monet",
                       "no casa dentro de otra palabra")
    }

    func testLongestReplacementWinsAndTheWithIsLiteral() {
        let r = [rep("a", "X"), rep("a b", "Y$1\\n")]
        XCTAssertEqual(ReplacementApplier.apply("a b y a", replacements: r), "Y$1\\n y X", "gana la más larga y `with` no interpreta $ ni \\")
        XCTAssertEqual(ReplacementApplier.apply("sin cambios", replacements: [rep("  ", "zzz")]), "sin cambios", "un original vacío no hace nada")
    }

    // MARK: sesgo por frecuencia (solo dictados reales)

    func testBiasTrimsByRealUsageAndIgnoresBenchRows() throws {
        let dir = try makeTempDir("bias"); let paths = AppPaths(root: dir); try paths.ensureDirectories()
        let h = try HistoryStore(url: paths.history, reserveBytes: testReserveBytes)
        try h.insert(RecordingRow(durationMs: 1000, modelName: "m", rawResult: "uso rara y rara otra vez", source: "dictation"))
        try h.insert(RecordingRow(durationMs: 1000, modelName: "m", rawResult: "frecuente", source: "dictation"))
        for _ in 0..<5 { try h.insert(RecordingRow(durationMs: 1000, modelName: "m", rawResult: "solo prueba aquí", source: "bench")) }
        let f = DictionaryBias.frequencies(terms: ["Rara", "frecuente", "prueba"], historyURL: paths.history)
        XCTAssertEqual(f["rara"], 1, "cuenta dictados que lo mencionan, no apariciones"); XCTAssertEqual(f["frecuente"], 1)
        XCTAssertNil(f["prueba"], "las filas de prueba no cuentan")
        // El «tokenizador» cuenta una palabra por token y el tope es 2: se queda lo más usado, en su orden original.
        let b = DictionaryBias.build(vocabulary: ["jamas", "rara", "prueba"], historyURL: paths.history, maxTokens: 2) { $0.split(whereSeparator: { $0 == "," || $0 == " " }).count }
        XCTAssertEqual(b.kept, ["jamas", "rara"], "se queda lo más usado («rara»), en el orden original")
        XCTAssertEqual(b.dropped, ["prueba"], "«prueba» solo aparece en filas bench: si contaran, se quedaría")
        XCTAssertTrue(b.truncated)
    }

    // MARK: cableado al dictado

    private func cfg() -> DictationController.Config {
        var c = DictationController.Config(); c.cleanupEnabled = true; c.replacements = [rep("hola mundo", "Hola, Mundo")]
        c.bias = "Alfa, beta"; return c
    }

    func testReplacementsRunBeforeCleanupAndTheBiasReachesTheEngine() throws {
        let cleaner = FakeCleaner { t in CleanupResult(text: t + "!", outcome: .model, cleanMs: 10) }
        let tr = FakeTranscriber(texts: ["eh hola mundo"])
        let rig = try GestureRig(transcriber: tr, config: cfg(), cleaner: cleaner)
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        XCTAssertEqual(tr.biases, ["Alfa, beta"], "el sesgo llega al motor")
        XCTAssertEqual(cleaner.inputs, ["eh Hola, Mundo"], "la limpieza recibe el texto YA sustituido")
        XCTAssertEqual(rig.sink.inserted, ["eh Hola, Mundo!"])
        let id = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: rig.paths.recordings.path).first)
        let row = try XCTUnwrap(try rig.history.fetch(id: id))
        XCTAssertEqual(row.rawResult, "eh hola mundo", "lo crudo queda como lo dijo el motor"); XCTAssertEqual(row.source, "dictation")
    }

    func testReplacementsApplyEvenWithoutCleanupAndTestInstancesWriteBench() throws {
        var c = cfg(); c.cleanupEnabled = false; c.recordingSource = "bench"
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["hola mundo"]), config: c)
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        XCTAssertEqual(rig.sink.inserted, ["Hola, Mundo"])
        let id = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: rig.paths.recordings.path).first)
        XCTAssertEqual(try rig.history.fetch(id: id)?.source, "bench")
    }
}
