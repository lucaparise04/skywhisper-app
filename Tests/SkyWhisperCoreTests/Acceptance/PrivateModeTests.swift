import XCTest
@testable import SkyWhisperCore

/// Modo privado y recuperación: «no guardar» no deja nada en disco, ni por el camino feliz ni por los de fallo ni al reabrir la app.
final class PrivateModeTests: XCTestCase {
    static let canary = "secretozeta"
    private func cfg(noSave: Bool) -> DictationController.Config { var c = DictationController.Config(); c.noSave = noSave; return c }

    /// Todo archivo bajo `root` (también la base y sus -wal) que contenga la frase, en claro.
    private func filesContaining(_ s: String, under root: URL) -> [String] {
        var out: [String] = []
        let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        while let u = e?.nextObject() as? URL {
            var isDir: ObjCBool = false; FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
            if !isDir.boolValue, let d = try? Data(contentsOf: u), d.range(of: Data(s.utf8)) != nil { out.append(u.path.replacingOccurrences(of: root.path, with: "")) }
        }
        return out
    }

    func testPrivateDictationLeavesNothing_andControl() throws {
        let t = FakeTranscriber(texts: ["\(Self.canary) y más cosas"])
        let b = try DictationBench(transcriber: t, config: cfg(noSave: true))
        b.dictate(); XCTAssertTrue(b.controller.waitIdle(timeout: 10))
        XCTAssertEqual(b.sink.inserted, ["\(Self.canary) y más cosas"], "sí se pega")
        XCTAssertEqual(try b.history.count(), 0, "ninguna fila"); XCTAssertEqual(b.recordingDirs, [], "ningún audio")
        b.history.settleWriter()
        XCTAssertEqual(filesContaining(Self.canary, under: b.dir), [], "ninguna copia del texto en disco")
        b.cleanup()
        // control +: sin modo privado la misma prueba SÍ encuentra la frase (si no, el instrumento no sirve)
        let c = try DictationBench(transcriber: FakeTranscriber(texts: ["\(Self.canary) y más cosas"]), config: cfg(noSave: false))
        c.dictate(); XCTAssertTrue(c.controller.waitIdle(timeout: 10)); c.controller.history?.settleWriter()
        XCTAssertEqual(try c.history.count(), 1); XCTAssertEqual(c.recordingDirs.count, 1)
        XCTAssertFalse(filesContaining(Self.canary, under: c.dir).isEmpty, "control +: la frase aparece en disco sin modo privado")
        c.cleanup()
    }

    func testPrivateWithEngineFailureOrFullQueueLeavesNoAudio() throws {
        let t = FakeTranscriber(); t.shouldFail = true
        let b = try DictationBench(transcriber: t, config: cfg(noSave: true))
        b.dictate(); XCTAssertTrue(b.controller.waitIdle(timeout: 20))
        XCTAssertEqual(b.recordingDirs, [], "fallo del motor"); XCTAssertEqual(try b.history.count(), 0)
        b.cleanup()
        var c = cfg(noSave: true); c.queueMax = 1
        let slow = FakeTranscriber(texts: ["x"], delays: [1.0])
        let q = try DictationBench(transcriber: slow, config: c)
        q.dictate(); q.dictate(); XCTAssertTrue(q.controller.waitIdle(timeout: 20))
        XCTAssertEqual(q.recordingDirs, [], "cola llena"); XCTAssertEqual(try q.history.count(), 0)
        q.cleanup()
    }

    /// La app se cierra (⌘Q, caída, corte de luz) mientras transcribe un dictado privado: el audio queda en disco y al abrir la app NO debe convertirse en una fila.
    func testOrphanRecoveryRespectsPrivateMode() throws {
        let t = FakeTranscriber()
        let b = try DictationBench(transcriber: t, config: cfg(noSave: true))
        let ms = "1800000000123"
        let wav = b.paths.recordings.appendingPathComponent("\(ms)/output.wav")
        try FileManager.default.createDirectory(at: wav.deletingLastPathComponent(), withIntermediateDirectories: true)
        try writeTestWAV(wav, seconds: 3)             // lo que quedó de un dictado privado a medias
        let n = b.controller.recoverOrphanAudio()
        XCTAssertEqual(n, 0, "con el modo privado encendido, el audio huérfano no debe entrar al historial")
        XCTAssertEqual(try b.history.count(), 0)
        b.cleanup()
        // control +: sin modo privado sí se recupera
        let c = try DictationBench(transcriber: t, config: cfg(noSave: false))
        let wav2 = c.paths.recordings.appendingPathComponent("\(ms)/output.wav")
        try FileManager.default.createDirectory(at: wav2.deletingLastPathComponent(), withIntermediateDirectories: true); try writeTestWAV(wav2, seconds: 3)
        XCTAssertEqual(c.controller.recoverOrphanAudio(), 1, "control +"); c.cleanup()
    }

    /// Esc a media grabación en modo privado y no privado: no queda audio.
    func testEscDuringLongCaptureLeavesNothing() throws {
        for noSave in [true, false] {
            let b = try DictationBench(transcriber: FakeTranscriber(), config: cfg(noSave: noSave))
            b.controller.perform(.startCapture, at: SystemClock().now); Thread.sleep(forTimeInterval: 0.3)
            b.controller.perform(.cancel, at: SystemClock().now)
            XCTAssertTrue(b.controller.waitIdle(timeout: 5)); XCTAssertEqual(b.recordingDirs, [], "noSave=\(noSave)"); XCTAssertEqual(try b.history.count(), 0)
            XCTAssertEqual(b.sink.inserted, [])
            b.cleanup()
        }
    }

    /// Dos dictados seguidos con el primero aún transcribiendo: los dos se pegan, en orden, y los dos dejan fila.
    func testTwoDictationsBackToBackKeepOrder() throws {
        let t = FakeTranscriber(texts: ["primero", "segundo"], delays: [0.8, 0])
        let b = try DictationBench(transcriber: t)
        b.dictate(holdMs: 100); b.dictate(holdMs: 100)
        XCTAssertTrue(b.controller.waitIdle(timeout: 20)); b.history.settleWriter()
        XCTAssertEqual(b.sink.inserted, ["primero", "segundo"]); XCTAssertEqual(try b.history.count(), 2); XCTAssertEqual(b.recordingDirs.count, 2)
        b.cleanup()
    }
}
