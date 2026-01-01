import XCTest
@testable import SkyWhisperCore

/// (c), criterio 5: mirar el campo tras pegar no debe alargar el tiempo hasta el texto de los dictados siguientes. Reloj real, 20 dictados
/// con el observador puesto y 20 sin él, intercalados (así la carga de la máquina afecta a los dos igual).
final class LearningLatencyTests: XCTestCase {
    private func median(_ x: [Int]) -> Double { let s = x.sorted(); return s.count % 2 == 1 ? Double(s[s.count / 2]) : Double(s[s.count / 2 - 1] + s[s.count / 2]) / 2 }

    func testWatchingTheFieldAddsNoMoreThan10msToTheTimeToText() throws {
        let dir = try makeTempDir("latency"); let paths = AppPaths(root: dir); try paths.ensureDirectories()
        // El observador trabaja de verdad mientras se dicta el siguiente: una pasada cada 20 ms, con lecturas que tardan.
        var cfg = CorrectionWatcher.Config(); cfg.pollSec = 0.02; cfg.firstPollSec = 0.01
        let slow = SlowField("hola mundo")
        let slowAccess = SlowAccess(slow)
        let watcher = CorrectionWatcher(access: slowAccess, config: cfg, enabled: { true }) { _, _ in }
        let sink = FakeSink()
        let controller = DictationController(paths: paths, history: try HistoryStore(url: paths.history, reserveBytes: testReserveBytes), transcriber: FakeTranscriber(texts: ["hola mundo"]),
                                             sink: sink, makeSource: { FakeAudioSource() })
        var ms: [Int] = []
        controller.onResult = { if let m = $0.releaseToTextMs { ms.append(m) } }

        func dictateOnce() {
            controller.perform(.startCapture, at: SystemClock().now)
            Thread.sleep(forTimeInterval: 0.06)
            controller.perform(.stopAndTranscribe, at: SystemClock().now)
            XCTAssertTrue(controller.waitIdle(timeout: 10))
        }
        var on: [Int] = [], off: [Int] = []
        for _ in 0..<20 {
            controller.onPasted = nil; ms = []; dictateOnce(); off += ms
            controller.onPasted = { watcher.begin(pasted: $0) }; ms = []; dictateOnce(); on += ms
        }
        watcher.cancel(.stopped)
        XCTAssertEqual(on.count, 20); XCTAssertEqual(off.count, 20)
        let mOn = median(on), mOff = median(off)
        print("LATENCIA mediana de 20 con observador=\(mOn) ms, sin observador=\(mOff) ms, diferencia=\(mOn - mOff) ms · lecturas del campo hechas=\(slow.reads) · uptime: \(ProcessInfo.processInfo.systemUptime)s")
        XCTAssertGreaterThan(slow.reads, 20, "el observador sí estuvo trabajando durante la medida")
        XCTAssertLessThanOrEqual(mOn - mOff, 10)
    }
}

/// Un campo cuya lectura tarda 3 ms (más que una real) y cuenta las lecturas.
final class SlowField: FieldHandle, @unchecked Sendable {
    let value: String; let isSecure = false
    private let lock = NSLock(); private var n = 0
    var reads: Int { lock.lock(); defer { lock.unlock() }; return n }
    init(_ v: String) { value = v }
    func readValue() -> String? { Thread.sleep(forTimeInterval: 0.003); lock.lock(); n += 1; lock.unlock(); return value }
}
final class SlowAccess: FieldAccess, @unchecked Sendable {
    let field: SlowField
    init(_ f: SlowField) { field = f }
    func frontPid() -> Int32? { 100 }
    func secureInputEnabled() -> Bool { false }
    func focusedField() -> FieldHandle? { field }
}
