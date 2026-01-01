import XCTest
import SkyWhisperCore
@testable import SkyWhisperInstall

/// En el cliente del ayudante: `relaunch(cleanModel:)` apunta `--clean-model`, cierra el ayudante de ahora y el siguiente pedido arranca otro.
final class EngineRelaunchTests: XCTestCase {
    /// Un ayudante mínimo que contesta `hello` con su propio pid y los argumentos con que lo lanzaron.
    private func script() throws -> URL {
        let dir = tempDir("relanzar")
        let u = dir.appendingPathComponent("eco.py")
        try """
        import json, sys, os
        for line in sys.stdin:
            m = json.loads(line)
            if m.get("op") == "hello":
                sys.stdout.write(json.dumps({"id": m["id"], "ok": True, "pid": os.getpid(), "argv": sys.argv[1:]}) + "\\n"); sys.stdout.flush()
            elif m.get("op") == "warm":
                sys.stdout.write(json.dumps({"id": m["id"], "ok": True}) + "\\n"); sys.stdout.flush()
        """.write(to: u, atomically: true, encoding: .utf8)
        return u
    }
    private func launch(_ s: URL, extra: [String] = []) -> EngineLaunch {
        EngineLaunch(executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: ["-I", s.path] + extra)
    }

    func testRelaunchAddsTheCleanModelAndStartsAFreshHelper() throws {
        let s = try script(); defer { try? FileManager.default.removeItem(at: s.deletingLastPathComponent()) }
        let c = EngineClient(launch: launch(s)); defer { c.shutdown() }
        let a = try c.hello(timeout: 20)
        XCTAssertFalse((a["argv"] as? [String] ?? []).contains("--clean-model"))
        c.relaunch(cleanModel: URL(fileURLWithPath: "/m/limpieza"))
        let b = try c.hello(timeout: 20)
        XCTAssertEqual(b["argv"] as? [String], ["--clean-model", "/m/limpieza"])
        XCTAssertNotEqual(a["pid"] as? Int, b["pid"] as? Int, "es un ayudante nuevo")
    }

    func testRelaunchTwiceReplacesTheModelInsteadOfRepeatingTheArgument() throws {
        let s = try script(); defer { try? FileManager.default.removeItem(at: s.deletingLastPathComponent()) }
        let c = EngineClient(launch: launch(s, extra: ["--clean-model", "/viejo"])); defer { c.shutdown() }
        _ = try c.hello(timeout: 20)
        c.relaunch(cleanModel: URL(fileURLWithPath: "/nuevo"))
        XCTAssertEqual(try c.hello(timeout: 20)["argv"] as? [String], ["--clean-model", "/nuevo"])
        c.relaunch(cleanModel: URL(fileURLWithPath: "/otro"))
        XCTAssertEqual(try c.hello(timeout: 20)["argv"] as? [String], ["--clean-model", "/otro"])
    }

    func testRelaunchKeepsTheOtherArguments() throws {
        let s = try script(); defer { try? FileManager.default.removeItem(at: s.deletingLastPathComponent()) }
        let c = EngineClient(launch: launch(s, extra: ["--whisper-model", "/v", "--no-watch"])); defer { c.shutdown() }
        _ = try c.hello(timeout: 20)
        c.relaunch(cleanModel: URL(fileURLWithPath: "/l"))
        XCTAssertEqual(try c.hello(timeout: 20)["argv"] as? [String], ["--whisper-model", "/v", "--no-watch", "--clean-model", "/l"])
    }

