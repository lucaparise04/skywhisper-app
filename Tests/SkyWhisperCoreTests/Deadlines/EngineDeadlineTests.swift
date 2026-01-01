import Foundation
import XCTest
@testable import SkyWhisperCore

/// Motor: B1 (reinicio al vencer el plazo), I2 (se calienta solo), I1 (estado único), mensajes por causa (B3).
final class EngineDeadlineTests: XCTestCase {
    private func wav() throws -> URL { let u = try makeTempDir("deadwav").appendingPathComponent("a.wav"); try writeTestWAV(u, seconds: 0.5); return u }
    private func state() throws -> URL { try makeTempDir("deadstate") }

    /// Al vencer el plazo el ayudante viejo MUERE (no queda ocupado con el trabajo abandonado) y hay uno nuevo.
    func testDeadlineKillsTheOldHelperAndStartsANewOne() throws {
        let st = try state(), w = try wav()
        let c = EngineClient(launch: DeadlineHarness.engine("hang-transcribe", state: st)); defer { c.shutdown() }
        _ = try c.hello(timeout: 5)
        let old = try XCTUnwrap(c.processIdentifier)
        XCTAssertThrowsError(try c.transcribe(wav: w, language: nil, bias: nil, timeout: 0.5))
        XCTAssertTrue(DeadlineHarness.wait { !DeadlineHarness.alive(String(old)) }, "el ayudante atascado sigue vivo tras vencer el plazo")
        XCTAssertTrue(DeadlineHarness.wait { c.processIdentifier != nil && c.processIdentifier != old }, "no se lanzó otro ayudante")
        XCTAssertTrue(DeadlineHarness.wait { DeadlineHarness.pids(st).count == 2 }, "pids=\(DeadlineHarness.pids(st))")
    }

    /// B1, control −: un fallo de `clean` NO mata al ayudante (el propio ayudante corta la limpieza en su presupuesto; matarlo a mitad de
    /// cargar Qwen lo dejaría sin cargarlo nunca).
    func testCleanTimeoutDoesNotKillTheHelper() throws {
        let st = try state()
        let c = EngineClient(launch: DeadlineHarness.engine("clean-slow:2", state: st)); defer { c.shutdown() }
        _ = try c.hello(timeout: 5)
        let pid = try XCTUnwrap(c.processIdentifier)
        XCTAssertThrowsError(try c.clean(text: "hola", language: nil, instruction: "x", budgetMs: 100))
        XCTAssertEqual(c.processIdentifier, pid); XCTAssertEqual(c.launchCount, 1)
        XCTAssertTrue(DeadlineHarness.alive(String(pid)))
    }

    /// B1, control −: una petición que vence mientras el ayudante está ocupado con OTRA más antigua (no colgado) no lo mata: la de delante
    /// termina bien. Sin esta regla, un recuento de tokens pedido durante una transcripción larga destruía la transcripción.
    func testARequestWaitingBehindAnEarlierOneDoesNotKillTheBusyHelper() throws {
        let st = try state(), w = try wav()
        let c = EngineClient(launch: DeadlineHarness.engine("slow-transcribe:2", state: st)); defer { c.shutdown() }
        _ = try c.hello(timeout: 5)
        let pid = try XCTUnwrap(c.processIdentifier)
        var first: Result<TranscriptionResult, Error>?
        let done = expectation(description: "first")
        DispatchQueue.global().async { first = Result { try c.transcribe(wav: w, language: nil, bias: nil, timeout: 10) }; done.fulfill() }
        Thread.sleep(forTimeInterval: 0.3)                                          // el ayudante ya está con la primera (2 s)
        XCTAssertThrowsError(try c.countTokens("hola", timeout: 0.4)) { XCTAssertEqual($0 as? EngineError, .timeout(op: "count_tokens")) }
        XCTAssertEqual(c.processIdentifier, pid, "se mató al ayudante por una petición que solo esperaba su turno")
        wait(for: [done], timeout: 10)
        XCTAssertEqual(try first?.get().text, "hola mundo desde el motor de plazos")
        XCTAssertEqual(c.launchCount, 1)
    }

    /// Un calentado colgado tras relanzar (nadie lo espera) también vence: el ayudante se relanza en vez de quedarse atascado para siempre.
    func testARewarmThatNeverAnswersIsCutAndTheHelperReplaced() throws {
        let st = try state(), w = try wav()
        var cfg = EngineClient.Config(); cfg.rewarmTimeoutSec = 0.6
        let c = EngineClient(launch: DeadlineHarness.engine("warm-hangs-on-relaunch", state: st), config: cfg); defer { c.shutdown() }
        _ = try c.hello(timeout: 5); try c.warm()
        kill(try XCTUnwrap(c.processIdentifier), SIGKILL)
        XCTAssertTrue(DeadlineHarness.wait { c.health.status == .down(.died) })
        _ = try? c.transcribe(wav: w, language: nil, bias: nil, timeout: 5)           // relanza: el calentado se cuelga
        XCTAssertTrue(DeadlineHarness.wait(5) { DeadlineHarness.pids(st).count >= 3 }, "el calentado colgado nunca venció: pids=\(DeadlineHarness.pids(st))")
    }

