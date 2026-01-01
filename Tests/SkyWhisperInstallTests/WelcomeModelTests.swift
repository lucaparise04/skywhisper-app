import XCTest
@testable import SkyWhisperInstall

final class FakePermissions: PermissionProviding {
    var states: [WelcomePermission: WelcomePermissionState] = [.microphone: .notDetermined, .accessibility: .denied, .inputMonitoring: .denied]
    var opened: [WelcomePermission] = []
    var micRequests = 0
    func state(_ p: WelcomePermission) -> WelcomePermissionState { states[p] ?? .denied }
    func openPanel(_ p: WelcomePermission) { opened.append(p) }
    func requestMicrophone() { micRequests += 1 }
}

final class WelcomeModelTests: XCTestCase {
    private let GiB: UInt64 = 1 << 30
    func snap(mem: UInt64 = 16 << 30, free: Int64 = 100_000_000_000, arm: Bool = true, os: Int = 27) -> SystemSnapshot {
        SystemSnapshot(appleSilicon: arm, osMajor: os, physicalMemory: mem, freeDiskBytes: free)
    }
    struct Rigs { let r: ModelRig; let model: WelcomeModel; let perms: FakePermissions; let co: InstallCoordinator }
    func make(snapshot: SystemSnapshot, resumeAt: Int = 1) -> Rigs {
        let r = ModelRig(sizes: [200_000, 100_000])
        let clean = ModelSpec(id: ModelID.cleanup, repo: "o/q", revision: ModelRig.rev, archivos: r.spec.archivos)
        var c = DownloadConfig(); c.checkpointBytes = 1 << 20
        let dl = ModelDownloader(manifest: ModelManifest(modelos: [r.spec, clean]), source: ModelSource(base: URL(string: "https://fake.test")!),
                                 modelsRoot: r.root.appendingPathComponent("Models"), config: c, sessionConfiguration: fakeSession(),
                                 freeSpace: FakeFree(bytes: 1 << 40), sleep: { _ in })
        let co = InstallCoordinator(downloader: dl, stateURL: r.root.appendingPathComponent("install.json"),
                                    tier: MemoryTier.tier(physicalMemory: snapshot.physicalMemory), publish: { $0() })
        let perms = FakePermissions()
        return Rigs(r: r, model: WelcomeModel(coordinator: co, permissions: perms, snapshot: { snapshot }, resumeAt: resumeAt), perms: perms, co: co)
    }

    func testSixSteps() { XCTAssertEqual(WelcomeModel.stepCount, 6) }

    func testStartsAtStepOneByDefaultAndResumesWhereItLeft() {
        let a = make(snapshot: snap()); defer { a.r.cleanup() }
        XCTAssertEqual(a.model.step, 1)
        let b = make(snapshot: snap(), resumeAt: 4); defer { b.r.cleanup() }
        XCTAssertEqual(b.model.step, 4)
    }

    func testPermissionCardsShowThreeStatesWithAFakeProvider() {
        let a = make(snapshot: snap()); defer { a.r.cleanup() }
        XCTAssertEqual(a.model.permissions[.microphone], .notDetermined)
        XCTAssertEqual(a.model.permissions[.accessibility], .denied)
        a.perms.states[.accessibility] = .granted; a.model.refreshPermissions()
        XCTAssertEqual(a.model.permissions[.accessibility], .granted)
        XCTAssertEqual(Set(a.model.permissions.values), [.notDetermined, .denied, .granted])
        XCTAssertFalse(a.model.allPermissionsGranted)
    }

    func testMicrophoneNotDeterminedAsksWithTheSystemPromptOthersOpenThePanel() {
        let a = make(snapshot: snap()); defer { a.r.cleanup() }
        a.model.openPanel(.microphone); a.model.openPanel(.accessibility)
        XCTAssertEqual(a.perms.micRequests, 1); XCTAssertEqual(a.perms.opened, [.accessibility])
        a.perms.states[.microphone] = .denied; a.model.refreshPermissions(); a.model.openPanel(.microphone)
        XCTAssertEqual(a.perms.opened, [.accessibility, .microphone])
    }

