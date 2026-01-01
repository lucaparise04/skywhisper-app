import XCTest
@testable import SkyWhisperCore

/// De punta a punta en el controlador (sin micrófono ni teclado): lo que el usuario ve es lo mismo que antes —el texto se pega UNA vez, entero y al
/// final—, pero el motor ya fue transcribiendo mientras se hablaba.
final class StreamedDictationTests: XCTestCase {
    private struct Rig {
        let controller: DictationController
        let sink: FakeSink
        let engine: FakeRangeEngine
        let history: HistoryStore
        let paths: AppPaths
    }

    private func rig(_ engine: FakeRangeEngine, streaming: Bool = true, source: @escaping () -> AudioSource) throws -> Rig {
        let dir = try makeTempDir("v3")
        let paths = AppPaths(root: dir)
        try paths.ensureDirectories()
        let history = try HistoryStore(url: paths.history, reserveBytes: testReserveBytes)
        let sink = FakeSink()
        var cfg = DictationController.Config()
        cfg.streaming = Synth.short(); cfg.streaming.enabled = streaming; cfg.maxDurationSec = 0
        let c = DictationController(paths: paths, history: history, transcriber: engine, sink: sink, makeSource: source, config: cfg)
        return Rig(controller: c, sink: sink, engine: engine, history: history, paths: paths)
    }

    private func dictate(_ r: Rig, _ src: ScriptedSource) {
        r.controller.perform(.startCapture, at: ProcessInfo.processInfo.systemUptime)
        XCTAssertEqual(src.delivered.wait(timeout: .now() + 10), .success)
        r.controller.perform(.stopAndTranscribe, at: ProcessInfo.processInfo.systemUptime)
        XCTAssertTrue(r.controller.waitIdle(timeout: 10))
    }

