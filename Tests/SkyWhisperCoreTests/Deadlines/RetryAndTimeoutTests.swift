import Foundation
import XCTest
@testable import SkyWhisperCore

/// Dictado: B2 (plazo por duración), B3 (reintento y fila «sin transcribir»), I3 (cola llena), I4 (disco), I12 (WAV y huérfanos),
/// tope de 10 minutos, M5 (limpieza lenta).
final class RetryAndTimeoutTests: XCTestCase {
    private func bench(_ t: Transcriber, cleaner: Cleaner? = nil, config: DictationController.Config = .init(),
                       makeSource: @escaping () throws -> AudioSource = { FakeAudioSource() }) throws -> DictationBench {
        try DictationBench(transcriber: t, cleaner: cleaner, config: config, makeSource: makeSource)
    }

    // MARK: B2 · el plazo crece con el audio

    func testTimeoutGrowsWithTheAudio() {
        let c = DictationController.Config()
        XCTAssertEqual(c.timeout(forAudioMs: 0), 30)
        XCTAssertEqual(c.timeout(forAudioMs: 600_000), 30 + 200, accuracy: 0.001, "10 minutos = plazo base + 1/3 de la duración")
        XCTAssertGreaterThan(c.timeout(forAudioMs: 600_000), 28.3 + 200 - 100, "más que lo que tarda el motor real (28–37 s por 5 min, 80 s por 18)")
        XCTAssertLessThan(c.timeout(forAudioMs: 1_000), c.timeout(forAudioMs: 300_000))
    }

    func testTheTimeoutSentToTheEngineIsProportionalToTheRecordedAudio() throws {
        let t = ScriptedTranscriber([.text("hola")])
        let b = try bench(t, makeSource: { PacedSource(paceMs: 5) }); defer { b.cleanup() }
        b.controller.perform(.startCapture, at: 0); Thread.sleep(forTimeInterval: 0.4)      // ≈ 60+ s de audio con el origen acelerado
        b.controller.perform(.stopAndTranscribe, at: 1); XCTAssertTrue(b.controller.waitIdle(timeout: 10))
        let ms = try XCTUnwrap(try b.history.page(limit: 1).rows.first).durationMs
        XCTAssertGreaterThan(ms, 20_000)
        XCTAssertEqual(t.timeouts.first ?? 0, 30 + Double(ms) / 1000 / 3, accuracy: 0.01)
        XCTAssertGreaterThan(t.timeouts.first ?? 0, 30)
    }

    // MARK: B3 · un reintento, y si falla otra vez queda fila con audio

    func testARetryAfterTheFirstFailureRescuesTheDictation() throws {
        let t = ScriptedTranscriber([.fail(EngineError.died), .text("texto rescatado")])
        let b = try bench(t); defer { b.cleanup() }
        b.dictate(); XCTAssertTrue(b.controller.waitIdle(timeout: 10))
        XCTAssertEqual(b.sink.inserted, ["texto rescatado"]); XCTAssertEqual(t.calls, 2); XCTAssertEqual(b.controller.engineAttempts, 2)
        let row = try XCTUnwrap(try b.history.page(limit: 5).rows.first)
        XCTAssertFalse(row.awaitsTranscription); XCTAssertEqual(row.result, "texto rescatado")
    }