    /// El ayudante que sustituye al atascado se calienta SOLO (la voz y, si estaba apuntada, la limpieza).
    func testHelperRelaunchedAfterDeadlineIsWarmedAgain() throws {
        let st = try state(), w = try wav()
        let c = EngineClient(launch: DeadlineHarness.engine("hang-transcribe", state: st)); defer { c.shutdown() }
        _ = try c.hello(timeout: 5); try c.warm()
        _ = try c.warmCleanup(instruction: "x", languages: ["es", nil])
        XCTAssertThrowsError(try c.transcribe(wav: w, language: nil, bias: nil, timeout: 0.5))
        XCTAssertTrue(DeadlineHarness.wait { DeadlineHarness.ops(st).count >= 8 }, "ops=\(DeadlineHarness.ops(st))")            // voz + limpieza, antes y después
        XCTAssertEqual(Array(DeadlineHarness.ops(st).suffix(3)), ["start", "warm", "warm"], "el relanzado se calienta solo: voz y luego limpieza")
        XCTAssertTrue(DeadlineHarness.wait { c.health.status == .ready }, "estado=\(c.health.status)")
    }

    /// Control −: pedir `warm` en el PRIMER arranque no lo trata como relanzamiento (un solo `warm`, y no dice «reiniciando»).
    func testFirstLaunchIsNotARelaunch() throws {
        let st = try state()
        let c = EngineClient(launch: DeadlineHarness.engine("ok", state: st)); defer { c.shutdown() }
        var seen: [EngineStatus] = []; c.health.onChange = { seen.append($0) }
        try c.warm()
        XCTAssertEqual(DeadlineHarness.ops(st).filter { $0 == "warm" }.count, 1)
        XCTAssertEqual(seen, [.ready], "el primer arranque no pasa por «reiniciando»")
    }

    /// I2, control −: un motor que nunca se calentó no recibe un `warm` que nadie pidió al relanzarse.
    func testNeverWarmedHelperIsNotWarmedOnRelaunch() throws {
        let st = try state(), w = try wav()
        let c = EngineClient(launch: DeadlineHarness.engine("hang-transcribe", state: st)); defer { c.shutdown() }
        _ = try c.hello(timeout: 5)
        XCTAssertThrowsError(try c.transcribe(wav: w, language: nil, bias: nil, timeout: 0.5))
        XCTAssertTrue(DeadlineHarness.wait { DeadlineHarness.pids(st).count == 2 })
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(DeadlineHarness.ops(st).contains("warm"))
    }

    /// El estado cuenta la verdad en cada momento: preparando → listo → caído → (se relanza) listo; reiniciando tras un plazo.
    func testHealthFollowsTheRealEngine() throws {
        let st = try state(), w = try wav()
        let c = EngineClient(launch: DeadlineHarness.engine("ok", state: st)); defer { c.shutdown() }
        XCTAssertEqual(c.health.status, .preparing)
        _ = try c.hello(timeout: 5)
        XCTAssertEqual(c.health.status, .preparing, "contestar `hello` no es estar listo")
        try c.warm(); XCTAssertEqual(c.health.status, .ready)
        kill(try XCTUnwrap(c.processIdentifier), SIGKILL)
        XCTAssertTrue(DeadlineHarness.wait { c.health.status == .down(.died) }, "murió y la app seguía diciendo «listo»: \(c.health.status)")
        _ = try c.transcribe(wav: w, language: nil, bias: nil, timeout: 5)
        XCTAssertTrue(DeadlineHarness.wait { c.health.status == .ready }, "\(c.health.status)")
    }

    func testDeadlineShowsRestartingThenReady() throws {
        let st = try state(), w = try wav()
        let c = EngineClient(launch: DeadlineHarness.engine("hang-transcribe", state: st)); defer { c.shutdown() }
        var seen: [EngineStatus] = []; let lock = NSLock()
        c.health.onChange = { s in lock.lock(); seen.append(s); lock.unlock() }
        _ = try c.hello(timeout: 5); try c.warm()
        XCTAssertThrowsError(try c.transcribe(wav: w, language: nil, bias: nil, timeout: 0.5))
        XCTAssertTrue(DeadlineHarness.wait { c.health.status == .ready })
        lock.lock(); defer { lock.unlock() }
        XCTAssertTrue(seen.contains(.restarting(.stuck)), "\(seen)")
        XCTAssertEqual(seen.last, .ready)
    }

