import XCTest
@testable import SkyWhisperInstall

/// En un volumen montado (24 MB: el relleno escribe el volumen entero) desde una imagen de disco, `volumeAvailableCapacityForImportantUsage` da 0 aunque haya sitio.
final class DiskGuardVolumeTests: XCTestCase {
    private var tmp: URL!
    private var mountPoint: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sw-dg-\(UUID().uuidString.prefix(8))")
        mountPoint = tmp.appendingPathComponent("vol")
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        let image = tmp.appendingPathComponent("v.dmg").path
        try run("/usr/bin/hdiutil", ["create", "-quiet", "-size", "24m", "-fs", "HFS+", "-volname", "swdg", image])
        try run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-mountpoint", mountPoint.path, image])
    }

    override func tearDown() {
        if let m = mountPoint { _ = try? run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", m.path]) }
        if let t = tmp { try? FileManager.default.removeItem(at: t) }
    }

    @discardableResult private func run(_ exe: String, _ args: [String]) throws -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 { throw XCTSkip("\(exe) \(args.first ?? "") falló (\(p.terminationStatus))") }
        return p.terminationStatus
    }

    func testPickFallsBackWhenImportantIsZeroOrMissing() {
        XCTAssertEqual(DiskGuard.pick(important: 0, plain: 5_000), 5_000)
        XCTAssertEqual(DiskGuard.pick(important: nil, plain: 5_000), 5_000)
        XCTAssertEqual(DiskGuard.pick(important: 9_000, plain: 5_000), 9_000)
        XCTAssertEqual(DiskGuard.pick(important: 0, plain: 0), 0)
        XCTAssertEqual(DiskGuard.pick(important: nil, plain: nil), 0)
    }

    func testDiskImageVolumeReportsItsFreeSpace() {
        let free = SystemFreeSpace().availableBytes(at: mountPoint.appendingPathComponent("models/not-created-yet"))
        XCTAssertGreaterThan(free, 12_000_000, "un volumen de 24 MB casi vacío debe dar más de 12 MB libres, dio \(free)")
        XCTAssertNoThrow(try DiskGuard.check(neededBytes: 4_000_000, free: free, margin: 4_000_000))
    }

    func testReallyFullVolumeStillMissingSpace() throws {
        let filler = mountPoint.appendingPathComponent("relleno")
        FileManager.default.createFile(atPath: filler.path, contents: nil)
        let h = try FileHandle(forWritingTo: filler)
        let chunk = Data(count: 1_000_000)
        while (try? h.write(contentsOf: chunk)) != nil {}
        try? h.close()
        let free = SystemFreeSpace().availableBytes(at: mountPoint)
        XCTAssertLessThan(free, 1_000_000, "con el volumen lleno no debe quedar espacio, dio \(free)")
        XCTAssertThrowsError(try DiskGuard.check(neededBytes: 4_000_000, free: free, margin: 4_000_000))
    }
}