    func testIfTheRetryFailsToo_theRowKeepsTheAudioAndAsksToRetry() throws {
        let b = try bench(ScriptedTranscriber([.fail(EngineError.timeout(op: "transcribe"))])); defer { b.cleanup() }
        b.dictate(); XCTAssertTrue(b.controller.waitIdle(timeout: 10))
        XCTAssertEqual(b.controller.engineAttempts, 2, "un solo reintento: ni uno más ni uno menos")
        XCTAssertTrue(b.sink.inserted.isEmpty)
        let row = try XCTUnwrap(try b.history.page(limit: 5).rows.first)
        XCTAssertTrue(row.awaitsTranscription, "la fila no está marcada para «Reintentar»")
        XCTAssertEqual(row.audioPath, "recordings/\(row.id)/output.wav")
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.paths.root.appendingPathComponent(try XCTUnwrap(row.audioPath)).path))
        XCTAssertTrue(b.rec.snapshot.contains(.error(TranscriptionFailure.message(for: EngineError.timeout(op: "transcribe")))))
    }

    func testAHelperThatCannotBeFixedByRetryingIsNotRetried() throws {
        for e in [EngineError.launchFailed("x"), .tooManyRestarts, .remote(code: "hfvalidationerror")] {
            let t = ScriptedTranscriber([.fail(e)])
            let b = try bench(t); defer { b.cleanup() }
            b.dictate(holdMs: 60); XCTAssertTrue(b.controller.waitIdle(timeout: 10))
            XCTAssertEqual(t.calls, 1, "\(e) se reintentó")
        }
    }

    func testWithMaxAttemptsOneThereIsNoRetry() throws {
        var cfg = DictationController.Config(); cfg.maxAttempts = 1
        let t = ScriptedTranscriber([.fail(EngineError.died), .text("x")])
        let b = try bench(t, config: cfg); defer { b.cleanup() }
        b.dictate(holdMs: 60); XCTAssertTrue(b.controller.waitIdle(timeout: 10))
        XCTAssertEqual(t.calls, 1); XCTAssertTrue(b.sink.inserted.isEmpty)
    }

    // MARK: I3 · la cola llena también deja fila

    func testTheRejectedDictationsHaveARowToo() throws {
        let t = FakeTranscriber(texts: ["uno"], delays: [0.8, 0.8, 0.8, 0.8, 0.8])
        let b = try bench(t); defer { b.cleanup() }
        for _ in 0..<5 { b.dictate(holdMs: 60); Thread.sleep(forTimeInterval: 0.05) }
        XCTAssertTrue(b.controller.waitIdle(timeout: 30))
        let rows = try b.history.page(limit: 20).rows
        XCTAssertEqual(rows.count, 5); XCTAssertEqual(b.controller.droppedForQueue, 2)
        XCTAssertEqual(rows.filter(\.awaitsTranscription).count, 2, "los dos rechazados quedan «Sin transcribir»")
        XCTAssertTrue(b.rec.snapshot.contains { if case .error(let m) = $0 { return m.contains("Biblioteca") } else { return false } })
    }

    // MARK: «Reintentar» de la Biblioteca (B3)

    private func failedRow(_ b: DictationBench) throws -> RecordingRow {
        b.dictate(holdMs: 100); XCTAssertTrue(b.controller.waitIdle(timeout: 10))
        let row = try XCTUnwrap(try b.history.page(limit: 5).rows.first); XCTAssertTrue(row.awaitsTranscription); return row
    }

    func testRetry_transcribesTheSavedAudio_updatesTheRow_andDoesNotPaste() throws {
        let t = ScriptedTranscriber([.fail(EngineError.died), .fail(EngineError.died), .text("el texto que faltaba")])
        let b = try bench(t); defer { b.cleanup() }
        let row = try failedRow(b)
        let done = expectation(description: "retry")
        var outcome: RetryOutcome?
        b.controller.retryTranscription(id: row.id) { outcome = $0; done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(outcome, .done("el texto que faltaba"))
        XCTAssertTrue(b.sink.inserted.isEmpty, "el reintento NO pega solo: el usuario puede estar ya en otra app")
        let now = try XCTUnwrap(try b.history.fetch(id: row.id))
        XCTAssertEqual(now.result, "el texto que faltaba"); XCTAssertEqual(now.rawResult, "el texto que faltaba")
        XCTAssertFalse(now.awaitsTranscription); XCTAssertEqual(now.pasteOutcome, "none")
        XCTAssertEqual(now.createdAt.timeIntervalSince1970, row.createdAt.timeIntervalSince1970, accuracy: 0.002); XCTAssertEqual(now.audioPath, row.audioPath)
        XCTAssertEqual(try b.history.count(), 1, "la fila se sustituye, no se duplica")
        XCTAssertEqual(try b.history.search("faltaba").count, 1, "la búsqueda encuentra el texto nuevo")
    }

    func testRetry_ifTheEngineFailsAgain_theRowIsUntouchedAndItSaysWhy() throws {
        let b = try bench(ScriptedTranscriber([.fail(EngineError.timeout(op: "transcribe"))])); defer { b.cleanup() }
        let row = try failedRow(b)
        let done = expectation(description: "retry"); var outcome: RetryOutcome?
        b.controller.retryTranscription(id: row.id) { outcome = $0; done.fulfill() }
        wait(for: [done], timeout: 10)
        guard case .failed(let m)? = outcome else { return XCTFail("\(String(describing: outcome))") }
        XCTAssertTrue(m.contains("tardó")); XCTAssertEqual(try b.history.fetch(id: row.id), row)
    }

    func testRetry_silentAudioStopsAskingToRetry() throws {
        let b = try bench(ScriptedTranscriber([.fail(EngineError.died), .fail(EngineError.died), .text("   ")])); defer { b.cleanup() }
        let row = try failedRow(b)
        let done = expectation(description: "retry"); var outcome: RetryOutcome?
        b.controller.retryTranscription(id: row.id) { outcome = $0; done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(outcome, .noSpeech)
        let now = try XCTUnwrap(try b.history.fetch(id: row.id)); XCTAssertFalse(now.awaitsTranscription); XCTAssertTrue(now.wasSilent)
    }

    func testRetry_missingRowOrAudio() throws {
        let b = try bench(ScriptedTranscriber([.text("x")])); defer { b.cleanup() }
        var outcomes: [RetryOutcome] = []
        let d1 = expectation(description: "a"); b.controller.retryTranscription(id: "no-existe") { outcomes.append($0); d1.fulfill() }
        wait(for: [d1], timeout: 5)
        try b.history.insert(RecordingRow(id: "9", durationMs: 1, modelName: "m", rawResult: "", audioPath: "recordings/9/output.wav", pasteOutcome: "failed"))
        let d2 = expectation(description: "b"); b.controller.retryTranscription(id: "9") { outcomes.append($0); d2.fulfill() }
        wait(for: [d2], timeout: 5)
        XCTAssertEqual(outcomes, [.missing, .missing])
    }

    // MARK: I12 · WAV vivo y audios huérfanos

    private func rawWAV(_ url: URL, seconds: Double, headerDataBytes: UInt32) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var d = WAVWriter.header(dataBytes: headerDataBytes)
        d.append(Data((0..<Int(seconds * 16_000)).flatMap { i -> [UInt8] in let v = Int16(6_000 * sin(Double(i) * 0.05)); return [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8)] }))
        try d.write(to: url)
    }

    func testWriterKeepsTheHeaderAliveWhileRecording() throws {
        let dir = try makeTempDir("deadwav"); defer { try? FileManager.default.removeItem(at: dir) }
        let u = dir.appendingPathComponent("a.wav")
        let w = try WAVWriter(url: u)
        for _ in 0..<50 { try w.append(samples: [Float](repeating: 0.2, count: 1_600)) }        // 5 s en trozos de 100 ms, y la app «se cae»
        // El módulo `wave` de Python (lo que usa el motor) tiene que ver el audio sin que nadie cerrara el archivo.
        let out = try SmallDisk.run("/usr/bin/python3", ["-c", "import wave,sys; w=wave.open(sys.argv[1]); print(w.getnframes())", u.path])
        XCTAssertGreaterThan(Int(out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0, 16_000 * 4, "el motor leería \(out) fotogramas de un audio de 5 s")
        try w.close()
        XCTAssertEqual(try WAVReader.read(u).samples.count, 80_000)
    }

    func testReaderAcceptsAFileWhoseHeaderNeverGotItsSize() throws {
        let dir = try makeTempDir("deadwav"); defer { try? FileManager.default.removeItem(at: dir) }
        let u = dir.appendingPathComponent("a.wav")
        try rawWAV(u, seconds: 3, headerDataBytes: 0)
        XCTAssertEqual(try WAVReader.read(u).durationSeconds, 3, accuracy: 0.001)
        try rawWAV(u, seconds: 3, headerDataBytes: 0xFFFF_FFF0)          // el tamaño de más: vale lo que haya
        XCTAssertEqual(try WAVReader.read(u).durationSeconds, 3, accuracy: 0.001)
    }

    func testRepairFixesTheHeaderAndTouchesNothingElse() throws {
        let dir = try makeTempDir("deadwav"); defer { try? FileManager.default.removeItem(at: dir) }
        let u = dir.appendingPathComponent("a.wav")
        try rawWAV(u, seconds: 2, headerDataBytes: 0)
        let before = try Data(contentsOf: u)
        XCTAssertTrue(try WAVRepair.repairIfNeeded(u))
        let after = try Data(contentsOf: u)
        XCTAssertEqual(after.count, before.count); XCTAssertEqual(after.dropFirst(44), before.dropFirst(44), "los datos de audio no se tocan")
        let out = try SmallDisk.run("/usr/bin/python3", ["-c", "import wave,sys; print(wave.open(sys.argv[1]).getnframes())", u.path])
        XCTAssertEqual(out.trimmingCharacters(in: .whitespacesAndNewlines), "32000")
        XCTAssertFalse(try WAVRepair.repairIfNeeded(u), "un audio ya bueno no se reescribe")
    }

    func testRepairRefusesAFileThatIsNotOurs() throws {
        let dir = try makeTempDir("deadwav"); defer { try? FileManager.default.removeItem(at: dir) }
        let u = dir.appendingPathComponent("x.wav"); let junk = Data((0..<500).map { UInt8($0 % 251) })
        try junk.write(to: u)
        XCTAssertThrowsError(try WAVRepair.repairIfNeeded(u)); XCTAssertEqual(try Data(contentsOf: u), junk)
    }

    func testOrphanAudioGetsARowAndNothingIsDeleted() throws {
        let b = try bench(ScriptedTranscriber([.text("x")])); defer { b.cleanup() }
        // Una caída a media grabación (cabecera sin cerrar), un audio que ya tiene fila, una carpeta con solo cabecera y un archivo ajeno.
        try rawWAV(b.paths.recordings.appendingPathComponent("1700000000000/output.wav"), seconds: 4, headerDataBytes: 0)
        try rawWAV(b.paths.recordings.appendingPathComponent("1700000001000/output.wav"), seconds: 1, headerDataBytes: 32_000)
        try b.history.insert(RecordingRow(id: "1700000001000", durationMs: 1_000, modelName: "m", rawResult: "ya tiene fila", audioPath: "recordings/1700000001000/output.wav"))
        try FileManager.default.createDirectory(at: b.paths.recordings.appendingPathComponent("1700000002000"), withIntermediateDirectories: true)
        try WAVWriter.header(dataBytes: 0).write(to: b.paths.recordings.appendingPathComponent("1700000002000/output.wav"))
        let junk = Data((0..<500).map { UInt8($0 % 251) })
        try FileManager.default.createDirectory(at: b.paths.recordings.appendingPathComponent("1700000003000"), withIntermediateDirectories: true)
        try junk.write(to: b.paths.recordings.appendingPathComponent("1700000003000/output.wav"))

        XCTAssertEqual(b.controller.recoverOrphanAudio(dryRun: true), 1, "el ensayo cuenta sin escribir")
        XCTAssertEqual(try b.history.count(), 1, "y no deja ninguna fila")
        XCTAssertEqual(b.controller.recoverOrphanAudio(), 1)
        let row = try XCTUnwrap(try b.history.fetch(id: "1700000000000"))
        XCTAssertTrue(row.awaitsTranscription); XCTAssertEqual(row.durationMs, 4_000)
        XCTAssertEqual(row.createdAt.timeIntervalSince1970, 1_700_000_000, accuracy: 0.002)
        XCTAssertEqual(try WAVReader.read(b.paths.recordings.appendingPathComponent("1700000000000/output.wav")).durationSeconds, 4, accuracy: 0.001)
        XCTAssertEqual(try b.history.count(), 2)
        XCTAssertEqual(try Data(contentsOf: b.paths.recordings.appendingPathComponent("1700000003000/output.wav")), junk, "un archivo que no es nuestro no se toca")
        XCTAssertEqual(b.recordingDirs.count, 4, "no se borra ninguna carpeta")
        XCTAssertEqual(b.controller.recoverOrphanAudio(), 0, "idempotente: la segunda vez no crea nada")
    }

    // MARK: I4 · disco lleno

    func testDiskFullPastesWhatThereIsAndSaysTheEndIsMissing() throws {
        let disk = try SmallDisk(mb: 8); defer { disk.detach() }
        let paths = AppPaths(root: disk.mount.appendingPathComponent("datos")); try paths.ensureDirectories()
        try disk.fill(leaveKB: 2560)
        let rec = NoticeRecorder(); let sink = FakeSink()
        let c = DictationController(paths: paths, history: nil, transcriber: FakeTranscriber(texts: ["texto"]), sink: sink, makeSource: { BurstSource(chunks: 100) })
        c.observer = rec
        c.perform(.startCapture, at: SystemClock().now); Thread.sleep(forTimeInterval: 1.0)
        c.perform(.stopAndTranscribe, at: SystemClock().now); _ = c.waitIdle(timeout: 20)
        XCTAssertEqual(sink.inserted, ["texto"], "con el disco lleno se pega lo que haya")
        XCTAssertEqual(rec.errors.last, "Disco lleno: se pegó lo grabado, pero falta el final")
        XCTAssertFalse(rec.states.contains(.pasted), "no puede decir «Pegado» a secas")
    }

    func testDiskFullAtStartBlamesTheDiskAndLeavesNoFolder() throws {
        let disk = try SmallDisk(mb: 8); defer { disk.detach() }
        let paths = AppPaths(root: disk.mount.appendingPathComponent("datos")); try paths.ensureDirectories()
        try disk.fill(leaveKB: 0)
        let rec = NoticeRecorder()
        let c = DictationController(paths: paths, history: nil, transcriber: FakeTranscriber(texts: ["x"]), sink: FakeSink(), makeSource: { FakeAudioSource() })
        c.observer = rec
        c.perform(.startCapture, at: SystemClock().now); c.perform(.stopAndTranscribe, at: SystemClock().now); _ = c.waitIdle(timeout: 10)
        XCTAssertEqual(rec.errors, ["No se pudo guardar el audio: revisa el espacio del disco"])
        XCTAssertFalse(c.isCapturing)
    }

    // MARK: tope de 10 minutos

    func testMaxDuration_warnsOneMinuteBeforeAndStopsAndPastesWhatWasRecorded() throws {
        var cfg = DictationController.Config(); cfg.maxDurationSec = 4; cfg.warnBeforeEndSec = 2
        let rec = NoticeRecorder(); let ended = expectation(description: "ended")
        let b = try bench(ScriptedTranscriber([.text("lo grabado")]), config: cfg, makeSource: { PacedSource(paceMs: 20) }); defer { b.cleanup() }
        b.controller.observer = rec; b.controller.onCaptureEnded = { ended.fulfill() }
        b.controller.perform(.startCapture, at: 0)
        wait(for: [ended], timeout: 10)                                  // nadie suelta la tecla: tiene que parar solo
        XCTAssertTrue(b.controller.waitIdle(timeout: 10))
        XCTAssertFalse(b.controller.isCapturing)
        XCTAssertEqual(b.sink.inserted, ["lo grabado"])
        XCTAssertEqual(rec.noticeTexts.first, "Quedan 2 segundos de grabación")
        XCTAssertEqual(rec.noticeTexts.last, "Límite de 4 segundos: transcribo lo grabado")
        let ms = try XCTUnwrap(try b.history.page(limit: 1).rows.first).durationMs
        XCTAssertGreaterThanOrEqual(ms, 4_000); XCTAssertLessThan(ms, 8_000)
        b.controller.perform(.stopAndTranscribe, at: 9)                 // soltar la tecla después: no pega dos veces
        _ = b.controller.waitIdle(timeout: 5); XCTAssertEqual(b.sink.inserted.count, 1)
    }

    func testMaxDuration_noLimitNoStop() throws {
        var cfg = DictationController.Config(); cfg.maxDurationSec = 0
        let b = try bench(ScriptedTranscriber([.text("x")]), config: cfg, makeSource: { PacedSource(paceMs: 5) }); defer { b.cleanup() }
        b.controller.perform(.startCapture, at: 0); Thread.sleep(forTimeInterval: 0.6)
        XCTAssertTrue(b.controller.isCapturing)
        b.controller.perform(.cancel, at: 1)
    }

    func testMaxDuration_defaultIsTenMinutesWithOneMinuteWarning() {
        let c = DictationController.Config()
        XCTAssertEqual(c.maxDurationSec, 600); XCTAssertEqual(c.warnBeforeEndSec, 60)
        XCTAssertEqual(DurationLimit.warning(remainingSec: 60), "Queda 1 minuto de grabación")
        XCTAssertEqual(DurationLimit.reached(maxSec: 600), "Límite de 10 minutos: transcribo lo grabado")
    }

    func testMaxDuration_handsFreeGestureGoesBackToIdle() throws {
        let rig = try GestureRig(); defer { try? FileManager.default.removeItem(at: rig.paths.root) }
        var capturing: [Bool] = []
        rig.driver.onCapturingChanged = { capturing.append($0) }
        rig.down(); rig.wait(0.1); rig.up(); rig.wait(0.1); rig.down(); rig.wait(0.1); rig.up(); rig.wait(0.7); rig.tick()     // manos libres
        XCTAssertEqual(rig.driver.gesture.state, .locked(since: rig.driver.gesture.state.since))
        rig.driver.captureEndedExternally()
        XCTAssertEqual(rig.driver.gesture.state, .idle); XCTAssertEqual(capturing.last, false, "el tap de Esc se apaga")
        rig.controller.perform(.discard(.tapTooShort), at: 0)
    }

    // MARK: M5 · limpieza lenta

    func testBreakerOpensAfterConsecutiveTimeoutsAndClosesWhenTheModelArrives() {
        let clock = ManualClock(start: 1_000)
        var cfg = CleanupBreaker.Config(); cfg.tripAfter = 3; cfg.probeEvery = 3; cfg.probeAfterSec = 1_000
        let br = CleanupBreaker(config: cfg, clock: clock)
        var changes: [Bool] = []; br.onChange = { changes.append($0) }
        let slow = CleanupResult(text: "x", outcome: .timeout, reason: "budget")
        for _ in 0..<2 { XCTAssertEqual(br.decide(), .wait); br.record(slow) }
        XCTAssertFalse(br.isOpen)
        XCTAssertEqual(br.decide(), .wait); br.record(slow)
        XCTAssertTrue(br.isOpen); XCTAssertEqual(changes, [true])
        XCTAssertEqual(br.decide(), .skip); XCTAssertEqual(br.decide(), .skip)
        XCTAssertEqual(br.decide(), .probe, "cada 3 dictados prueba otra vez")
        br.record(CleanupResult(text: "x", outcome: .model))
        XCTAssertFalse(br.isOpen); XCTAssertEqual(changes, [true, false]); XCTAssertEqual(br.decide(), .wait)
    }

    func testATimeoutThatWasNotWaitedForDoesNotCount_andAProbeThatStillTimesOutKeepsItOpen() {
        let br = CleanupBreaker(config: { var c = CleanupBreaker.Config(); c.tripAfter = 2; c.probeEvery = 2; return c }(), clock: ManualClock(start: 5))
        let slow = CleanupResult(text: "x", outcome: .timeout, reason: "budget")
        br.record(slow); br.record(CleanupResult(text: "x", outcome: .timeout, reason: "no_budget")); XCTAssertFalse(br.isOpen)
        br.record(slow); XCTAssertTrue(br.isOpen)
        XCTAssertEqual(br.decide(), .skip); XCTAssertEqual(br.decide(), .probe); br.record(slow); XCTAssertTrue(br.isOpen)
    }

    func testDictationsStopWaitingForTheModelOnceItIsTooSlow() throws {
        var cfg = DictationController.Config(); cfg.cleanupEnabled = true
        let cleaner = FakeCleaner { t in CleanupResult(text: t, outcome: .timeout, reason: "budget") }
        let b = try bench(ScriptedTranscriber([.text("hola que tal")]), cleaner: cleaner, config: cfg); defer { b.cleanup() }
        for _ in 0..<8 { b.dictate(holdMs: 60); XCTAssertTrue(b.controller.waitIdle(timeout: 10)) }
        XCTAssertEqual(cleaner.budgets.prefix(5).filter { $0 > 0 }.count, 5, "las 5 primeras esperan: es lo que se mide")
        XCTAssertTrue(b.controller.cleanupBreaker.isOpen)
        XCTAssertTrue(cleaner.budgets.suffix(2).contains(0), "con la limpieza lenta se deja de esperar (presupuesto 0 = reglas al instante): \(cleaner.budgets)")
        XCTAssertEqual(b.sink.inserted.count, 8, "todos se pegan igual")
    }
}

private extension KeyGesture.State {
    var since: TimeInterval { if case .locked(let s) = self { return s }; return -1 }
}
