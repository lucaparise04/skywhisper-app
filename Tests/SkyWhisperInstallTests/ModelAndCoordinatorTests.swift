import XCTest
@testable import SkyWhisperInstall
import SkyWhisperCore

/// Un modelo de tres archivos pequeños servido desde memoria.
struct ModelRig {
    let root: URL, manifest: ModelManifest, spec: ModelSpec, server: MemoryServer
    let stats = DownloadStats()
    static let rev = String(repeating: "c", count: 40)

    init(sizes: [Int] = [300_000, 2 << 20, 5_000], revision: String = ModelRig.rev, shaOverride: [String: String] = [:], id: String = ModelID.voice) {
        root = tempDir("model")
        var files: [ModelFile] = []; var per: [String: Data] = [:]
        for (i, n) in sizes.enumerated() {
            let d = testBytes(n, seed: UInt64(100 + i)); let name = "f\(i).bin"
            per[name] = d; files.append(ModelFile(ruta: name, bytes: Int64(n), sha256: shaOverride[name] ?? sha256(d)))
        }
        spec = ModelSpec(id: id, repo: "o/r", revision: revision, archivos: files)
        manifest = ModelManifest(modelos: [spec])
        server = MemoryServer(Data()); server.perName = per
        FakeHTTP.server = server
    }
    func downloader(free: Int64 = 1 << 40, manifest m: ModelManifest? = nil, sleep: @escaping (TimeInterval) -> Void = { _ in }) -> ModelDownloader {
        var c = DownloadConfig(); c.checkpointBytes = 1 << 20
        return ModelDownloader(manifest: m ?? manifest, source: ModelSource(base: URL(string: "https://fake.test")!), modelsRoot: root.appendingPathComponent("Models"),
                               config: c, sessionConfiguration: fakeSession(), freeSpace: FakeFree(bytes: free), sleep: sleep, stats: stats)
    }
    func cleanup() { FakeHTTP.server = nil; try? FileManager.default.removeItem(at: root) }
}

final class ModelDownloaderTests: XCTestCase {
    func testDownloadsEveryFileAndWritesTheMarkLast() throws {
        let r = ModelRig(); defer { r.cleanup() }
        let d = r.downloader(); try d.download(ModelID.voice)
        let lay = d.layout(ModelID.voice)
        XCTAssertTrue(lay.isComplete(r.spec))
        XCTAssertTrue(FileManager.default.fileExists(atPath: lay.marker.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: lay.downloads.path), "los parciales se limpian al terminar")
        let mark = try JSONDecoder().decode(CompletionMark.self, from: Data(contentsOf: lay.marker))
        XCTAssertEqual(mark.revision, r.spec.revision)
        XCTAssertEqual(mark.archivos.count, 3)
    }

    func testNoMarkIfAFileFails() {
        let r = ModelRig(shaOverride: ["f1.bin": String(repeating: "0", count: 64)]); defer { r.cleanup() }
        let d = r.downloader()
        XCTAssertThrowsError(try d.download(ModelID.voice))
        XCTAssertFalse(FileManager.default.fileExists(atPath: d.layout(ModelID.voice).marker.path), "el motor solo arranca con la marca")
        XCTAssertFalse(d.layout(ModelID.voice).isComplete(r.spec))
    }

    func testPreflightDiskCheckCreatesNothing() {
        let r = ModelRig(); defer { r.cleanup() }
        let d = r.downloader(free: 1000)
        XCTAssertThrowsError(try d.download(ModelID.voice)) { guard case .download(.disk)? = $0 as? ModelDownloadError else { return XCTFail("\($0)") } }
        XCTAssertFalse(FileManager.default.fileExists(atPath: d.modelsRoot.path))
        XCTAssertEqual(r.server.requestCount, 0)
    }

    func testSecondRunDownloadsNothing() throws {
        let r = ModelRig(); defer { r.cleanup() }
        let d = r.downloader(); try d.download(ModelID.voice)
        let (bytes, reqs) = (r.stats.networkBytes, r.server.requestCount)
        try d.download(ModelID.voice)
        XCTAssertEqual(r.stats.networkBytes, bytes); XCTAssertEqual(r.server.requestCount, reqs)
    }

