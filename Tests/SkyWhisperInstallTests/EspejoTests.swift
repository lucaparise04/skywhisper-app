import XCTest
@testable import SkyWhisperInstall

/// Contra el espejo real (`scripts/instalable/espejo.py`, HTTP de verdad por 127.0.0.1). En la tanda normal el archivo es de 4 MB (reanudar, rango, huella y corte
/// se prueban igual); con `SKYWHISPER_PRUEBAS_GRANDES=1` es el de 300 MB del plano (escribe ~1,9 GB: no entra en la tanda normal).
final class EspejoTests: XCTestCase {
    static let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let size = ProcessInfo.processInfo.environment["SKYWHISPER_PRUEBAS_GRANDES"] == "1" ? 300 * 1024 * 1024 : 4 * 1024 * 1024
    nonisolated(unsafe) static var bigDir: URL?
    nonisolated(unsafe) static var bigSha = ""

    final class Mirror {
        let process = Process(); let port: Int; let logURL: URL
        init(map: [String: URL], extra: [String] = []) throws {
            logURL = FileManager.default.temporaryDirectory.appendingPathComponent("espejo-\(UUID().uuidString.prefix(6)).log")
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            var args = ["-I", EspejoTests.repoRoot.appendingPathComponent("scripts/instalable/espejo.py").path, "--registro", logURL.path] + extra
            for (k, v) in map { args += ["--mapa", "\(k)=\(v.path)"] }
            process.arguments = args
            let out = Pipe(); process.standardOutput = out; process.standardError = FileHandle.nullDevice
            try process.run()
            let line = String(data: out.fileHandleForReading.availableData, encoding: .utf8) ?? ""
            guard let p = Int(line.replacingOccurrences(of: "PUERTO ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)) else {
                process.terminate(); throw NSError(domain: "espejo", code: 1)
            }
            port = p
        }
        var base: URL { URL(string: "http://127.0.0.1:\(port)")! }
        func stop() { process.terminate(); process.waitUntilExit(); try? FileManager.default.removeItem(at: logURL) }
        var requestLog: [String] { ((try? String(contentsOf: logURL, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
    }

    override class func setUp() {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else { return }
        let d = tempDir("grande", cleanedByTest: false)   // de clase: lo borra `tearDown` de clase, no la primera prueba
        let data = testBytes(size, seed: 4242)
        try? data.write(to: d.appendingPathComponent("weights.safetensors"))
        bigDir = d; bigSha = sha256(data)
    }
    override class func tearDown() { if let d = bigDir { try? FileManager.default.removeItem(at: d) } }

    func spec() -> ModelSpec {
        ModelSpec(id: "m", repo: "o/r", revision: String(repeating: "a", count: 40),
                  archivos: [ModelFile(ruta: "weights.safetensors", bytes: Int64(Self.size), sha256: Self.bigSha)])
    }

    /// Plano: corte en 5 puntos distintos de un archivo grande (300 MB con la variable, 4 MB normal) → 5 de 5 terminan con la huella correcta.
    func testFiveCutPointsOfTheBigFileAllFinish() throws {
        let big = try XCTUnwrap(Self.bigDir, "falta python3")
        var ok = 0
        for frac in [0.07, 0.30, 0.52, 0.76, 0.93] {
            let cut = Int(Double(Self.size) * frac)
            let mirror = try Mirror(map: ["o/r": big], extra: ["--cortar-en", String(cut)]); defer { mirror.stop() }
            let dst = tempDir("dst"); defer { try? FileManager.default.removeItem(at: dst) }
            let s = spec(); let lay = ModelLayout(root: dst.appendingPathComponent("m"))
            let stats = DownloadStats()
            let dl = FileDownloader(url: ModelSource(base: mirror.base).url(model: s, file: s.archivos[0]), file: s.archivos[0], layout: lay,
                                    sleep: { _ in }, stats: stats)
            try dl.run()
            let got = try Data(contentsOf: lay.finalURL(s.archivos[0]))
            XCTAssertEqual(sha256(got), Self.bigSha, "corte en \(cut)")
            XCTAssertEqual(stats.attempts, 2, "corte en \(cut)")
            XCTAssertEqual(stats.networkBytes, Int64(Self.size), "no se repite lo ya bajado (corte en \(cut))")
            XCTAssertGreaterThan(stats.resumedAt[1], 0); XCTAssertLessThanOrEqual(stats.resumedAt[1], Int64(cut))
            ok += 1
        }
        XCTAssertEqual(ok, 5)
    }

    func testChangedByteInTheRealMirrorIsCaughtWithOneScratchRetry() throws {
        let dir = tempDir("peq"); defer { try? FileManager.default.removeItem(at: dir) }
        let data = testBytes(2 << 20, seed: 9); try data.write(to: dir.appendingPathComponent("weights.safetensors"))
        let mirror = try Mirror(map: ["o/r": dir], extra: ["--corromper", String(1 << 20)]); defer { mirror.stop() }
        let s = ModelSpec(id: "m", repo: "o/r", revision: String(repeating: "a", count: 40),
                          archivos: [ModelFile(ruta: "weights.safetensors", bytes: Int64(data.count), sha256: sha256(data))])
        let dst = tempDir("dst"); defer { try? FileManager.default.removeItem(at: dst) }
        let lay = ModelLayout(root: dst.appendingPathComponent("m")); let stats = DownloadStats()
        let dl = FileDownloader(url: ModelSource(base: mirror.base).url(model: s, file: s.archivos[0]), file: s.archivos[0], layout: lay, sleep: { _ in }, stats: stats)
        XCTAssertThrowsError(try dl.run())
        XCTAssertEqual(stats.restartsFromScratch, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lay.finalURL(s.archivos[0]).path))
    }

    func testMirrorRefusesPathsOutsideItsFolder() throws {
        let dir = tempDir("peq"); defer { try? FileManager.default.removeItem(at: dir) }
        try Data("x".utf8).write(to: dir.appendingPathComponent("a.bin"))
        let mirror = try Mirror(map: ["o/r": dir]); defer { mirror.stop() }
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(mirror.port)/o/r/resolve/aaaa/..%2F..%2Fetc%2Fpasswd")!)
        r.timeoutInterval = 5
        let sem = DispatchSemaphore(value: 0); var code = 0
        URLSession.shared.dataTask(with: r) { _, resp, _ in code = (resp as? HTTPURLResponse)?.statusCode ?? -1; sem.signal() }.resume(); sem.wait()
        XCTAssertEqual(code, 404)
    }
}
