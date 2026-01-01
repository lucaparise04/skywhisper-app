import XCTest
@testable import SkyWhisperInstall

final class DownloaderTests: XCTestCase {
    /// Unidad de las pruebas: 64 KiB (antes 1 MiB). Los tamaños de archivo, cortes y confirmaciones se escalan juntos (con `Rig.checkpointBytes` a la misma escala),
    /// así cada prueba comprueba lo mismo con la dieciseisava parte de los bytes escritos al disco.
    let MB = 1 << 16

    func testCompleteDownloadVerifiesAndPlaces() throws {
        let rig = Rig(size: 6 * MB); defer { rig.cleanup() }
        try rig.downloader().run()
        XCTAssertEqual(rig.finalData, rig.data)
        XCTAssertEqual(rig.stats.networkBytes, Int64(6 * MB))
        XCTAssertEqual(rig.stats.attempts, 1)
    }

    func testNothingIsLeftBesideTheFinalFile() throws {
        let rig = Rig(size: 3 * MB); defer { rig.cleanup() }
        try rig.downloader().run()
        XCTAssertEqual(rig.listing(), [".descargas", "weights.safetensors"], "ni parcial ni nota de lo confirmado")
    }

    /// Plano: cortes en 5 puntos distintos → 5 de 5 terminan con la huella correcta, retomando justo donde se cortó.
    func testFiveCutPointsAllFinishWithTheRightFingerprint() throws {
        var ok = 0
        for frac in [0.05, 0.25, 0.5, 0.75, 0.97] {
            let rig = Rig(size: 8 * MB, seed: UInt64(frac * 1000)); defer { rig.cleanup() }
            let cut = Int(Double(8 * MB) * frac)
            rig.server.cutQueue = [cut]
            try rig.downloader().run()
            XCTAssertEqual(rig.finalData, rig.data, "corte en \(cut)")
            XCTAssertEqual(rig.stats.attempts, 2)
            // El servidor falso puede perder lo que aún no había entregado cuando cortó: se retoma en lo que de verdad llegó (nunca más allá del corte).
            XCTAssertEqual(rig.stats.resumedAt.count, 2)
            XCTAssertLessThanOrEqual(rig.stats.resumedAt[1], Int64(cut))
            XCTAssertEqual(rig.stats.networkBytes, Int64(8 * MB), "no se repite ni un byte")
            ok += 1
        }
        XCTAssertEqual(ok, 5)
    }

    func testTwoCutsInARow() throws {
        let rig = Rig(size: 6 * MB); defer { rig.cleanup() }
        rig.server.cutQueue = [1 * MB, 2 * MB]
        try rig.downloader().run()
        XCTAssertEqual(rig.finalData, rig.data)
        XCTAssertEqual(rig.stats.attempts, 3)
    }

    /// Plano: un byte cambiado → falla, 0 archivos dejados y UN único reintento desde cero.
    func testChangedByteFailsLeavesNothingAndRetriesFromScratchOnce() {
        let rig = Rig(size: 5 * MB); defer { rig.cleanup() }
        rig.server.corruptAt = 3 * MB
        XCTAssertThrowsError(try rig.downloader().run()) { XCTAssertEqual($0 as? DownloadError, .corrupted("weights.safetensors")) }
        XCTAssertEqual(rig.stats.restartsFromScratch, 1)
        XCTAssertEqual(rig.stats.attempts, 2)
        XCTAssertEqual(rig.listing().filter { !$0.isEmpty && !$0.hasSuffix(".descargas") }, [], "0 archivos dejados")
        XCTAssertNil(rig.finalData)
    }

    func testChangedByteOnlyOnceRecoversOnTheScratchRetry() throws {
        let rig = Rig(size: 5 * MB); defer { rig.cleanup() }
        rig.server.corruptAt = 2 * MB; rig.server.corruptOnce = true
        try rig.downloader().run()
        XCTAssertEqual(rig.finalData, rig.data)
        XCTAssertEqual(rig.stats.restartsFromScratch, 1)
    }

