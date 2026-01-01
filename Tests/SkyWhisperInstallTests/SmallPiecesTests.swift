import XCTest
@testable import SkyWhisperInstall

final class MemoryTierTests: XCTestCase {
    private let GiB: UInt64 = 1024 * 1024 * 1024
    func testEightGiBIsLight() { XCTAssertEqual(MemoryTier.tier(physicalMemory: 8 * GiB), .ligero) }
    func testNineGiBIsFull() { XCTAssertEqual(MemoryTier.tier(physicalMemory: 9 * GiB), .completo) }
    func testSixteenGiBIsFull() { XCTAssertEqual(MemoryTier.tier(physicalMemory: 16 * GiB), .completo) }
    func testThirtyTwoGiBIsFull() { XCTAssertEqual(MemoryTier.tier(physicalMemory: 32 * GiB), .completo) }
    func testFourGiBIsLight() { XCTAssertEqual(MemoryTier.tier(physicalMemory: 4 * GiB), .ligero) }
    func testOneByteOverTheLineIsFull() { XCTAssertEqual(MemoryTier.tier(physicalMemory: 8 * GiB + 1), .completo) }
    func testThresholdConstant() { XCTAssertEqual(MemoryTier.ligeroHasta, 8 * GiB) }
}

final class TranslocationTests: XCTestCase {
    func testDetectsTranslocatedPath() {
        XCTAssertTrue(Translocation.isTranslocated(bundlePath: "/private/var/folders/ab/xyz/AppTranslocation/6F1A-22/d/SkyWhisper.app"))
    }
    func testApplicationsIsNotTranslocated() { XCTAssertFalse(Translocation.isTranslocated(bundlePath: "/Applications/SkyWhisper.app")) }
    func testDownloadsIsNotTranslocatedByItself() { XCTAssertFalse(Translocation.isTranslocated(bundlePath: "/Users/x/Downloads/SkyWhisper.app")) }
    func testNameThatLooksSimilarIsNot() { XCTAssertFalse(Translocation.isTranslocated(bundlePath: "/Users/x/AppTranslocationNotes/SkyWhisper.app")) }
}

final class DiskGuardTests: XCTestCase {
    func testEnoughSpacePasses() { XCTAssertNoThrow(try DiskGuard.check(neededBytes: 1_000, free: 1_000 + 500, margin: 500)) }
    func testOneByteShortFails() {
        XCTAssertThrowsError(try DiskGuard.check(neededBytes: 1_000, free: 1_499, margin: 500)) {
            XCTAssertEqual($0 as? DiskError, .insufficient(missingBytes: 1))
        }
    }
    func testDefaultMarginIs500MB() { XCTAssertEqual(DiskGuard.margin, 500_000_000) }
    func testMissingTextUsesCommaDecimals() { XCTAssertEqual(DiskGuard.gigabytesText(1_600_000_000), "1,6 GB") }
    func testSystemFreeSpaceReadsARealVolume() {
        XCTAssertGreaterThan(SystemFreeSpace().availableBytes(at: FileManager.default.temporaryDirectory.appendingPathComponent("no/existe/todavia")), 0)
    }
}

final class UpdatesLinkTests: XCTestCase {
    /// Mientras la dirección esté vacía, «Buscar actualizaciones» no se muestra.
    func testNoAddressMeansNoButton() {
        XCTAssertEqual(UpdatesLink.pageAddress, "")
        XCTAssertFalse(UpdatesLink.isAvailable)
        XCTAssertNil(UpdatesLink.url)
    }
}