    /// Dos frases con una pausa: el motor transcribe la primera durante el dictado, la cola al soltar, y el texto se pega una sola vez, unido.
    func testPastesOnceWholeAtTheEnd() throws {
        let e = FakeRangeEngine(); e.texts = ["Primera parte.", "Segunda parte."]
        let src = ScriptedSource(Synth.audio([(true, 4), (false, 0.6), (true, 3), (false, 0.0)]))
        let r = try rig(e, source: { src })
        dictate(r, src)
        XCTAssertEqual(r.sink.inserted, ["Primera parte. Segunda parte."], "una sola vez y entero")
        XCTAssertGreaterThanOrEqual(e.calls.count, 2)
        XCTAssertEqual(e.wholeFileCalls, 0, "no hizo falta transcribir el archivo entero")
        XCTAssertEqual(r.controller.lastChunks, 2)
        let id = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: r.paths.recordings.path).first)
        let row = try XCTUnwrap(r.history.fetch(id: id))
        XCTAssertEqual(row.result, "Primera parte. Segunda parte.")
        let timings = try XCTUnwrap(row.timingsJson)
        XCTAssertTrue(timings.contains("\"chunks\":2"), timings)
    }

    /// El texto no se escribe a medias: mientras el usuario sigue hablando, aunque ya haya trozos transcritos, el pegado no recibe nada.
    func testNothingIsPastedWhileStillTalking() throws {
        let e = FakeRangeEngine(); e.texts = ["Primera parte."]
        let src = ScriptedSource(Synth.audio([(true, 4), (false, 0.6), (true, 3)]))
        let r = try rig(e, source: { src })
        r.controller.perform(.startCapture, at: ProcessInfo.processInfo.systemUptime)
        XCTAssertEqual(src.delivered.wait(timeout: .now() + 10), .success)
        let deadline = Date().addingTimeInterval(5)
        while e.calls.isEmpty, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertFalse(e.calls.isEmpty, "el primer trozo ya está en el motor con el usuario aún hablando")
        XCTAssertEqual(r.sink.inserted, [], "y todavía no se ha pegado nada")
        r.controller.perform(.stopAndTranscribe, at: ProcessInfo.processInfo.systemUptime)
        XCTAssertTrue(r.controller.waitIdle(timeout: 10))
        XCTAssertEqual(r.sink.inserted.count, 1)
    }

    /// Si un trozo falla (motor caído, plazo), se transcribe el archivo entero por el camino de siempre y el texto sale igual.
    func testChunkFailureFallsBackToWholeFile() throws {
        let e = FakeRangeEngine(); e.failOnCall = 0; e.wholeText = "Todo el texto del archivo."
        let src = ScriptedSource(Synth.audio([(true, 4), (false, 0.6), (true, 3)]))
        let r = try rig(e, source: { src })
        dictate(r, src)
        XCTAssertEqual(r.sink.inserted, ["Todo el texto del archivo."])
        XCTAssertEqual(e.wholeFileCalls, 1)
    }

    /// Decisión del director (16-dic): de fábrica el troceo está APAGADO (solo `SW_TROCEO=1` lo enciende) y la app, con su configuración por omisión,
    /// transcribe el archivo entero aunque el motor sepa de tramos.
    func testStreamingIsOffByDefault() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["SW_TROCEO"] == "1", "SW_TROCEO=1 en el entorno")
        XCTAssertFalse(StreamingConfig().enabled)
        XCTAssertFalse(DictationController.Config().streaming.enabled)
        let e = FakeRangeEngine(); e.wholeText = "entero"
        let src = ScriptedSource(Synth.audio([(true, 4), (false, 0.6), (true, 3)]))
        let dir = try makeTempDir("v3off"); let paths = AppPaths(root: dir); try paths.ensureDirectories()
        let sink = FakeSink()
        let c = DictationController(paths: paths, history: nil, transcriber: e, sink: sink, makeSource: { src }, config: DictationController.Config())
        c.perform(.startCapture, at: ProcessInfo.processInfo.systemUptime)
        XCTAssertEqual(src.delivered.wait(timeout: .now() + 10), .success)
        c.perform(.stopAndTranscribe, at: ProcessInfo.processInfo.systemUptime)
        XCTAssertTrue(c.waitIdle(timeout: 10))
        XCTAssertEqual(e.calls.count, 0); XCTAssertEqual(e.wholeFileCalls, 1); XCTAssertEqual(sink.inserted, ["entero"])
    }

    /// Control −: con el troceo apagado nada llega por tramos y se transcribe el archivo entero, como antes de la transcripción por tramos.
    func testStreamingOffTranscribesWholeFile() throws {
        let e = FakeRangeEngine(); e.wholeText = "entero"
        let src = ScriptedSource(Synth.audio([(true, 4), (false, 0.6), (true, 3)]))
        let r = try rig(e, streaming: false, source: { src })
        dictate(r, src)
        XCTAssertEqual(e.calls.count, 0)
        XCTAssertEqual(e.wholeFileCalls, 1)
        XCTAssertEqual(r.sink.inserted, ["entero"])
    }

    /// Esc a media grabación: no se pega nada, no queda fila ni audio, y lo que el motor tuviera a medias no vuelve después.
    func testEscDuringStreamingDiscardsEverything() throws {
        let e = FakeRangeEngine(); e.texts = ["Primera parte."]; e.delay = 0.1
        let src = ScriptedSource(Synth.audio([(true, 4), (false, 0.6), (true, 4), (false, 0.6), (true, 2)]))
        let r = try rig(e, source: { src })
        r.controller.perform(.startCapture, at: ProcessInfo.processInfo.systemUptime)
        XCTAssertEqual(src.delivered.wait(timeout: .now() + 10), .success)
        r.controller.perform(.cancel, at: ProcessInfo.processInfo.systemUptime)
        XCTAssertTrue(r.controller.waitIdle(timeout: 10))
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(r.sink.inserted, [])
        XCTAssertEqual(try r.history.count(), 0)
        XCTAssertEqual(((try? FileManager.default.contentsOfDirectory(atPath: r.paths.recordings.path)) ?? []).count, 0)
        XCTAssertEqual(e.calls.count, 1, "el trozo que ya estaba en el motor termina; los que esperaban detrás no empiezan")
    }

    /// Dos dictados seguidos: cada uno con su troceo y su texto, en orden.
    func testTwoBackToBackDictations() throws {
        let e = FakeRangeEngine(); e.texts = ["Uno.", "Dos.", "Tres.", "Cuatro."]
        var sources: [ScriptedSource] = []
        let make: () -> AudioSource = {
            let s = ScriptedSource(Synth.audio([(true, 4), (false, 0.6), (true, 3)])); sources.append(s); return s
        }
        let r = try rig(e, source: make)
        for _ in 0..<2 {
            r.controller.perform(.startCapture, at: ProcessInfo.processInfo.systemUptime)
            XCTAssertEqual(sources.last!.delivered.wait(timeout: .now() + 10), .success)
            r.controller.perform(.stopAndTranscribe, at: ProcessInfo.processInfo.systemUptime)
        }
        XCTAssertTrue(r.controller.waitIdle(timeout: 15))
        XCTAssertEqual(r.sink.inserted.count, 2)
        XCTAssertEqual(r.sink.inserted[0], "Uno. Dos.")
    }

    /// Una grabación sin voz: no se llama al motor y la puerta dice «sin voz» (no se pega ni hay fila).
    func testSilenceNeverReachesTheEngine() throws {
        let e = FakeRangeEngine()
        let src = ScriptedSource(Synth.audio([(false, 3)]))
        let r = try rig(e, source: { src })
        dictate(r, src)
        XCTAssertEqual(e.calls.count, 0)
        XCTAssertEqual(r.sink.inserted, [])
        XCTAssertEqual(try r.history.count(), 0)
    }
}