    func testNewRevisionWithSameFingerprintsKeepsFilesAndZeroBytes() throws {
        let r = ModelRig(); defer { r.cleanup() }
        try r.downloader().download(ModelID.voice)
        let before = r.stats.networkBytes
        let b = ModelManifest(modelos: [ModelSpec(id: r.spec.id, repo: r.spec.repo, revision: String(repeating: "d", count: 40), archivos: r.spec.archivos)])
        let d2 = r.downloader(manifest: b); try d2.download(ModelID.voice)
        XCTAssertEqual(r.stats.networkBytes, before, "los modelos no se bajan de nuevo si su huella no cambió")
        let mark = try JSONDecoder().decode(CompletionMark.self, from: Data(contentsOf: d2.layout(ModelID.voice).marker))
        XCTAssertEqual(mark.revision, String(repeating: "d", count: 40))
    }

    func testChangedFingerprintRetiresOnlyThatFile() throws {
        let r = ModelRig(); defer { r.cleanup() }
        try r.downloader().download(ModelID.voice)
        let before = r.stats.networkBytes
        // El servidor ahora sirve otra cosa en f2.bin y el manifiesto nuevo lo sabe; el resto no cambia.
        let newData = testBytes(5_000, seed: 777); r.server.perName["f2.bin"] = newData
        var files = r.spec.archivos; files[2] = ModelFile(ruta: "f2.bin", bytes: 5_000, sha256: sha256(newData))
        let m2 = ModelManifest(modelos: [ModelSpec(id: r.spec.id, repo: r.spec.repo, revision: String(repeating: "e", count: 40), archivos: files)])
        let d2 = r.downloader(manifest: m2); try d2.download(ModelID.voice)
        XCTAssertEqual(r.stats.networkBytes - before, 5_000)
        XCTAssertEqual(try Data(contentsOf: d2.layout(ModelID.voice).finalURL(files[2])), newData)
    }

    /// Los modelos que ya puso a mano un guion (sin marca) valen por el tamaño de sus archivos: la app de siempre no baja nada.
    func testLegacyModelWithoutMarkIsCompleteAndDownloadsNothing() throws {
        let r = ModelRig(); defer { r.cleanup() }
        let d = r.downloader(); let lay = d.layout(ModelID.voice)
        try FileManager.default.createDirectory(at: lay.root, withIntermediateDirectories: true)
        for (i, f) in r.spec.archivos.enumerated() { try testBytes(Int(f.bytes), seed: UInt64(100 + i)).write(to: lay.finalURL(f)) }
        XCTAssertTrue(lay.isComplete(r.spec))
        XCTAssertTrue(InstallProbe(manifest: r.manifest, modelsRoot: d.modelsRoot).voiceReady)
        try d.download(ModelID.voice)
        XCTAssertEqual(r.server.requestCount, 0)
    }

    func testUnknownModelIsRejected() {
        let r = ModelRig(); defer { r.cleanup() }
        XCTAssertThrowsError(try r.downloader().download("no-existe")) { XCTAssertEqual($0 as? ModelDownloadError, .unknownModel("no-existe")) }
    }

    func testRemainingBytesDiscountsWhatIsConfirmed() throws {
        let r = ModelRig(sizes: [4 << 20]); defer { r.cleanup() }
        let d = r.downloader(); let lay = d.layout(ModelID.voice); let f = r.spec.archivos[0]
        XCTAssertEqual(d.remainingBytes(ModelID.voice), Int64(4 << 20))
        try FileManager.default.createDirectory(at: lay.downloads, withIntermediateDirectories: true)
        PartialMeta(url: "u", size: f.bytes, etag: nil, confirmed: Int64(1 << 20)).write(lay.partialMetaURL(f))
        XCTAssertEqual(d.remainingBytes(ModelID.voice), Int64(3 << 20))
    }

    func testRemoveModelDeletesEverything() throws {
        let r = ModelRig(); defer { r.cleanup() }
        let d = r.downloader(); try d.download(ModelID.voice)
        d.removeModel(ModelID.voice)
        XCTAssertFalse(FileManager.default.fileExists(atPath: d.layout(ModelID.voice).root.path))
    }