final class InstallStateTests: XCTestCase {
    func testRoundTripKeepsEverything() throws {
        let dir = tempDir("state"); defer { try? FileManager.default.removeItem(at: dir) }
        var s = InstallState(); s.bienvenida = .step(3); s.nivel = .ligero
        s.modelos["a"] = ModelRecord(revision: String(repeating: "b", count: 40), estado: "listo")
        let url = dir.appendingPathComponent("install.json")
        try InstallStateStore.save(s, to: url)
        XCTAssertEqual(InstallStateStore.load(url: url), s)
    }
    func testWelcomeProgressSpellings() throws {
        let enc = JSONEncoder()
        XCTAssertEqual(String(data: try enc.encode(["x": WelcomeProgress.pending]), encoding: .utf8), "{\"x\":\"pendiente\"}")
        XCTAssertEqual(String(data: try enc.encode(["x": WelcomeProgress.done]), encoding: .utf8), "{\"x\":\"hecha\"}")
        XCTAssertEqual(String(data: try enc.encode(["x": WelcomeProgress.step(4)]), encoding: .utf8), "{\"x\":\"paso 4\"}")
    }
    func testUnknownProgressTextFallsBackToPending() throws {
        let d = Data(#"{"schemaVersion":1,"bienvenida":"paso 99","nivel":"completo","modelos":{}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(InstallState.self, from: d).bienvenida, .pending)
    }
    func testMissingFileIsNil() { XCTAssertNil(InstallStateStore.load(url: URL(fileURLWithPath: "/no/existe/install.json"))) }
    func testFileIsPrivate() throws {
        let dir = tempDir("state"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("install.json")
        try InstallStateStore.save(InstallState(), to: url)
        let mode = (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(mode, 0o600)
    }
    func testSecondSaveReplacesFirst() throws {
        let dir = tempDir("state"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("install.json")
        var s = InstallState(); try InstallStateStore.save(s, to: url)
        s.bienvenida = .done; try InstallStateStore.save(s, to: url)
        XCTAssertEqual(InstallStateStore.load(url: url)?.bienvenida, .done)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.appendingPathExtension("tmp").path))
    }
    func testContainsNoPersonalFields() throws {
        let dir = tempDir("state"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("install.json")
        try InstallStateStore.save(InstallState(), to: url)
        let keys = Set(try (JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]).keys)
        XCTAssertEqual(keys, ["schemaVersion", "bienvenida", "nivel", "modelos"])
    }
}

final class WelcomeDecisionTests: XCTestCase {
    func testVoiceReadyWithoutInstallJsonShowsNothing() { XCTAssertFalse(WelcomeDecision.shouldShow(voiceReady: true, saved: nil)) }
    func testNoVoiceShowsWelcome() { XCTAssertTrue(WelcomeDecision.shouldShow(voiceReady: false, saved: nil)) }
    func testDoneAndVoiceShowsNothing() {
        var s = InstallState(); s.bienvenida = .done
        XCTAssertFalse(WelcomeDecision.shouldShow(voiceReady: true, saved: s))
    }
    func testDoneButVoiceRemovedShowsAgain() {
        var s = InstallState(); s.bienvenida = .done
        XCTAssertTrue(WelcomeDecision.shouldShow(voiceReady: false, saved: s))
        XCTAssertEqual(WelcomeDecision.resumeStep(saved: s, voiceReady: false), 2)
    }
    func testHalfWayWithVoiceStillShows() {
        var s = InstallState(); s.bienvenida = .step(3)
        XCTAssertTrue(WelcomeDecision.shouldShow(voiceReady: true, saved: s))
        XCTAssertEqual(WelcomeDecision.resumeStep(saved: s, voiceReady: true), 3)
    }
    func testFreshStartsAtOne() { XCTAssertEqual(WelcomeDecision.resumeStep(saved: nil, voiceReady: false), 1) }
}

import SkyWhisperCore
final class StatusMenuInstallTests: XCTestCase {
    func base() -> StatusMenuSpec { StatusMenuSpec.make(stateText: "Listo", missing: [], recent: [], cleanupEnabled: true) }
    func testWelcomeEntryAlwaysThereAndRightAfterDataFolder() {
        let t = base().withInstallEntries(updatesAvailable: false).titles
        let i = t.firstIndex(of: "Abrir carpeta de datos")!
        XCTAssertEqual(t[i + 1], "Primeros pasos…")
        XCTAssertFalse(t.contains("Buscar actualizaciones"))
    }
    /// Sin dirección de página de versiones, «Buscar actualizaciones» no existe en el menú.
    func testUpdatesEntryHiddenWithoutTheAddress() {
        XCTAssertFalse(base().withInstallEntries().titles.contains("Buscar actualizaciones"))
        XCTAssertTrue(base().withInstallEntries(updatesAvailable: true).titles.contains("Buscar actualizaciones"))
    }
    func testQuitStaysLast() { XCTAssertEqual(base().withInstallEntries(updatesAvailable: true).titles.last, "Salir de SkyWhisper") }
    func testNothingElseChanged() {
        let a = base().titles, b = base().withInstallEntries(updatesAvailable: true).titles.filter { $0 != "Primeros pasos…" && $0 != "Buscar actualizaciones" }
        XCTAssertEqual(a, b)
    }
}
