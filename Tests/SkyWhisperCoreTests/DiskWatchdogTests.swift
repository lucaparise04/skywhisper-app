import XCTest
@testable import SkyWhisperCore

final class DiskWatchdogTests: XCTestCase {
    private func make(drop: Int64 = 2_000, window: Double = 60, minFree: Int64 = 0, _ trips: Box) -> DiskWatchdog {
        var c = DiskWatchdog.Config(); c.dropBytes = drop; c.windowSec = window; c.minFreeBytes = minFree
        return DiskWatchdog(config: c, clock: ManualClock(), freeBytes: { 0 }) { trips.items.append($0) }
    }
    final class Box { var items: [DiskTrip] = [] }

    func testTripsWhenDiskFallsMoreThanLimitInsideWindow() {
        let b = Box(); let w = make(b)
        XCTAssertNil(w.evaluate(free: 100_000, at: 0))
        XCTAssertNil(w.evaluate(free: 99_000, at: 20))
        XCTAssertEqual(w.evaluate(free: 97_900, at: 40), .rapidDrop(droppedBytes: 2_100))
        XCTAssertEqual(b.items.count, 1)
        XCTAssertNil(w.evaluate(free: 90_000, at: 41))          // no se repite
    }

    func testSlowDeclineOutsideWindowDoesNotTrip() {
        let b = Box(); let w = make(b)
        // 1 500 bytes cada 59 s: nunca supera 2 000 dentro de una ventana de 60 s.
        for i in 0..<10 { XCTAssertNil(w.evaluate(free: 100_000 - Int64(i) * 1_500, at: Double(i) * 59)) }
        XCTAssertTrue(b.items.isEmpty)
    }

    func testFlatDiskNeverTrips() {                    // control negativo: un `sleep` en lugar del escritor
        let b = Box(); let w = make(b)
        for t in stride(from: 0.0, to: 600, by: 5) { XCTAssertNil(w.evaluate(free: 100_000, at: t)) }
        XCTAssertTrue(b.items.isEmpty)
    }

    func testTripsOnLowFreeSpace() {
        let b = Box(); let w = make(minFree: 25_000, b)
        XCTAssertEqual(w.evaluate(free: 24_000, at: 0), .lowFree(freeBytes: 24_000))
    }

    func testBoundaryExactlyAtLimitDoesNotTrip() {
        let b = Box(); let w = make(b)
        XCTAssertNil(w.evaluate(free: 100_000, at: 0))
        XCTAssertNil(w.evaluate(free: 98_000, at: 1))           // cae justo 2 000: no es «más de»
        XCTAssertNotNil(w.evaluate(free: 97_999, at: 2))
    }

    func testRealThreadSamplesAndCallsBack() {
        let exp = expectation(description: "dispara")
        let free = NSLockedValue<Int64>(10_000_000)
        var c = DiskWatchdog.Config(); c.dropBytes = 1_000; c.minFreeBytes = 0; c.sampleEverySec = 0.02
        let w = DiskWatchdog(config: c, freeBytes: { free.get() }) { _ in exp.fulfill() }
        w.start()
        Thread.sleep(forTimeInterval: 0.1); free.set(9_990_000)
        wait(for: [exp], timeout: 3); w.stop()
    }
}

final class NSLockedValue<T>: @unchecked Sendable {
    private var v: T; private let l = NSLock()
    init(_ v: T) { self.v = v }
    func get() -> T { l.lock(); defer { l.unlock() }; return v }
    func set(_ n: T) { l.lock(); v = n; l.unlock() }
}
