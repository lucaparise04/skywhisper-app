import Foundation
import XCTest
@testable import SkyWhisperCore

/// Dictado: cola, ids, WAV a medio escribir, Esc a nivel de núcleo.
final class DictationEdgeCaseTests: XCTestCase {
    /// E10 · cola llena (3 en proceso): el 4.º dictado se rechaza. Esperado: su audio sigue siendo recuperable DESDE la app (fila en el historial).
    func testQueueFullKeepsAudioAndRow() throws {
        let t = FakeTranscriber(texts: ["uno"], delays: [1.2, 1.2, 1.2, 1.2, 1.2])
        let b = try DictationBench(transcriber: t); defer { b.cleanup() }
        for _ in 0..<5 { b.dictate(holdMs: 60); Thread.sleep(forTimeInterval: 0.05) }
        XCTAssertTrue(b.controller.waitIdle(timeout: 30))
        let rows = try b.history.count()
        let errs = b.rec.snapshot.compactMap { s -> String? in if case .error(let m) = s { return m } else { return nil } }
        Harness.note("E10", "5 dictados seguidos con motor lento: carpetas_audio=\(b.recordingDirs.count) filas_historial=\(rows) rechazados=\(b.controller.droppedForQueue) mensajes=\(errs)")
        XCTAssertEqual(rows, b.recordingDirs.count, "audio guardado sin fila: «el audio queda guardado» pero el usuario no lo ve en la Biblioteca")
    }

    /// E11 · dos dictados seguidos y 40 seguidos: ids únicos, una fila por dictado, ninguna carpeta huérfana.
    func testBackToBackDictations() throws {
        let b = try DictationBench(transcriber: FakeTranscriber(texts: ["hola"])); defer { b.cleanup() }
        for _ in 0..<40 { b.dictate(holdMs: 2); _ = b.controller.waitIdle(timeout: 10) }
        let rows = try b.history.count()
        Harness.note("E11", "40 dictados de 2 ms: filas=\(rows) carpetas=\(b.recordingDirs.count) únicas=\(Set(b.recordingDirs).count) pegados=\(b.sink.inserted.count)")
        XCTAssertEqual(rows, 40); XCTAssertEqual(Set(b.recordingDirs).count, 40)
    }

    /// E12 · el WAV solo corrige su cabecera al cerrar: tras una caída a media grabación, el audio existe pero se lee como 0 muestras.
    func testWavHalfWrittenIsReadable() throws {
        let dir = try makeTempDir("resilwav"); defer { try? FileManager.default.removeItem(at: dir) }
        let u = dir.appendingPathComponent("a.wav")
        let w = try WAVWriter(url: u)
        try w.append(samples: (0..<(16_000 * 20)).map { 0.2 * sin(Float($0) * 0.05) })      // 20 s grabados, sin cerrar (= caída)
        let onDisk = (try FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0
        let read = try WAVReader.read(u)
        Harness.note("E12", "WAV sin cerrar: bytes en disco=\(onDisk) (≈\(Double(onDisk - 44) / 32000) s de audio) · lo que lee WAVReader=\(read.durationSeconds) s")
        try w.close()
        XCTAssertGreaterThan(read.durationSeconds, 15, "tras una caída el audio grabado queda ilegible (cabecera con 0 bytes de datos)")
    }

    /// E13 · Esc en el núcleo (control positivo): cancela en grabación, en espera de doble toque y en manos libres; sin pegar ni fila.
    func testEscCancelsAtCoreLevel() throws {
        for scenario in ["hold", "tapPending", "locked"] {
            let rig = try GestureRig(); defer { try? FileManager.default.removeItem(at: rig.paths.root) }
            switch scenario {
            case "hold": rig.down(); rig.wait(0.1)
            case "tapPending": rig.down(); rig.wait(0.1); rig.up(); rig.wait(0.1)
            default: rig.down(); rig.wait(0.1); rig.up(); rig.wait(0.1); rig.down(); rig.wait(0.1); rig.up(); rig.wait(0.7); rig.tick()
            }
            XCTAssertTrue(rig.controller.isCapturing, scenario)
            rig.esc(); rig.settle()
            XCTAssertFalse(rig.controller.isCapturing, scenario); XCTAssertEqual(rig.sink.inserted.count, 0); XCTAssertEqual(rig.rows(), 0)
            XCTAssertEqual(rig.recordingDirs(), 0, "\(scenario): quedó audio huérfano")
            Harness.note("E13", "Esc en \(scenario): cancela=ok, pegados=0, filas=0, carpetas=\(rig.recordingDirs())")
        }
    }

    /// E13b · control negativo del instrumento: sin Esc, el mismo recorrido SÍ pega (la prueba puede fallar).
    func testWithoutEscItPastes() throws {
        let rig = try GestureRig(); defer { try? FileManager.default.removeItem(at: rig.paths.root) }
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        XCTAssertEqual(rig.sink.inserted.count, 1); XCTAssertEqual(rig.rows(), 1)
        Harness.note("E13b", "control negativo: sin Esc se pega (1) y hay fila (1)")
    }

    /// E14 · Esc tras soltar (ya procesando): no cancela nada, el dictado se pega igual. Por diseño el tap de Esc solo vive mientras se graba.
    func testEscAfterReleaseDoesNotCancel() throws {
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["hola"], delays: [0.5])); defer { try? FileManager.default.removeItem(at: rig.paths.root) }
        rig.down(); rig.wait(0.5); rig.up(); rig.esc(); rig.settle()
        Harness.note("E14", "Esc justo después de soltar: pegados=\(rig.sink.inserted.count) (no se puede cancelar un dictado ya enviado)")
        XCTAssertEqual(rig.sink.inserted.count, 1)
    }
}
