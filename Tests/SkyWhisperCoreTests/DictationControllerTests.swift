import XCTest
@testable import SkyWhisperCore

final class DictationControllerTests: XCTestCase {
    /// Tres dictados seguidos (el 2.º empieza mientras el 1.º se transcribe) se pegan en el orden dictado, 20 de 20.
    func testOrderIsPreserved_20of20() throws {
        for round in 0..<20 {
            // el 1.º tarda más que los demás: sin cola, los otros saldrían antes
            let tr = FakeTranscriber(texts: ["uno", "dos", "tres"], delays: [0.12, 0.02, 0.0])
            let rig = try GestureRig(transcriber: tr)
            for _ in 0..<3 { rig.down(); rig.wait(0.5); rig.up() }
            rig.settle()
            XCTAssertEqual(rig.sink.inserted, ["uno", "dos", "tres"], "ronda \(round)")
            XCTAssertEqual(rig.rows(), 3)
        }
    }

    /// Control −: con la cola desactivada a propósito se pierde un dictado (una sola plaza) y la prueba lo detecta.
    func testWithoutQueueADictationIsLost() throws {
        var cfg = DictationController.Config(); cfg.queueEnabled = false
        let tr = FakeTranscriber(texts: ["uno", "dos", "tres"], delays: [0.15, 0, 0])
        let rig = try GestureRig(transcriber: tr, config: cfg)
        for _ in 0..<3 { rig.down(); rig.wait(0.5); rig.up() }
        rig.settle()
        XCTAssertNotEqual(rig.sink.inserted, ["uno", "dos", "tres"], "sin cola el orden completo no debería cumplirse")
        XCTAssertLessThan(rig.sink.inserted.count, 3)
        XCTAssertGreaterThan(rig.controller.droppedForQueue, 0)
    }

    func testQueueCapOfThree() throws {
        let tr = FakeTranscriber(texts: ["a", "b", "c", "d"], delays: [0.3, 0, 0, 0])
        let rig = try GestureRig(transcriber: tr)
        for _ in 0..<4 { rig.down(); rig.wait(0.5); rig.up() }
        rig.settle()
        XCTAssertEqual(rig.sink.inserted.count, 3)
        XCTAssertEqual(rig.controller.droppedForQueue, 1)
        XCTAssertEqual(rig.recordingDirs(), 4, "el audio del dictado perdido queda en disco")
    }