    func testCancelledModelKeepsPartialForResume() throws {
        let r = ModelRig(sizes: [6 << 20]); defer { r.cleanup() }
        let d = r.downloader(); let token = CancelToken()
        XCTAssertThrowsError(try d.download(ModelID.voice, cancel: token) { if $0.bytesDone > 2 << 20 { token.cancel() } })
        XCTAssertTrue(FileManager.default.fileExists(atPath: d.layout(ModelID.voice).downloads.path))
        try d.download(ModelID.voice)
        XCTAssertTrue(d.layout(ModelID.voice).isComplete(r.spec))
        XCTAssertEqual(r.stats.networkBytes, Int64(6 << 20))
    }
}

final class InstallCoordinatorTests: XCTestCase {
    func make(_ r: ModelRig, tier: MemoryTier = .completo, free: Int64 = 1 << 40) -> InstallCoordinator {
        InstallCoordinator(downloader: r.downloader(free: free), stateURL: r.root.appendingPathComponent("install.json"), tier: tier, publish: { $0() })
    }
    /// Dos modelos: voz y limpieza.
    func twoModels() -> ModelRig {
        let r = ModelRig(sizes: [200_000, 300_000])
        return r
    }

    func testVoiceFirstThenCleanupAndBothCallbacksFire() throws {
        let voice = ModelRig(sizes: [200_000, 100_000], id: ModelID.voice); defer { voice.cleanup() }
        // El mismo servidor sirve los archivos de los dos modelos (nombres iguales, datos iguales): basta para el orden.
        let clean = ModelSpec(id: ModelID.cleanup, repo: "o/q", revision: ModelRig.rev, archivos: voice.spec.archivos)
        let manifest = ModelManifest(modelos: [voice.spec, clean])
        var c = DownloadConfig(); c.checkpointBytes = 1 << 20
        let dl = ModelDownloader(manifest: manifest, source: ModelSource(base: URL(string: "https://fake.test")!), modelsRoot: voice.root.appendingPathComponent("Models"),
                                 config: c, sessionConfiguration: fakeSession(), freeSpace: FakeFree(bytes: 1 << 40), sleep: { _ in })
        let co = InstallCoordinator(downloader: dl, stateURL: voice.root.appendingPathComponent("install.json"), tier: .completo, publish: { $0() })
        var order: [String] = []
        co.onVoiceReady = { order.append("voz") }; co.onCleanupReady = { order.append("limpieza") }
        co.start(withCleanup: true); co.waitUntilIdle()
        XCTAssertEqual(order, ["voz", "limpieza"])
        XCTAssertEqual(co.voice, .done); XCTAssertEqual(co.cleanup, .done)
        let saved = InstallStateStore.load(url: co.stateURL)
        XCTAssertEqual(saved?.modelos[ModelID.voice]?.estado, "listo"); XCTAssertEqual(saved?.modelos[ModelID.cleanup]?.estado, "listo")
    }

