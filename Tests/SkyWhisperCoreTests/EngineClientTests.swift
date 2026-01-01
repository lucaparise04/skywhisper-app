import XCTest
@testable import SkyWhisperCore

final class EngineClientTests: XCTestCase {
    private func wav() throws -> (URL, URL) {
        let dir = try makeTempDir("eng"); let u = dir.appendingPathComponent("a.wav"); try writeTestWAV(u, seconds: 0.3); return (dir, u)
    }

    func testHelloAndTranscribeAgainstFakeEngine() throws {
        let (dir, u) = try wav(); defer { try? FileManager.default.removeItem(at: dir) }
        let c = EngineClient(launch: fakeEngineLaunch(mode: "ok")); defer { c.shutdown() }
        let hello = try c.hello(timeout: 10)
        XCTAssertEqual(hello["protocol"] as? Int, 1)
        let r = try c.transcribe(wav: u, language: nil, bias: nil, timeout: 10)
        XCTAssertEqual(r.text, "hola mundo desde el ayudante falso"); XCTAssertEqual(r.language, "es")
    }

    /// S1 M-1: con la comprobación previa en «no», el ayudante no se lanza (0 procesos), la salud dice «alterado» y el mensaje sale en 3 idiomas.
    func testFailedPreflightNeverLaunchesTheEngine() {
        var launch = fakeEngineLaunch(mode: "ok"); launch.preflight = { false }
        let c = EngineClient(launch: launch); defer { c.shutdown() }
        XCTAssertThrowsError(try c.hello(timeout: 2)) { XCTAssertEqual($0 as? EngineError, .sealBroken) }
        XCTAssertNil(c.processIdentifier); XCTAssertEqual(c.launchCount, 0)
        XCTAssertEqual(c.health.status, .down(.tampered))
        XCTAssertFalse(EngineError.sealBroken.isRetryable)
        for l in ["es", "it", "en"] { L10n.withLanguage(l) {
            XCTAssertFalse(c.health.status.message.contains("⟦"), l); XCTAssertFalse(c.health.status.short.contains("⟦"), l)
            XCTAssertFalse(EngineError.sealBroken.userMessage.contains("⟦"), l)
        } }
    }

    func testPassingPreflightLaunchesOnceAndIsAskedOnEveryLaunch() throws {
        final class Counter: @unchecked Sendable { var n = 0; let l = NSLock(); func hit() { l.lock(); n += 1; l.unlock() } }
        let counter = Counter()
        var launch = fakeEngineLaunch(mode: "ok"); launch.preflight = { counter.hit(); return true }
        let c = EngineClient(launch: launch); defer { c.shutdown() }
        _ = try c.hello(timeout: 10); _ = try c.hello(timeout: 10)
        XCTAssertEqual(c.launchCount, 1); XCTAssertEqual(counter.n, 1, "se pregunta una vez por lanzamiento, no por petición")
        XCTAssertNotNil(c.processIdentifier)
    }

    func testDeadEngineBinaryFailsToLaunch() {
        let c = EngineClient(launch: EngineLaunch(executable: URL(fileURLWithPath: "/nonexistent/engine"), arguments: []))
        XCTAssertThrowsError(try c.hello(timeout: 2)) { e in
            guard case EngineError.launchFailed = e else { return XCTFail("\(e)") }
        }
    }

    func testEngineDyingMidRequestReportsDiedAndRelaunches() throws {
        let (dir, u) = try wav(); defer { try? FileManager.default.removeItem(at: dir) }
        let c = EngineClient(launch: fakeEngineLaunch(mode: "die-on-transcribe")); defer { c.shutdown() }
        XCTAssertThrowsError(try c.transcribe(wav: u, language: nil, bias: nil, timeout: 10)) {
            XCTAssertEqual($0 as? EngineError, .died)
        }
        XCTAssertNil(c.processIdentifier)
        _ = try c.hello(timeout: 10)                               // se relanza solo en la petición siguiente
        XCTAssertEqual(c.launchCount, 2)
    }