    /// Sin modelo, `warm` falla con un error del ayudante y el estado dice «falta el modelo», no «listo».
    func testMissingModelIsDownNotReady() throws {
        let st = try state()
        let c = EngineClient(launch: DeadlineHarness.engine("warm-error:hfvalidationerror", state: st)); defer { c.shutdown() }
        XCTAssertThrowsError(try c.warm())
        XCTAssertEqual(c.health.status, .down(.missingModel))
        XCTAssertEqual(c.health.status.message, "Falta el modelo de voz")
    }

    func testMissingHelperIsDown() {
        let c = EngineClient(launch: EngineLaunch(executable: URL(fileURLWithPath: "/nonexistent/python"), arguments: []))
        XCTAssertThrowsError(try c.hello(timeout: 2))
        XCTAssertEqual(c.health.status, .down(.missingHelper))
    }

    func testTooManyRestartsIsDown() throws {
        let w = try wav()
        var cfg = EngineClient.Config(); cfg.restartMax = 1
        let bad = EngineClient(launch: EngineLaunch(executable: URL(fileURLWithPath: "/usr/bin/false"), arguments: []), config: cfg); defer { bad.shutdown() }
        for _ in 0..<6 { _ = try? bad.transcribe(wav: w, language: nil, bias: nil, timeout: 1); Thread.sleep(forTimeInterval: 0.1) }
        XCTAssertEqual(bad.health.status, .down(.tooManyRestarts))
        XCTAssertLessThanOrEqual(bad.launchCount, 2, "el tope de relanzamientos por minuto se conserva")
    }

    /// El reinicio por plazo respeta el tope de relanzamientos por minuto: un motor que siempre se cuelga no entra en bucle.
    func testRestartCapStillHoldsWhenTheHelperAlwaysHangs() throws {
        let st = try state(), w = try wav()
        var cfg = EngineClient.Config(); cfg.restartMax = 2
        let c = EngineClient(launch: DeadlineHarness.engine("hang-transcribe", state: st), config: cfg); defer { c.shutdown() }
        var sawCap = false
        for _ in 0..<8 {
            do { _ = try c.transcribe(wav: w, language: nil, bias: nil, timeout: 0.3) } catch EngineError.tooManyRestarts { sawCap = true; break } catch {}
        }
        XCTAssertTrue(sawCap)
        XCTAssertLessThanOrEqual(c.launchCount, 3)
        XCTAssertEqual(c.health.status, .down(.tooManyRestarts))
    }

    // MARK: mensajes por causa (B3)

    func testMessagesDistinguishTheCause() {
        XCTAssertTrue(TranscriptionFailure.message(for: EngineError.launchFailed("x")).contains("ayudante"))
        XCTAssertTrue(TranscriptionFailure.message(for: EngineError.remote(code: "hfvalidationerror")).contains("modelo"))
        XCTAssertTrue(TranscriptionFailure.message(for: EngineError.timeout(op: "transcribe")).contains("tardó"))
        XCTAssertTrue(TranscriptionFailure.message(for: EngineError.died).contains("se cerró"))
        XCTAssertTrue(TranscriptionFailure.message(for: EngineError.tooManyRestarts).contains("se cierra solo"))
        for e in [EngineError.died, .timeout(op: "x"), .launchFailed("x")] {
            XCTAssertTrue(TranscriptionFailure.message(for: e).contains("Biblioteca"), "el mensaje no dice dónde está el audio")
        }
        XCTAssertEqual(Set([EngineError.died, .timeout(op: "x"), .launchFailed("x"), .remote(code: "hfvalidationerror")].map { $0.userMessage }).count, 4)
    }

    func testRetryableCauses() {
        for e in [EngineError.timeout(op: "x"), .died, .notRunning, .badResponse] { XCTAssertTrue(e.isRetryable, "\(e)") }
        for e in [EngineError.launchFailed("x"), .tooManyRestarts, .remote(code: "hfvalidationerror")] { XCTAssertFalse(e.isRetryable, "\(e)") }
    }

    func testStatusTextsAreInPlainWords() {
        XCTAssertEqual(EngineStatus.ready.message, "Listo"); XCTAssertEqual(EngineStatus.preparing.short, "Preparando…")
        XCTAssertTrue(EngineStatus.restarting(.stuck).message.contains("atascado"))
        XCTAssertNotNil(EngineStatus.restarting(.died).pillNote); XCTAssertNil(EngineStatus.ready.pillNote)
        XCTAssertTrue(EngineStatus.down(.died).isProblem); XCTAssertFalse(EngineStatus.preparing.isProblem)
    }
}