    func testAllGrantedSkipsThePermissionStep() {
        let a = make(snapshot: snap()); defer { a.r.cleanup() }
        for p in WelcomePermission.allCases { a.perms.states[p] = .granted }
        a.model.refreshPermissions(); a.model.go(to: 2)
        a.model.next()
        XCTAssertEqual(a.model.step, 4)
    }

    func testMissingPermissionStopsAtStepThree() {
        let a = make(snapshot: snap()); defer { a.r.cleanup() }
        a.model.go(to: 2); a.model.next()
        XCTAssertEqual(a.model.step, 3)
    }

    func testNavigationIsClamped() {
        let a = make(snapshot: snap()); defer { a.r.cleanup() }
        a.model.back(); XCTAssertEqual(a.model.step, 1)
        a.model.go(to: 99); XCTAssertEqual(a.model.step, 6)
        a.model.next(); XCTAssertEqual(a.model.step, 6)
    }

    func testStepIsPersistedAndFinishWritesDone() {
        let a = make(snapshot: snap()); defer { a.r.cleanup() }
        a.model.go(to: 3)
        XCTAssertEqual(InstallStateStore.load(url: a.co.stateURL)?.bienvenida, .step(3))
        a.model.finish()
        XCTAssertEqual(InstallStateStore.load(url: a.co.stateURL)?.bienvenida, .done)
    }

    func testEightGBMacIsLightAndSkipsTheLocalCleanup() {
        let a = make(snapshot: snap(mem: 8 * GiB)); defer { a.r.cleanup() }
        XCTAssertEqual(a.model.tier, .ligero); XCTAssertFalse(a.model.wantsLocalCleanup)
        XCTAssertEqual(a.model.remainingDownloadBytes, 300_000, "solo la voz")
        a.model.wantsLocalCleanup = true
        XCTAssertEqual(a.model.remainingDownloadBytes, 600_000, "con la limpieza como opción avisada")
    }

    func testSixteenGBMacIsFull() {
        let a = make(snapshot: snap(mem: 16 * GiB)); defer { a.r.cleanup() }
        XCTAssertEqual(a.model.tier, .completo); XCTAssertTrue(a.model.wantsLocalCleanup)
    }

    func testLowDiskBlocksTheStart() {
        let a = make(snapshot: snap(free: 100)); defer { a.r.cleanup() }
        XCTAssertFalse(a.model.canStart)
        guard case .notEnoughDisk? = a.model.problems.first else { return XCTFail("\(a.model.problems)") }
        a.model.startDownload()
        XCTAssertFalse(a.model.consented, "sin disco no se conecta a nada")
        XCTAssertEqual(a.r.server.requestCount, 0)
    }

    func testIntelAndOldSystemAreReportedWithTheirCause() {
        let a = make(snapshot: snap(arm: false, os: 13)); defer { a.r.cleanup() }
        XCTAssertTrue(a.model.problems.contains(.notAppleSilicon)); XCTAssertTrue(a.model.problems.contains(.oldSystem(13)))
    }

    func testNoConnectionBeforeTheUserPressesDownload() {
        let a = make(snapshot: snap()); defer { a.r.cleanup() }
        XCTAssertFalse(a.model.consented); XCTAssertEqual(a.r.server.requestCount, 0)
        a.model.startDownload(); a.co.waitUntilIdle()
        XCTAssertTrue(a.model.consented); XCTAssertGreaterThan(a.r.server.requestCount, 0)
    }

    func testDictationTrialOpensAsSoonAsTheVoiceIsThere() {
        let a = make(snapshot: snap()); defer { a.r.cleanup() }
        XCTAssertFalse(a.model.canTryDictation)
        a.model.startDownload(); a.co.waitUntilIdle()
        XCTAssertTrue(a.model.canTryDictation)
    }

    func testReallyReadyNeedsVoiceAndThreePermissions() {
        let a = make(snapshot: snap()); defer { a.r.cleanup() }
        a.model.startDownload(); a.co.waitUntilIdle()
        XCTAssertFalse(a.model.isReallyReady, "la voz sola no basta: «Listo» no se dice con un permiso por conceder")
        for p in WelcomePermission.allCases { a.perms.states[p] = .granted }
        a.model.refreshPermissions()
        XCTAssertTrue(a.model.isReallyReady)
    }
}