    func testRealLaunchWithSandboxIsWrappedAndWithoutItIsDirect() {
        let py = URL(fileURLWithPath: "/p/python3.12"), sc = URL(fileURLWithPath: "/s/e.py"), m = URL(fileURLWithPath: "/m/v"), log = URL(fileURLWithPath: "/l")
        let wrapped = EngineLaunch.real(python: py, script: sc, whisperModel: m, logDir: log)
        XCTAssertEqual(wrapped.executable.path, "/usr/bin/sandbox-exec")
        XCTAssertEqual(Array(wrapped.arguments.prefix(3)), ["-p", "(version 1)(allow default)(deny network*)", "/p/python3.12"])
        let direct = EngineLaunch.real(python: py, script: sc, whisperModel: m, logDir: log, sandbox: false)
        XCTAssertEqual(direct.executable.path, "/p/python3.12")
        XCTAssertEqual(Array(direct.arguments.prefix(3)), ["-I", "-B", "/s/e.py"])
        XCTAssertEqual(Array(wrapped.arguments.dropFirst(3)), direct.arguments, "los mismos argumentos del ayudante, con o sin el envoltorio")
    }

    func testCleanModelOnlyWhenGiven() {
        let py = URL(fileURLWithPath: "/p/py"), sc = URL(fileURLWithPath: "/s/e.py"), m = URL(fileURLWithPath: "/m/v"), log = URL(fileURLWithPath: "/l")
        XCTAssertFalse(EngineLaunch.real(python: py, script: sc, whisperModel: m, logDir: log).arguments.contains("--clean-model"))
        XCTAssertTrue(EngineLaunch.real(python: py, script: sc, whisperModel: m, logDir: log, cleanModel: URL(fileURLWithPath: "/c")).arguments.contains("--clean-model"))
    }
}

final class AutoResumeTests: XCTestCase {
    private func coordinatorAndModel(estado: String?) -> (WelcomeModel, InstallCoordinator, ModelRig) {
        let r = ModelRig(sizes: [200_000, 100_000])
        let clean = ModelSpec(id: ModelID.cleanup, repo: "o/q", revision: ModelRig.rev, archivos: r.spec.archivos)
        var c = DownloadConfig(); c.checkpointBytes = 1 << 20
        let dl = ModelDownloader(manifest: ModelManifest(modelos: [r.spec, clean]), source: ModelSource(base: URL(string: "https://fake.test")!),
                                 modelsRoot: r.root.appendingPathComponent("Models"), config: c, sessionConfiguration: fakeSession(), freeSpace: FakeFree(bytes: 1 << 40), sleep: { _ in })
        let url = r.root.appendingPathComponent("install.json")
        if let estado {
            var s = InstallState(); s.bienvenida = .step(3); s.modelos[ModelID.voice] = ModelRecord(revision: ModelRig.rev, estado: estado)
            try? InstallStateStore.save(s, to: url)
        }
        let co = InstallCoordinator(downloader: dl, stateURL: url, tier: .completo, publish: { $0() })
        let m = WelcomeModel(coordinator: co, permissions: FakePermissions(), snapshot: { SystemSnapshot(appleSilicon: true, osMajor: 27, physicalMemory: 16 << 30, freeDiskBytes: 1 << 40) }, resumeAt: 3)
        return (m, co, r)
    }

    /// Se cerró la app a mitad de una descarga: ya hubo permiso, sigue sola.
    func testDownloadResumesByItselfAfterARestartMidDownload() {
        let (m, co, r) = coordinatorAndModel(estado: "descargando"); defer { r.cleanup() }
        m.resumeIfWasDownloading(); co.waitUntilIdle()
        XCTAssertTrue(m.consented); XCTAssertEqual(co.voice, .done)
    }

    /// Nunca se conectó: sin permiso previo no se conecta (control −).
    func testNothingStartsWithoutAPreviousConsent() {
        let (m, co, r) = coordinatorAndModel(estado: "pendiente"); defer { r.cleanup() }
        m.resumeIfWasDownloading(); co.waitUntilIdle()
        XCTAssertFalse(m.consented); XCTAssertEqual(r.server.requestCount, 0)
    }

    func testNoSavedStateStartsNothing() {
        let (m, co, r) = coordinatorAndModel(estado: nil); defer { r.cleanup() }
        m.resumeIfWasDownloading(); co.waitUntilIdle()
        XCTAssertEqual(r.server.requestCount, 0); XCTAssertEqual(co.voice, .pending)
    }
}