    // MARK: disco

    func testDiskCaseNoSpaceAtAllWritesNothing() {
        let rig = Rig(size: 4 * MB); defer { rig.cleanup() }
        XCTAssertThrowsError(try rig.downloader(free: 0).run()) {
            guard case .disk(.insufficient)? = $0 as? DownloadError else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(rig.server.requestCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: rig.layout.root.path), "no se crea ni la carpeta")
    }
    func testDiskCaseOneByteShortOfTheMarginWritesNothing() {
        let rig = Rig(size: 4 * MB); defer { rig.cleanup() }
        let free = Int64(4 * MB) + DiskGuard.margin - 1
        XCTAssertThrowsError(try rig.downloader(free: free).run())
        XCTAssertEqual(rig.server.requestCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: rig.layout.root.path))
    }
    func testDiskCaseExactlyEnoughDownloads() throws {
        let rig = Rig(size: 4 * MB); defer { rig.cleanup() }
        try rig.downloader(free: Int64(4 * MB) + DiskGuard.margin).run()
        XCTAssertEqual(rig.finalData, rig.data)
    }
    func testDiskCaseWithAPartialOnlyCountsWhatIsMissing() throws {
        let rig = Rig(size: 4 * MB); defer { rig.cleanup() }
        try plantPartial(rig, confirmed: 3 * MB, garbage: 0)
        // Faltan 1 MB: con 1 MB + margen - 1 no cabe; con 1 MB + margen, sí.
        XCTAssertThrowsError(try rig.downloader(free: Int64(MB) + DiskGuard.margin - 1).run())
        XCTAssertEqual(rig.server.requestCount, 0)
        XCTAssertEqual(try Data(contentsOf: rig.layout.partialURL(rig.file)).count, 3 * MB, "el parcial no se tocó")
        try rig.downloader(free: Int64(MB) + DiskGuard.margin).run()
        XCTAssertEqual(rig.finalData, rig.data)
    }

    // MARK: apagón

    /// Planta lo que dejaría un apagón: bytes buenos hasta `confirmed`, basura después y la nota con lo confirmado.
    func plantPartial(_ rig: Rig, confirmed: Int, garbage: Int, etag: String? = "\"v1\"", url: String? = nil) throws {
        try FileManager.default.createDirectory(at: rig.layout.downloads, withIntermediateDirectories: true)
        var bytes = rig.data.prefix(confirmed)
        bytes.append(Data(repeating: 0, count: garbage))
        try bytes.write(to: rig.layout.partialURL(rig.file))
        PartialMeta(url: url ?? rig.url.absoluteString, size: rig.file.bytes, etag: etag, confirmed: Int64(confirmed)).write(rig.layout.partialMetaURL(rig.file))
    }

    func testPowerLossAtFiveOffsetsRecoversWithoutRepeatingConfirmedBytes() throws {
        var ok = 0
        for (i, frac) in [0.1, 0.3, 0.5, 0.7, 0.9].enumerated() {
            let rig = Rig(size: 8 * MB, seed: UInt64(50 + i)); defer { rig.cleanup() }
            let confirmed = Int(Double(8 * MB) * frac) / 4096 * 4096
            try plantPartial(rig, confirmed: confirmed, garbage: 94_000)      // basura tras el último punto confirmado
            try rig.downloader().run()
            XCTAssertEqual(rig.finalData, rig.data, "confirmado en \(confirmed)")
            XCTAssertEqual(rig.stats.networkBytes, Int64(8 * MB - confirmed))
            XCTAssertEqual(rig.stats.resumedAt, [Int64(confirmed)])
            XCTAssertEqual(rig.stats.restartsFromScratch, 0, "la basura se descarta, no obliga a empezar de cero")
            ok += 1
        }
        XCTAssertEqual(ok, 5)
    }

    func testControlTheGarbagePartialReallyDiffers() throws {
        let rig = Rig(size: 4 * MB); defer { rig.cleanup() }
        try plantPartial(rig, confirmed: 1 * MB, garbage: 31_000)
        let planted = try Data(contentsOf: rig.layout.partialURL(rig.file))
        XCTAssertNotEqual(planted, rig.data.prefix(planted.count), "control: el parcial plantado NO es un prefijo bueno")
    }

    func testPartialShorterThanConfirmedResumesAtTheRealLength() throws {
        let rig = Rig(size: 4 * MB); defer { rig.cleanup() }
        try plantPartial(rig, confirmed: 2 * MB, garbage: 0)
        PartialMeta(url: rig.url.absoluteString, size: rig.file.bytes, etag: nil, confirmed: Int64(3 * MB)).write(rig.layout.partialMetaURL(rig.file))
        try rig.downloader().run()
        XCTAssertEqual(rig.finalData, rig.data)
        XCTAssertEqual(rig.stats.resumedAt, [Int64(2 * MB)])
    }

    func testPartialOfAnotherURLIsDiscarded() throws {
        let rig = Rig(size: 3 * MB); defer { rig.cleanup() }
        try plantPartial(rig, confirmed: 1 * MB, garbage: 0, url: "https://otro.test/x")
        try rig.downloader().run()
        XCTAssertEqual(rig.stats.resumedAt, [0])
        XCTAssertEqual(rig.finalData, rig.data)
    }

    // MARK: cancelar, reanudar, red

    func testCancelKeepsThePartialAndResumeFinishes() throws {
        let rig = Rig(size: 8 * MB); defer { rig.cleanup() }
        let token = CancelToken()
        XCTAssertThrowsError(try rig.downloader(cancel: token, progress: { if $0.bytesDone >= Int64(3 * self.MB) { token.cancel() } }).run()) {
            XCTAssertEqual($0 as? DownloadError, .cancelled)
        }
        let kept = PartialMeta.read(rig.layout.partialMetaURL(rig.file))
        XCTAssertNotNil(kept); XCTAssertGreaterThanOrEqual(kept?.confirmed ?? 0, Int64(3 * MB))
        XCTAssertNil(rig.finalData)
        try rig.downloader().run()
        XCTAssertEqual(rig.finalData, rig.data)
        XCTAssertEqual(rig.stats.resumedAt.last, kept?.confirmed)
        XCTAssertEqual(rig.stats.networkBytes, Int64(8 * MB), "lo bajado antes de cancelar no se repite")
    }

    func testNetworkGoesAndComesBack() throws {
        let rig = Rig(size: 3 * MB); defer { rig.cleanup() }
        rig.server.offlineRequests = 3
        var waiting = false
        try rig.downloader(progress: { if $0.waitingForNetwork { waiting = true } }).run()
        XCTAssertEqual(rig.finalData, rig.data)
        XCTAssertEqual(rig.stats.sleeps, [2, 4, 8])
        XCTAssertTrue(waiting, "la interfaz tiene que poder decir «sin conexión: seguirá cuando vuelva»")
    }

    func testSixFailuresInARowStopAndWaitForTheUser() {
        let rig = Rig(size: 3 * MB); defer { rig.cleanup() }
        rig.server.offlineRequests = 100
        XCTAssertThrowsError(try rig.downloader().run()) { guard case .retriesExhausted? = $0 as? DownloadError else { return XCTFail("\($0)") } }
        XCTAssertEqual(rig.stats.sleeps, [2, 4, 8, 16, 30])
        XCTAssertEqual(rig.stats.attempts, 6)
        XCTAssertEqual(rig.server.requestCount, 6)
    }

    func testBackoffScheduleIsTheDocumentedOne() { XCTAssertEqual(DownloadConfig().backoff, [2, 4, 8, 16, 30]) }

    func testServerErrorRetriesThenSucceeds() throws {
        let rig = Rig(size: 2 * MB); defer { rig.cleanup() }
        rig.server.status = 503
        try rig.downloader(sleep: { _ in rig.server.status = nil }).run()
        XCTAssertEqual(rig.finalData, rig.data)
        XCTAssertEqual(rig.stats.sleeps, [2])
    }

    func testNotFoundIsFatalWithoutRetries() {
        let rig = Rig(size: 2 * MB); defer { rig.cleanup() }
        rig.server.status = 404
        XCTAssertThrowsError(try rig.downloader().run()) { XCTAssertEqual($0 as? DownloadError, .http(404)) }
        XCTAssertEqual(rig.server.requestCount, 1)
    }

    // MARK: tamaño anunciado y manifiesto

    func testServerAnnouncingAnotherSizeIsRejectedWithoutRetry() {
        let rig = Rig(size: 3 * MB); defer { rig.cleanup() }
        rig.server.announcedTotal = Int64(3 * MB + 1)
        XCTAssertThrowsError(try rig.downloader().run()) {
            XCTAssertEqual($0 as? DownloadError, .sizeMismatch(expected: Int64(3 * MB), announced: Int64(3 * MB + 1)))
        }
        XCTAssertEqual(rig.stats.attempts, 1)
        XCTAssertNil(rig.finalData)
    }

    /// Plano: un `Models.json` con tamaño distinto → rechazado (en los dos sentidos).
    func testManifestSizeDifferentFromTheRealFileIsRejected() {
        for delta in [7, -7] {
            let base = Rig(size: 3 * MB); defer { base.cleanup() }
            let wrong = ModelFile(ruta: base.file.ruta, bytes: base.file.bytes + Int64(delta), sha256: base.file.sha256)
            let dl = FileDownloader(url: base.url, file: wrong, layout: base.layout, config: base.config, sessionConfiguration: fakeSession(),
                                    freeSpace: FakeFree(bytes: 1 << 40), sleep: { _ in }, stats: base.stats)
            XCTAssertThrowsError(try dl.run(), "delta \(delta)") { guard case .sizeMismatch? = $0 as? DownloadError else { return XCTFail("\($0)") } }
            XCTAssertNil(base.finalData)
        }
    }

    func testServerIgnoringRangeRestartsFromScratchAndStillFinishes() throws {
        let rig = Rig(size: 4 * MB); defer { rig.cleanup() }
        rig.server.cutQueue = [2 * MB]; rig.server.ignoreRange = true
        try rig.downloader().run()
        XCTAssertEqual(rig.finalData, rig.data)
        XCTAssertGreaterThanOrEqual(rig.stats.restartsFromScratch, 1)
    }

    func testAlreadyPlacedFileMakesNoRequest() throws {
        let rig = Rig(size: 2 * MB); defer { rig.cleanup() }
        try rig.downloader().run()
        let before = rig.server.requestCount
        try rig.downloader().run()
        XCTAssertEqual(rig.server.requestCount, before)
    }

    func testProgressNeverGoesBackwardsAndEndsAtTheTotal() throws {
        let rig = Rig(size: 4 * MB); defer { rig.cleanup() }
        var seen: [Int64] = []
        try rig.downloader(progress: { seen.append($0.bytesDone) }).run()
        XCTAssertEqual(seen, seen.sorted())
        XCTAssertEqual(seen.last, Int64(4 * MB))
    }

    func testRangeHeaderCarriesTheConfirmedOffset() throws {
        let rig = Rig(size: 4 * MB); defer { rig.cleanup() }
        rig.server.cutQueue = [94_000]
        try rig.downloader().run()
        XCTAssertEqual(rig.server.ranges.count, 2)
        XCTAssertNil(rig.server.ranges[0])
        let at = rig.stats.resumedAt[1]
        XCTAssertEqual(rig.server.ranges[1], at > 0 ? "bytes=\(at)-" : nil)
    }
}