    func testEmptyTranscriptionPastesNothingAndWritesNoRow() throws {
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["   "]))
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        XCTAssertEqual(rig.sink.inserted.count, 0)
        XCTAssertEqual(rig.rows(), 0)
    }

    func testEngineFailureKeepsAudioAndRecordsFailedRow() throws {
        let tr = FakeTranscriber(); tr.shouldFail = true
        let rig = try GestureRig(transcriber: tr)
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        XCTAssertEqual(rig.sink.inserted.count, 0)
        XCTAssertEqual(rig.recordingDirs(), 1, "el audio ya estaba en disco")
        XCTAssertEqual(rig.rows(), 1)
        let dir = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: rig.paths.recordings.path).first)
        let row = try XCTUnwrap(rig.history.fetch(id: dir))
        XCTAssertEqual(row.pasteOutcome, "failed"); XCTAssertEqual(row.rawResult, ""); XCTAssertNil(row.cleanupOutcome)
    }

    func testPasteOutcomeAndTimingsAreRecorded() throws {
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["algo"]))
        rig.sink.outcome = .secureInput
        var result: DictationResult?
        rig.controller.onResult = { result = $0 }
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        XCTAssertEqual(result?.outcome, .secureInput)
        let id = try XCTUnwrap(result?.id)
        let row = try XCTUnwrap(rig.history.fetch(id: id))
        XCTAssertEqual(row.pasteOutcome, "secure_input")
        XCTAssertTrue((row.timingsJson ?? "").contains("micStart"))
        XCTAssertEqual(row.audioPath, "recordings/\(id)/output.wav")
    }

    func testRecordedWAVHasAudio() throws {
        let rig = try GestureRig()
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        let dirs = try FileManager.default.contentsOfDirectory(atPath: rig.paths.recordings.path)
        let wav = rig.paths.recordings.appendingPathComponent(dirs[0]).appendingPathComponent("output.wav")
        let (samples, _) = try WAVReader.read(wav)
        XCTAssertEqual(samples.count, 8000)
    }

    /// Si la captura no puede empezar (sin micrófono o sin permiso), no queda ninguna carpeta de grabación huérfana.
    /// Lo cazó el e2e de toques del 15-dic: cada intento fallido dejaba una carpeta con un WAV vacío.
    func testFailedCaptureStartLeavesNoRecordingDirectory_20of20() throws {
        struct NoMic: Error {}
        for _ in 0..<20 {
            let dir = try makeTempDir("nomic"); let paths = AppPaths(root: dir); try paths.ensureDirectories()
            let c = DictationController(paths: paths, history: try HistoryStore(url: paths.history, reserveBytes: testReserveBytes), transcriber: FakeTranscriber(),
                                        sink: FakeSink(), makeSource: { throw NoMic() })
            c.perform(.startCapture, at: 1)
            let left = (try? FileManager.default.contentsOfDirectory(atPath: paths.recordings.path)) ?? ["?"]
            XCTAssertEqual(left, [], "no debe quedar carpeta de grabación")
            XCTAssertFalse(c.isCapturing)
        }
    }

    // MARK: limpieza (enganche de la fase 4)

    private func lastRow(_ rig: GestureRig) throws -> RecordingRow {
        let id = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: rig.paths.recordings.path).first)
        return try XCTUnwrap(try rig.history.fetch(id: id))
    }

    private func cleanupConfig(maxMs: Int = 1500) -> DictationController.Config {
        var c = DictationController.Config(); c.cleanupEnabled = true; c.cleanup.maxMs = maxMs; return c
    }

    /// Se pega el texto LIMPIO; la fila guarda lo crudo, lo limpio, el resultado del modelo y el desenlace.
    func testCleanedTextIsPastedAndRecorded() throws {
        let cleaner = FakeCleaner { _ in CleanupResult(text: "Hola mundo.", outcome: .model, cleanMs: 420) }
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["eh hola mundo"]), config: cleanupConfig(), cleaner: cleaner)
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        XCTAssertEqual(rig.sink.inserted, ["Hola mundo."])
        XCTAssertEqual(cleaner.inputs, ["eh hola mundo"])
        let row = try lastRow(rig)
        XCTAssertEqual(row.rawResult, "eh hola mundo"); XCTAssertEqual(row.result, "Hola mundo."); XCTAssertEqual(row.llmResult, "Hola mundo.")
        XCTAssertEqual(row.cleanupOutcome, "model")
        XCTAssertTrue((row.timingsJson ?? "").contains("\"clean\":420"), "la fila apunta los 420 ms de limpieza")
    }

    /// Si el modelo se pasa del plazo o la guarda lo rechaza, se pega la versión por reglas y no hay `llmResult`.
    func testFallbackTextIsPastedWithoutLLMResult() throws {
        let cleaner = FakeCleaner { _ in CleanupResult(text: "Hola mundo", outcome: .timeout, cleanMs: 1500) }
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["hola mundo"]), config: cleanupConfig(), cleaner: cleaner)
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        XCTAssertEqual(rig.sink.inserted, ["Hola mundo"])
        let row = try lastRow(rig)
        XCTAssertEqual(row.cleanupOutcome, "timeout"); XCTAssertNil(row.llmResult)
    }

    /// Control −: sin limpiador, o con la limpieza apagada, se pega la transcripción tal cual y el limpiador ni se llama.
    func testWithoutCleanerOrWhenOffThePasteIsRaw() throws {
        let cleaner = FakeCleaner { _ in CleanupResult(text: "NO", outcome: .model) }
        var off = cleanupConfig(); off.cleanupEnabled = false
        let rigOff = try GestureRig(transcriber: FakeTranscriber(texts: ["texto crudo"]), config: off, cleaner: cleaner)
        rigOff.down(); rigOff.wait(0.5); rigOff.up(); rigOff.settle()
        XCTAssertEqual(rigOff.sink.inserted, ["texto crudo"]); XCTAssertEqual(cleaner.budgets, [])
        let rigNone = try GestureRig(transcriber: FakeTranscriber(texts: ["texto crudo"]), config: cleanupConfig(), cleaner: nil)
        rigNone.down(); rigNone.wait(0.5); rigNone.up(); rigNone.settle()
        XCTAssertEqual(rigNone.sink.inserted, ["texto crudo"])
        XCTAssertEqual(try lastRow(rigNone).cleanupOutcome, "off")
    }

    /// El plazo que recibe el limpiador sale de `CleanupBudget`: nunca más que `maxMs`, y 0 si ya se gastó el techo.
    func testBudgetComesFromCleanupBudget() throws {
        let cleaner = FakeCleaner { t in CleanupResult(text: t, outcome: .rules) }
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["hola"]), config: cleanupConfig(maxMs: 1200), cleaner: cleaner)
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        let b = try XCTUnwrap(cleaner.budgets.first)
        XCTAssertGreaterThan(b, 0); XCTAssertLessThanOrEqual(b, 1200)
        // Si la transcripción ya se comió 2,0 s del techo de 2,5 s, quedan 2500 − 2000 − 150 = 350 ms (no los 1200 del tope).
        let slow = FakeTranscriber(texts: ["hola"]); let rigSlow = try GestureRig(transcriber: slow, config: cleanupConfig(maxMs: 1200), cleaner: cleaner)
        slow.onTranscribe = { rigSlow.clock.advance(2.0) }
        rigSlow.down(); rigSlow.wait(0.5); rigSlow.up(); rigSlow.settle()
        XCTAssertEqual(cleaner.budgets.last, 350)
        let rig0 = try GestureRig(transcriber: FakeTranscriber(texts: ["hola"]), config: cleanupConfig(maxMs: 0), cleaner: cleaner)
        rig0.down(); rig0.wait(0.5); rig0.up(); rig0.settle()
        XCTAssertEqual(cleaner.budgets.last, 0)
    }
}
