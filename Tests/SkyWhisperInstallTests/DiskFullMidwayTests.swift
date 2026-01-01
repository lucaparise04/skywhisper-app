import XCTest
@testable import SkyWhisperInstall

/// El disco se llena a MITAD de la descarga (había sitio al empezar). Antes la bienvenida decía solo «La descarga se detuvo»;
/// ahora el fallo es `.diskFull` y trae cuánto falta. Volumen pequeño de `hdiutil` de verdad, no un disco fingido: el error sale del sistema.
/// Las dos primeras preguntas (las de antes de empezar: la del modelo y la del archivo) dice que hay sitio —así era en este caso: otro programa llenó el disco después—; las demás miden el volumen de verdad.
final class RoomAtStartThenReal: FreeSpaceProvider, @unchecked Sendable {
    private let lock = NSLock(); private var asked = 0
    func availableBytes(at url: URL) -> Int64 {
        lock.lock(); defer { lock.unlock() }
        asked += 1; if asked <= 2 { return 1 << 40 }
        return SystemFreeSpace().availableBytes(at: url)
    }
}

final class DiskFullMidwayTests: XCTestCase {
    private var tmp: URL!
    private var mountPoint: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sw-lleno-\(UUID().uuidString.prefix(8))")
        mountPoint = tmp.appendingPathComponent("vol")
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        let image = tmp.appendingPathComponent("v.dmg").path
        try run("/usr/bin/hdiutil", ["create", "-quiet", "-size", "12m", "-fs", "HFS+", "-volname", "swlleno", image])
        try run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-mountpoint", mountPoint.path, image])
    }

    override func tearDown() {
        FakeHTTP.server = nil
        if let m = mountPoint { _ = try? run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", m.path]) }
        if let t = tmp { try? FileManager.default.removeItem(at: t) }
    }

    @discardableResult private func run(_ exe: String, _ args: [String]) throws -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 { throw XCTSkip("\(exe) \(args.first ?? "") falló (\(p.terminationStatus))") }
        return p.terminationStatus
    }

    /// Un archivo de 7 MB en un volumen de 12 MB al que se le quita sitio con una reserva: se llena a los ~6 MB (a escala 1/4 de antes: 30 MB en 40 MB).
    private func rig() throws -> (ModelRig, ModelDownloader, reserve: URL) {
        let reserve = mountPoint.appendingPathComponent("reserva")
        FileManager.default.createFile(atPath: reserve.path, contents: nil)
        let h = try FileHandle(forWritingTo: reserve); let chunk = Data(count: 250_000)
        for _ in 0..<24 { try h.write(contentsOf: chunk) }
        try h.close()
        let r = ModelRig(sizes: [7 << 20])
        var c = DownloadConfig(); c.checkpointBytes = 1 << 18; c.margin = 250_000
        let d = ModelDownloader(manifest: r.manifest, source: ModelSource(base: URL(string: "https://fake.test")!), modelsRoot: mountPoint.appendingPathComponent("Models"),
                                config: c, sessionConfiguration: fakeSession(), freeSpace: RoomAtStartThenReal(), sleep: { _ in }, stats: r.stats)
        return (r, d, reserve)
    }

    func testDiskFillingMidDownloadIsTypedAsDiskFullWithHowMuchIsMissing() throws {
        let (r, d, _) = try rig(); defer { r.cleanup() }
        XCTAssertThrowsError(try d.download(ModelID.voice)) { e in
            guard case .download(.diskFull(let missing))? = e as? ModelDownloadError else { return XCTFail("debía ser diskFull y fue \(e)") }
            XCTAssertGreaterThan(missing, 250_000, "faltan al menos los MB que no caben: \(missing)")
            XCTAssertLessThan(missing, 10_000_000)
        }
    }

    func testCoordinatorReportsDiskFullAndRetryAfterFreeingSpaceFinishes() throws {
        let (r, d, reserve) = try rig(); defer { r.cleanup() }
        let co = InstallCoordinator(downloader: d, stateURL: tmp.appendingPathComponent("install.json"), tier: .ligero, publish: { $0() })
        co.start(withCleanup: false); co.waitUntilIdle()
        guard case .failed(.diskFull(let m)) = co.voice else { return XCTFail("debía ser failed(.diskFull) y fue \(co.voice)") }
        XCTAssertGreaterThan(m, 0)
        // Se libera sitio y se reintenta: reanuda donde se quedó (con Range) y termina con la huella buena.
        try FileManager.default.removeItem(at: reserve)
        let before = r.server.requestCount
        co.start(withCleanup: false); co.waitUntilIdle()
        XCTAssertEqual(co.voice, .done)
        XCTAssertNotNil(r.server.ranges.dropFirst(before).first ?? nil, "el reintento tiene que pedir un rango (reanudar), no empezar de cero")
    }

    func testOutOfSpaceRecognisesCocoaAndPosixCodes() {
        XCTAssertTrue(DownloadError.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)))
        XCTAssertTrue(DownloadError.isOutOfSpace(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))))
        XCTAssertTrue(DownloadError.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: 512, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])))
        XCTAssertFalse(DownloadError.isOutOfSpace(NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))), "control −: un permiso denegado no es disco lleno")
        XCTAssertEqual(DownloadError.writeFailure(NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES)), remaining: 5, free: 0, margin: 1), .io("Error Domain=NSPOSIXErrorDomain Code=13 \"Permission denied\""))
    }
}
