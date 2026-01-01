import XCTest
@testable import SkyWhisperCore

/// Fugas de descriptores del controlador con motor falso (rápido): N dictados, con y sin troceo, midiendo los descriptores abiertos del proceso.
final class DescriptorLeakTests: XCTestCase {
    private func run(streaming: Bool, n: Int) throws -> (fds: [Int], pastes: Int, dirs: Int) {
        let dir = try makeTempDir("acceptleak"); defer { try? FileManager.default.removeItem(at: dir) }
        let paths = AppPaths(root: dir); try paths.ensureDirectories()
        let history = try HistoryStore(url: paths.history, reserveBytes: testReserveBytes); let sink = FakeSink(); let e = FakeRangeEngine()
        var cfg = DictationController.Config(); cfg.streaming = Synth.short(); cfg.streaming.enabled = streaming; cfg.maxDurationSec = 0
        var src: ScriptedSource!
        let c = DictationController(paths: paths, history: history, transcriber: e, sink: sink, makeSource: { src = ScriptedSource(Synth.audio([(true, 2.2), (false, 0.6), (true, 1), (false, 0.3)])); return src }, config: cfg)
        var fds: [Int] = []
        for i in 0..<n {
            c.perform(.startCapture, at: SystemClock().now)
            XCTAssertEqual(src.delivered.wait(timeout: .now() + 10), .success)
            c.perform(.stopAndTranscribe, at: SystemClock().now)
            XCTAssertTrue(c.waitIdle(timeout: 10))
            if i % (n / 5) == 0 || i == n - 1 { fds.append(HarnessProc.fds()) }
        }
        history.settleWriter()
        let dirs = ((try? FileManager.default.contentsOfDirectory(atPath: paths.recordings.path)) ?? []).count
        return (fds, sink.inserted.count, dirs)
    }

    /// Control: el mismo bucle con `FileAudioSource` (lo que usa la prueba real): si los descriptores crecen aquí, la fuga es del origen de archivo, no del producto.
    func testFileAudioSourceControl() throws {
        let dir = try makeTempDir("acceptleak2"); defer { try? FileManager.default.removeItem(at: dir) }
        let paths = AppPaths(root: dir); try paths.ensureDirectories()
        let history = try HistoryStore(url: paths.history, reserveBytes: testReserveBytes); let sink = FakeSink(); let e = FakeRangeEngine()
        var cfg = DictationController.Config(); cfg.maxDurationSec = 0
        let wav = dir.appendingPathComponent("in.wav"); try writeTestWAV(wav, seconds: 3)
        let c = DictationController(paths: paths, history: history, transcriber: e, sink: sink, makeSource: { try FileAudioSource(url: wav, realTime: false, chunkSamples: 1_600) }, config: cfg)
        var fds: [Int] = []
        for i in 0..<60 {
            c.perform(.startCapture, at: SystemClock().now); Thread.sleep(forTimeInterval: 0.1)
            c.perform(.stopAndTranscribe, at: SystemClock().now); XCTAssertTrue(c.waitIdle(timeout: 10))
            if i % 12 == 0 || i == 59 { fds.append(HarnessProc.fds()) }
        }
        Harness.note("aceptacion", "descriptores con FileAudioSource y motor falso, 60 dictados: \(fds)")
        XCTAssertLessThanOrEqual((fds.last ?? 0) - (fds.first ?? 0), 6, "\(fds)")
    }

    func testDescriptorsDoNotGrowWithDictations() throws {
        for streaming in [false, true] {
            let r = try run(streaming: streaming, n: 100)
            Harness.note("aceptacion", "descriptores tras 100 dictados con motor falso, troceo=\(streaming): \(r.fds) pegados=\(r.pastes) carpetas=\(r.dirs)")
            XCTAssertEqual(r.pastes, 100)
            XCTAssertLessThanOrEqual((r.fds.last ?? 0) - (r.fds.first ?? 0), 6, "troceo=\(streaming): los descriptores crecen \(r.fds)")
        }
    }
}
