import XCTest
@testable import SkyWhisperCore

final class LogAndTimingTests: XCTestCase {
    func testLogNeverWritesFreeText() throws {
        let dir = try makeTempDir("log"); defer { try? FileManager.default.removeItem(at: dir) }
        let log = Log(category: .asr, directory: dir)
        log.info("transcribed", ["lang": .code("es"), "ms": .int(640), "load": .double(1.5),
                                 "oops": .code("Esto es una frase dictada por el usuario")])
        let text = try String(contentsOf: dir.appendingPathComponent("skywhisper.log"))
        XCTAssertTrue(text.contains("lang=es")); XCTAssertTrue(text.contains("ms=640"))
        XCTAssertTrue(text.contains("oops=<redactado>"))
        XCTAssertFalse(text.contains("frase dictada"))
        let mode = (try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("skywhisper.log").path)[.posixPermissions] as! NSNumber).intValue
        XCTAssertEqual(mode & 0o777, 0o600)
    }

    func testLogRotatesKeepingAtMostFourFiles() throws {
        let dir = try makeTempDir("rot"); defer { try? FileManager.default.removeItem(at: dir) }
        let log = Log(category: .app, directory: dir, maxBytes: 400, files: 4)
        for i in 0..<200 { log.info("evento", ["i": .int(i)]) }
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("skywhisper.log") }
        XCTAssertLessThanOrEqual(names.count, 4); XCTAssertGreaterThan(names.count, 1)
    }

    func testTimingsJsonIsStableAndComplete() {
        let t = Timings(releaseToText: 1500, micStart: 90, engine: 640, clean: 0, paste: 40, total: 1700, load: 3.25)
        XCTAssertEqual(t.json(), #"{"clean":0,"engine":640,"load":3.25,"micStart":90,"paste":40,"releaseToText":1500,"total":1700}"#)
    }

    func testStopwatchWithManualClock() {
        let c = ManualClock(); let sw = Stopwatch(clock: c); c.advance(0.25)
        XCTAssertEqual(sw.elapsedMs, 250)
    }

    func testMedian() {
        XCTAssertEqual(median([3, 1, 2]), 2); XCTAssertEqual(median([4, 1, 2, 3]), 2.5); XCTAssertTrue(median([]).isNaN)
    }

    func testAppPathsLayout() throws {
        let p = AppPaths(root: URL(fileURLWithPath: "/x/SkyWhisper-dev"))
        XCTAssertEqual(p.history.path, "/x/SkyWhisper-dev/history.sqlite")
        XCTAssertEqual(p.enginePython.path, "/x/SkyWhisper-dev/engine/venv/bin/python")
        XCTAssertEqual(p.measureLock.lastPathComponent, "medida.lock")
        let dir = try makeTempDir("paths"); defer { try? FileManager.default.removeItem(at: dir) }
        let q = AppPaths(root: dir.appendingPathComponent("data")); try q.ensureDirectories()
        let mode = (try FileManager.default.attributesOfItem(atPath: q.root.path)[.posixPermissions] as! NSNumber).intValue
        XCTAssertEqual(mode & 0o777, 0o700)
    }
}
