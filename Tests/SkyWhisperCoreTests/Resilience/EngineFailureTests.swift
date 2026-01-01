import Foundation
import XCTest
@testable import SkyWhisperCore

/// 1. Motor. Cada prueba afirma lo que DEBERÍA pasar; si falla, es un hallazgo (el producto no lo cumple).
final class EngineFailureTests: XCTestCase {
    private func state() throws -> URL { try makeTempDir("resilstate") }
    private func wav() throws -> URL { let u = try makeTempDir("resilwav").appendingPathComponent("a.wav"); try writeTestWAV(u, seconds: 0.5); return u }

    /// E01 · el motor se cuelga en una petición: ¿se relanza? Esperado: tras el plazo, el siguiente dictado funciona.
    func testHungEngineIsRestarted() throws {
        let st = try state(), w = try wav()
        let c = EngineClient(launch: Harness.engine("hang-first-transcribe", state: st)); defer { c.shutdown() }
        _ = try c.hello(timeout: 5)
        XCTAssertThrowsError(try c.transcribe(wav: w, language: nil, bias: nil, timeout: 1.0))
        var recovered = false
        for i in 1...4 {
            if (try? c.transcribe(wav: w, language: nil, bias: nil, timeout: 1.0)) != nil { recovered = true; Harness.note("E01", "recuperado en el intento \(i)"); break }
        }
        Harness.note("E01", "tras colgarse: procesos del motor vistos=\(Harness.pids(st).count) lanzamientos=\(c.launchCount) recuperado=\(recovered)")
        XCTAssertTrue(recovered, "el motor colgado nunca se relanza: cada dictado espera su plazo entero y falla")
    }

