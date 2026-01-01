import Foundation
import XCTest
@testable import SkyWhisperCore

/// Carpetas temporales creadas por `makeTempDir` durante la prueba en curso; se borran cuando esa prueba termina (pase o falle).
final class TempDirJanitor: NSObject, XCTestObservation, @unchecked Sendable {
    /// Se crea la primera vez que una prueba pide una carpeta: esa prueba ya empezó (no se oyó su `testCaseWillStart`), así que arranca dentro de una prueba.
    static let shared: TempDirJanitor = { let j = TempDirJanitor(); j.inTest = true; XCTestObservationCenter.shared.addTestObserver(j); return j }()
    private let lock = NSLock()
    private var dirs: [URL] = []

    private var inTest = false
    private var everTracked: [URL] = []   // red de seguridad: una escritura tardía (hilo de fondo) puede recrear la carpeta después de borrarla

    /// Solo se siguen las carpetas creadas mientras corre una prueba (las de `setUp` de clase las gestiona su clase).
    func track(_ url: URL) { lock.lock(); if inTest { dirs.append(url); everTracked.append(url) }; lock.unlock() }

    func testCaseWillStart(_ testCase: XCTestCase) { lock.lock(); inTest = true; lock.unlock() }

    func testBundleDidFinish(_ testBundle: Bundle) {
        lock.lock(); let all = everTracked; everTracked = []; lock.unlock()
        for d in all { try? FileManager.default.removeItem(at: d) }
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        lock.lock(); let mine = dirs; dirs = []; inTest = false; lock.unlock()
        for d in mine { Self.remove(d) }
    }

    /// Un proceso hijo (el motor de prueba) puede seguir escribiendo un instante: se reintenta un poco.
    static func remove(_ d: URL) {
        for _ in 0..<20 {
            try? FileManager.default.removeItem(at: d)
            if !FileManager.default.fileExists(atPath: d.path) { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }
}

/// Reserva de emergencia del historial en las pruebas: 64 KiB en vez de los 4 MiB reales, que cada `HistoryStore` escribe al abrirse (las pruebas de la reserva misma usan la real).
let testReserveBytes = 64 * 1024

func makeTempDir(_ name: String = "sw") throws -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("skywhisper-test-\(name)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    TempDirJanitor.shared.track(d)
    return d
}

/// Ruta del ayudante falso (Tests/Fixtures/fake_engine.py), relativa a este archivo.
func fakeEngineLaunch(mode: String) -> EngineLaunch {
    let here = URL(fileURLWithPath: #filePath)
    let fake = here.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/fake_engine.py")
    return EngineLaunch(executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [fake.path, "--mode", mode])
}

func writeTestWAV(_ url: URL, seconds: Double, amplitude: Float = 0.3) throws {
    let w = try WAVWriter(url: url)
    let n = Int(seconds * 16_000)
    try w.append(samples: (0..<n).map { amplitude * sin(Float($0) * 0.05) })
    try w.close()
}