    func testLightTierDownloadsOnlyTheVoice() throws {
        let r = ModelRig(); defer { r.cleanup() }
        let clean = ModelSpec(id: ModelID.cleanup, repo: "o/q", revision: ModelRig.rev, archivos: r.spec.archivos)
        var c = DownloadConfig(); c.checkpointBytes = 1 << 20
        let dl = ModelDownloader(manifest: ModelManifest(modelos: [r.spec, clean]), source: ModelSource(base: URL(string: "https://fake.test")!),
                                 modelsRoot: r.root.appendingPathComponent("Models"), config: c, sessionConfiguration: fakeSession(),
                                 freeSpace: FakeFree(bytes: 1 << 40), sleep: { _ in })
        let co = InstallCoordinator(downloader: dl, stateURL: r.root.appendingPathComponent("install.json"), tier: .ligero, publish: { $0() })
        co.start(withCleanup: false); co.waitUntilIdle()
        XCTAssertEqual(co.voice, .done); XCTAssertEqual(co.cleanup, .pending)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dl.layout(ModelID.cleanup).root.path))
        XCTAssertEqual(co.tier, .ligero)
    }

    func testDiskFailureIsReportedAsTypedFailure() {
        let r = ModelRig(); defer { r.cleanup() }
        let co = make(r, free: 10)
        co.start(withCleanup: false); co.waitUntilIdle()
        guard case .failed(.notEnoughDisk(let m)) = co.voice else { return XCTFail("\(co.voice)") }
        XCTAssertGreaterThan(m, 0)
    }

    func testAlreadyInstalledVoiceStartsAsDone() throws {
        let r = ModelRig(); defer { r.cleanup() }
        try r.downloader().download(ModelID.voice)
        XCTAssertEqual(make(r).voice, .done)
    }

    func testPauseKeepsPartialAndRestartFinishes() throws {
        let r = ModelRig(sizes: [8 << 20]); defer { r.cleanup() }
        var co: InstallCoordinator!
        var paused = false
        let d = r.downloader()
        co = InstallCoordinator(downloader: d, stateURL: r.root.appendingPathComponent("install.json"), tier: .ligero, publish: { block in
            block()
            if !paused, case .downloading(let p) = co.voice, p.bytesDone > 2 << 20 { paused = true; co.pause() }
        })
        co.start(withCleanup: false); co.waitUntilIdle()
        XCTAssertEqual(co.voice, .paused)
        co.start(withCleanup: false); co.waitUntilIdle()
        XCTAssertEqual(co.voice, .done)
        XCTAssertEqual(r.stats.networkBytes, Int64(8 << 20), "reanudó sin repetir lo bajado")
    }

    func testWelcomeProgressIsPersisted() {
        let r = ModelRig(); defer { r.cleanup() }
        let co = make(r)
        co.recordWelcome(.step(4))
        XCTAssertEqual(InstallStateStore.load(url: co.stateURL)?.bienvenida, .step(4))
        co.recordWelcome(.done)
        XCTAssertEqual(InstallStateStore.load(url: co.stateURL)?.bienvenida, .done)
    }
}

final class CleanerHandoffTests: XCTestCase {
    final class Box: @unchecked Sendable { var dictating = false; var relaunched: [TimeInterval] = []; var fail = false }

    func make(_ box: Box, _ clock: ManualClock) -> CleanerHandoff {
        CleanerHandoff(isDictating: { box.dictating }, relaunch: { if box.fail { throw EngineError.died }; box.relaunched.append(clock.now) }, clock: clock)
    }

    /// Sin dictado: entra enseguida (≤ 30 s).
    func testRelaunchesAtOnceWithoutDictation() {
        let box = Box(), clock = ManualClock(start: 100); let h = make(box, clock)
        h.cleanupDownloaded()
        XCTAssertEqual(box.relaunched, [100]); XCTAssertEqual(h.state, .relaunched)
        XCTAssertLessThanOrEqual(box.relaunched[0] - 100, 30)
    }

    /// Con un dictado en curso (reloj inyectado): espera a que termine y entonces relanza.
    func testWaitsForTheDictationInProgress() {
        let box = Box(), clock = ManualClock(start: 0); let h = make(box, clock)
        box.dictating = true
        h.cleanupDownloaded()
        XCTAssertTrue(h.isWaiting); XCTAssertEqual(box.relaunched, [])
        for _ in 0..<20 { clock.advance(0.5); h.tick() }        // 10 s de dictado
        XCTAssertEqual(box.relaunched, [], "no se corta un dictado")
        box.dictating = false; clock.advance(0.5); h.tick()
        XCTAssertEqual(box.relaunched, [10.5]); XCTAssertEqual(h.state, .relaunched)
    }

    func testAskingTwiceRelaunchesOnce() {
        let box = Box(), clock = ManualClock(); let h = make(box, clock)
        h.cleanupDownloaded(); h.cleanupDownloaded(); h.tick()
        XCTAssertEqual(box.relaunched.count, 1)
    }

    func testRelaunchFailureIsVisibleAndRetriable() {
        let box = Box(), clock = ManualClock(); let h = make(box, clock)
        box.fail = true; h.cleanupDownloaded()
        XCTAssertEqual(h.state, .failed)
        box.fail = false; h.cleanupDownloaded()
        XCTAssertEqual(h.state, .relaunched)
    }

    func testTickWithNothingPendingDoesNothing() {
        let box = Box(), clock = ManualClock(); let h = make(box, clock)
        h.tick(); XCTAssertEqual(box.relaunched, []); XCTAssertEqual(h.state, .idle)
    }
}