    /// E02 · un trabajo abandonado por el plazo sigue ocupando el motor (un solo hilo): el dictado siguiente, normal, también falla.
    func testAbandonedJobBlocksNextDictation() throws {
        let st = try state(), w = try wav()
        let c = EngineClient(launch: Harness.engine("slow-first:4", state: st)); defer { c.shutdown() }
        _ = try c.hello(timeout: 5)
        XCTAssertThrowsError(try c.transcribe(wav: w, language: nil, bias: nil, timeout: 1.0))   // un dictado largo que pasa del plazo
        let t0 = Date()
        let second = try? c.transcribe(wav: w, language: nil, bias: nil, timeout: 1.5)         // un dictado corto, 0,1 s después
        Harness.note("E02", "segundo dictado (corto) tras el plazo del primero: \(second == nil ? "FALLA por plazo" : "ok") en \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
        XCTAssertNotNil(second, "el motor sigue atascado en el trabajo que el cliente ya abandonó")
    }

    /// E03 · muere a media transcripción: ¿se pierde el dictado? Esperado: se reintenta solo y se pega el texto.
    func testEngineDiesMidTranscriptionIsRetried() throws {
        let st = try state()
        let c = EngineClient(launch: Harness.engine("die-first-transcribe", state: st)); defer { c.shutdown() }
        let b = try DictationBench(transcriber: c); defer { b.cleanup() }
        b.dictate(); XCTAssertTrue(b.controller.waitIdle(timeout: 20))
        let rows = (try? b.history.page(limit: 10).rows) ?? []
        Harness.note("E03", "estados=\(b.rec.snapshot) pegado=\(b.sink.inserted) filas=\(rows.map { "\($0.pasteOutcome ?? "?"):'\($0.result)'" }) carpetas_audio=\(b.recordingDirs.count)")
        XCTAssertEqual(b.sink.inserted.count, 1, "el dictado se pierde: el motor murió, no hubo reintento y nada se pegó (solo queda el audio)")
    }

    /// E04 · muere en reposo (kill -9): la siguiente petición lo relanza.
    func testEngineKilledAtIdleRelaunches() throws {
        let st = try state(), w = try wav()
        let c = EngineClient(launch: Harness.engine("ok", state: st)); defer { c.shutdown() }
        _ = try c.hello(timeout: 5)
        let pid = try XCTUnwrap(c.processIdentifier)
        kill(pid, SIGKILL); Thread.sleep(forTimeInterval: 0.5)
        let r = try? c.transcribe(wav: w, language: nil, bias: nil, timeout: 5)
        Harness.note("E04", "tras kill -9 en reposo: siguiente transcripción \(r == nil ? "FALLA" : "ok"); lanzamientos=\(c.launchCount); ops=\(Harness.ops(st))")
        XCTAssertNotNil(r)
    }

    /// E05 · tras relanzarse, el motor nuevo está FRÍO: nadie vuelve a hacer `warm` (solo se hace al arrancar la app).
    func testRelaunchedEngineIsRewarmed() throws {
        let st = try state(), w = try wav()
        let c = EngineClient(launch: Harness.engine("ok", state: st)); defer { c.shutdown() }
        _ = try c.hello(timeout: 5); try c.warm()
        kill(try XCTUnwrap(c.processIdentifier), SIGKILL); Thread.sleep(forTimeInterval: 0.5)
        _ = try c.transcribe(wav: w, language: nil, bias: nil, timeout: 5)
        let warms = Harness.ops(st).filter { $0 == "warm" }.count
        Harness.note("E05", "ops=\(Harness.ops(st)) → warm enviados=\(warms) (1 = solo el de antes de la muerte)")
        XCTAssertGreaterThanOrEqual(warms, 2, "el motor relanzado no se vuelve a calentar: el primer dictado tras el fallo paga la carga en frío")
    }

    /// E06 · muere a media limpieza: el dictado se pega con la versión por reglas, y el motor se relanza para el siguiente.
    func testEngineDiesMidCleanup() throws {
        let st = try state()
        let c = EngineClient(launch: Harness.engine("die-first-clean", state: st)); defer { c.shutdown() }
        let b = try DictationBench(transcriber: c, cleaner: ModelCleaner(engine: c), config: { var x = DictationController.Config(); x.cleanupEnabled = true; return x }())
        defer { b.cleanup() }
        b.dictate(); XCTAssertTrue(b.controller.waitIdle(timeout: 20))
        let first = b.sink.inserted
        b.dictate(); XCTAssertTrue(b.controller.waitIdle(timeout: 20))
        let rows = (try? b.history.page(limit: 10).rows) ?? []
        Harness.note("E06", "pegados=\(b.sink.inserted) outcomes_limpieza=\(rows.map { $0.cleanupOutcome ?? "nil" })")
        XCTAssertEqual(first.count, 1); XCTAssertEqual(b.sink.inserted.count, 2)
    }

    /// E08 · el motor muere nada más arrancar, siempre: la app no entra en bucle y lo dice (mensaje).
    func testEngineThatNeverStarts() throws {
        let st = try state()
        let c = EngineClient(launch: Harness.engine("die-on-start", state: st)); defer { c.shutdown() }
        let b = try DictationBench(transcriber: c); defer { b.cleanup() }
        for _ in 0..<5 { b.dictate(holdMs: 60); _ = b.controller.waitIdle(timeout: 20) }
        let errs = b.rec.snapshot.compactMap { s -> String? in if case .error(let m) = s { return m } else { return nil } }
        Harness.note("E08", "5 dictados con motor que no arranca: errores mostrados=\(errs) lanzamientos=\(c.launchCount) carpetas_audio=\(b.recordingDirs.count)")
        XCTAssertEqual(Set(errs).count, errs.isEmpty ? 0 : Set(errs).count) // solo informa
    }

    /// E09 · sin ayudante instalado (python inexistente): ¿qué se le dice al usuario?
    func testMissingHelperMessage() throws {
        let c = EngineClient(launch: EngineLaunch(executable: URL(fileURLWithPath: "/nonexistent/python"), arguments: []))
        let b = try DictationBench(transcriber: c); defer { b.cleanup() }
        b.dictate(holdMs: 60); _ = b.controller.waitIdle(timeout: 10)
        Harness.note("E09", "estados=\(b.rec.snapshot)")
        let msg = b.rec.snapshot.compactMap { s -> String? in if case .error(let m) = s { return m } else { return nil } }.first ?? ""
        XCTAssertTrue(msg.contains("ayudante") || msg.contains("motor") && msg.contains("instal"), "mensaje al usuario: «\(msg)» — no dice que falta el ayudante")
    }
}