    func testRequestDeadlineThrowsTimeoutAndLateAnswerIsDiscarded() throws {
        let (dir, u) = try wav(); defer { try? FileManager.default.removeItem(at: dir) }
        let c = EngineClient(launch: fakeEngineLaunch(mode: "slow:1.5")); defer { c.shutdown() }
        _ = try c.hello(timeout: 10)
        XCTAssertThrowsError(try c.transcribe(wav: u, language: nil, bias: nil, timeout: 0.3)) {
            XCTAssertEqual($0 as? EngineError, .timeout(op: "transcribe"))
        }
        Thread.sleep(forTimeInterval: 1.5)                          // llega la respuesta tardía y no rompe nada
        XCTAssertEqual(try c.transcribe(wav: u, language: nil, bias: nil, timeout: 10).text, "hola mundo desde el ayudante falso")
    }

    func testHangingEngineIsCutByDeadline() throws {
        let (dir, u) = try wav(); defer { try? FileManager.default.removeItem(at: dir) }
        let c = EngineClient(launch: fakeEngineLaunch(mode: "hang-on-transcribe")); defer { c.shutdown() }
        let t0 = Date()
        XCTAssertThrowsError(try c.transcribe(wav: u, language: nil, bias: nil, timeout: 0.5)) {
            XCTAssertEqual($0 as? EngineError, .timeout(op: "transcribe"))
        }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 3)
    }

    func testRestartLimitStopsRelaunchLoop() throws {
        var cfg = EngineClient.Config(); cfg.restartMax = 2; cfg.restartWindowSec = 60
        let c = EngineClient(launch: fakeEngineLaunch(mode: "die-after-hello"), config: cfg); defer { c.shutdown() }
        var failures = 0
        for _ in 0..<8 {
            do { _ = try c.hello(timeout: 5); Thread.sleep(forTimeInterval: 0.3) } catch EngineError.tooManyRestarts { failures += 1; break } catch { Thread.sleep(forTimeInterval: 0.3) }
        }
        XCTAssertEqual(failures, 1)
        XCTAssertLessThanOrEqual(c.launchCount, 3)                  // restartMax + 1 arranques como máximo
    }

    func testRemoteErrorIsSurfaced() throws {
        let c = EngineClient(launch: fakeEngineLaunch(mode: "ok")); defer { c.shutdown() }
        XCTAssertThrowsError(try c.request("operacion-que-no-existe", timeout: 5)) {
            XCTAssertEqual($0 as? EngineError, .remote(code: "unknown_op"))
        }
    }

    func testEmptyTextFromEngineIsReturnedAsEmpty() throws {
        let (dir, u) = try wav(); defer { try? FileManager.default.removeItem(at: dir) }
        let c = EngineClient(launch: fakeEngineLaunch(mode: "empty")); defer { c.shutdown() }
        XCTAssertEqual(try c.transcribe(wav: u, language: nil, bias: nil, timeout: 5).text, "")
    }

    func testRealLaunchWrapsEngineInNoNetworkSandbox() {
        let l = EngineLaunch.real(python: URL(fileURLWithPath: "/p/python"), script: URL(fileURLWithPath: "/s/e.py"),
                                  whisperModel: URL(fileURLWithPath: "/m"), logDir: URL(fileURLWithPath: "/l"))
        XCTAssertEqual(l.executable.path, "/usr/bin/sandbox-exec")
        XCTAssertTrue(l.arguments.contains("(version 1)(allow default)(deny network*)"))
        XCTAssertEqual(l.environment["HF_HUB_OFFLINE"], "1")
        XCTAssertFalse(l.arguments.contains("--no-watch"))
        XCTAssertTrue(l.arguments.contains("-B"))                   // sin bytecode: el entorno tiene tope de peso
        XCTAssertTrue(l.arguments.contains("-I"))
        XCTAssertTrue(EngineLaunch.real(python: l.executable, script: l.executable, whisperModel: l.executable,
                                        logDir: l.executable, watchParent: false).arguments.contains("--no-watch"))
    }
}
