import XCTest
import SkyWhisperCore
@testable import SkyWhisperPlatform

/// S1 M-1: el sello del propio paquete. Los `.app` de estas pruebas son mínimos, firmados «ad hoc» en una carpeta temporal (no usan ningún
/// llavero ni ninguna llave). Las medidas sobre el instalable real van con `SW_SEAL_APP=<ruta del .app>` (si falta, esa prueba se salta).
final class BundleSealTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("skywhisper-seal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    @discardableResult
    private func run(_ tool: String, _ args: [String]) throws -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit(); return p.terminationStatus
    }

    private func sign(_ app: URL) throws { XCTAssertEqual(try run("/usr/bin/codesign", ["--force", "--options", "runtime", "-s", "-", app.path]), 0) }

    /// Un `.app` mínimo: un ejecutable, su Info.plist y un script dentro de Resources/Engine (lo que el sello debe proteger).
    private func makeApp(named name: String = "Mini.app", signed: Bool = true) throws -> URL {
        let app = dir.appendingPathComponent(name)
        let fm = FileManager.default
        try fm.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try fm.createDirectory(at: app.appendingPathComponent("Contents/Resources/Engine"), withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: "/bin/echo"), to: app.appendingPathComponent("Contents/MacOS/Mini"))
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>Mini</string>\
        <key>CFBundleIdentifier</key><string>com.example.seal-test</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
        """
        try plist.write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)
        try "print('hola')\n".write(to: app.appendingPathComponent("Contents/Resources/Engine/skywhisper_engine.py"), atomically: true, encoding: .utf8)
        if signed { try sign(app) }
        return app
    }

    private func engineScript(_ app: URL) -> URL { app.appendingPathComponent("Contents/Resources/Engine/skywhisper_engine.py") }

    // MARK: controles positivos

    func testSignedMinimalAppIsValid() throws {
        XCTAssertEqual(BundleSeal(bundleURL: try makeApp()).check(), .valid)
    }

    func testCopyWithDittoAndQuarantineIsStillValid() throws {
        let app = try makeApp(); let copy = dir.appendingPathComponent("Copia.app")
        XCTAssertEqual(try run("/usr/bin/ditto", [app.path, copy.path]), 0)
        XCTAssertEqual(try run("/usr/bin/xattr", ["-w", "com.apple.quarantine", "0081;00000000;Safari;", copy.path]), 0)
        XCTAssertEqual(BundleSeal(bundleURL: copy).check(), .valid)
    }

    // MARK: controles negativos

    func testOneChangedByteIsInvalid() throws {
        let app = try makeApp(); let seal = BundleSeal(bundleURL: app)
        XCTAssertEqual(seal.check(), .valid)
        let h = try FileHandle(forWritingTo: engineScript(app)); try h.seek(toOffset: 0); try h.write(contentsOf: Data("X".utf8)); try h.close()
        XCTAssertEqual(seal.check(), .invalid); XCTAssertFalse(seal.allowsLaunch())
    }

    func testUnsignedAppIsInvalid() throws {
        let seal = BundleSeal(bundleURL: try makeApp(named: "Sin.app", signed: false))
        XCTAssertEqual(seal.check(), .invalid); XCTAssertFalse(seal.allowsLaunch())
    }

    func testMissingAppIsInvalidAndNonAppIsNotApplicable() {
        XCTAssertEqual(BundleSeal(bundleURL: dir.appendingPathComponent("NoExiste.app")).check(), .invalid)
        XCTAssertEqual(BundleSeal(bundleURL: URL(fileURLWithPath: "/usr/bin")).check(), .notApplicable)
        XCTAssertTrue(BundleSeal(bundleURL: URL(fileURLWithPath: "/usr/bin")).allowsLaunch())
    }

    /// El binario de `swift test` no es un `.app`: nada que comprobar (la variante de pruebas y de desarrollo siguen arrancando).
    func testTheTestBinaryIsNotApplicable() { XCTAssertEqual(BundleSeal().check(), .notApplicable) }

    /// Quien cambia un archivo y vuelve a firmar el paquete (con otra identidad) después de que la app arrancó no pasa: el requisito se fijó antes.
    func testResignedAfterPinningIsInvalidButAFreshSealWouldAcceptIt() throws {
        let app = try makeApp(); let pinned = BundleSeal(bundleURL: app)
        XCTAssertEqual(pinned.check(), .valid)
        try "print('otro')\n".write(to: engineScript(app), atomically: true, encoding: .utf8)
        try sign(app)
        XCTAssertEqual(BundleSeal(bundleURL: app).check(), .valid, "control: el paquete vuelto a firmar es coherente por sí solo")
        XCTAssertEqual(pinned.check(), .invalid, "pero no es el que arrancó")
    }

    // MARK: medidas sobre el instalable real (opcionales)

    func testRealAppCostAndRepeatedChecks() throws {
        guard let path = ProcessInfo.processInfo.environment["SW_SEAL_APP"] else { throw XCTSkip("sin SW_SEAL_APP: no hay instalable real que medir") }
        let runs = Int(ProcessInfo.processInfo.environment["SW_SEAL_RUNS"] ?? "") ?? 2
        let seal = BundleSeal(bundleURL: URL(fileURLWithPath: path))
        var worst = 0.0
        for i in 1...runs {
            let t0 = DispatchTime.now().uptimeNanoseconds
            let r = seal.check()
            let secs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
            worst = max(worst, secs)
            print(String(format: "SEAL run=%d result=%@ seconds=%.3f load=%@", i, "\(r)", secs, String(describing: ProcessInfo.processInfo.systemUptime)))
            XCTAssertEqual(r, .valid, "corrida \(i)")
        }
        XCTAssertLessThanOrEqual(worst, 3.0, "check() pasa de 3 s: la fase se detiene y se reporta")
    }

    // MARK: el motor del instalable real, con el sello puesto (opcionales; sin ventanas, teclas ni micrófono)

    private func realLaunch(app: URL, seal: BundleSeal, models: URL, logs: URL) -> EngineLaunch {
        let eng = app.appendingPathComponent("Contents/Resources/Engine")
        return EngineLaunch.real(python: eng.appendingPathComponent("python/bin/python3.12"), script: eng.appendingPathComponent("skywhisper_engine.py"),
                                 whisperModel: models.appendingPathComponent("whisper-large-v3-turbo"), logDir: logs,
                                 preflight: { seal.allowsLaunch() })
    }

    /// 20 arranques seguidos del motor del paquete real, cada uno con su sello nuevo (como cada arranque de la app): 20 de 20 válidos y motor vivo.
    func testRealAppTwentyEngineLaunchesWithTheSealOn() throws {
        guard let path = ProcessInfo.processInfo.environment["SW_SEAL_APP"] else { throw XCTSkip("sin SW_SEAL_APP") }
        let app = URL(fileURLWithPath: path), logs = dir.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        var valid = 0
        for i in 1...20 {
            let seal = BundleSeal(bundleURL: app)
            let c = EngineClient(launch: realLaunch(app: app, seal: seal, models: dir, logs: logs))
            let hello = try c.hello(timeout: 30)
            XCTAssertEqual(hello["protocol"] as? Int, 1, "arranque \(i)")
            XCTAssertNotNil(c.processIdentifier, "arranque \(i): el motor no está vivo")
            c.shutdown()
            if seal.check() == .valid { valid += 1 }
        }
        print("SEAL launches=20 valid=\(valid)")
        XCTAssertEqual(valid, 20)
    }

    /// Una copia del paquete real con un byte cambiado (la prepara el guion con `ditto`, nunca en /Applications): el motor NO se lanza.
    func testRealTamperedCopyNeverLaunchesTheEngine() throws {
        guard let path = ProcessInfo.processInfo.environment["SW_SEAL_TAMPERED_APP"] else { throw XCTSkip("sin SW_SEAL_TAMPERED_APP") }
        let app = URL(fileURLWithPath: path), logs = dir.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let seal = BundleSeal(bundleURL: app)
        XCTAssertEqual(seal.check(), .invalid)
        let c = EngineClient(launch: realLaunch(app: app, seal: seal, models: dir, logs: logs)); defer { c.shutdown() }
        XCTAssertThrowsError(try c.hello(timeout: 5)) { XCTAssertEqual($0 as? EngineError, .sealBroken) }
        XCTAssertNil(c.processIdentifier); XCTAssertEqual(c.launchCount, 0)
        XCTAssertEqual(c.health.status, .down(.tampered))
        print("SEAL tampered: check=invalid, launches=0, health=down(tampered)")
    }

    /// Uso del motor real durante `SW_SEAL_HOUR_SECS` segundos: un hello cada 30 s y una transcripción cada 120 s; al final el sello sigue válido.
    func testRealAppLongUse() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["SW_SEAL_APP"], let secs = env["SW_SEAL_HOUR_SECS"].flatMap(Double.init), let wavPath = env["SW_SEAL_WAV"], let modelsPath = env["SW_SEAL_MODELS"] else {
            throw XCTSkip("sin SW_SEAL_APP, SW_SEAL_HOUR_SECS, SW_SEAL_WAV y SW_SEAL_MODELS")
        }
        let app = URL(fileURLWithPath: path), logs = dir.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let seal = BundleSeal(bundleURL: app)
        let c = EngineClient(launch: realLaunch(app: app, seal: seal, models: URL(fileURLWithPath: modelsPath), logs: logs)); defer { c.shutdown() }
        try c.warm(timeout: 180)
        let end = Date().addingTimeInterval(secs); var helloCount = 0, textCount = 0, nextText = Date()
        while Date() < end {
            _ = try c.hello(timeout: 30); helloCount += 1
            if Date() >= nextText {
                let r = try c.transcribe(wav: URL(fileURLWithPath: wavPath), language: nil, bias: nil, timeout: 120)
                XCTAssertFalse(r.text.isEmpty); textCount += 1; nextText = Date().addingTimeInterval(120)
            }
            Thread.sleep(forTimeInterval: 30)
        }
        XCTAssertEqual(c.launchCount, 1, "el motor no se relanzó solo durante el uso")
        print("SEAL long-use secs=\(Int(secs)) hellos=\(helloCount) transcriptions=\(textCount) launches=\(c.launchCount) seal=\(seal.check())")
        XCTAssertEqual(seal.check(), .valid)
    }
}
