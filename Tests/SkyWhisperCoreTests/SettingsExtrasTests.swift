import XCTest
@testable import SkyWhisperCore

// 4.7 (otra tecla), 4.8 (abrir al encender), 5.6 (sonidos) y el «nunca guardar audio» de 4.6.

final class HotkeyCaptureTests: XCTestCase {
    func testModifiersOfEachSideAreAcceptedOnPressOnly() {
        let right = HotkeySetting(keyCode: 61, deviceMask: 0x40)
        XCTAssertEqual(HotkeyCapture.flagsChanged(keyCode: 61, rawFlags: 0x80000 | 0x40), .accepted(right))
        XCTAssertEqual(HotkeyCapture.flagsChanged(keyCode: 61, rawFlags: 0), .ignored, "soltar no cuenta")
        for (code, mask) in [(54, 0x10), (55, 0x8), (58, 0x20), (59, 0x1), (62, 0x2000), (56, 0x2), (60, 0x4), (63, 0x800000)] {
            XCTAssertEqual(HotkeyCapture.flagsChanged(keyCode: code, rawFlags: UInt64(mask)), .accepted(HotkeySetting(keyCode: code, deviceMask: mask)), "código \(code)")
        }
        XCTAssertEqual(HotkeyCapture.flagsChanged(keyCode: 99, rawFlags: 0x40), .ignored)
    }

    func testFunctionKeysAreAccepted() {
        for (code, name) in HotkeyKeys.functionKeys {
            guard case .accepted(let k) = HotkeyCapture.keyDown(keyCode: code, autorepeat: false) else { return XCTFail(name) }
            XCTAssertTrue(k.isFunctionKey); XCTAssertEqual(k.displayName, name); XCTAssertEqual(k.deviceMask, 0)
        }
        XCTAssertEqual(HotkeyCapture.keyDown(keyCode: 96, autorepeat: true), .ignored)
    }

    /// Control −: una letra suelta (A = 0, barra espaciadora, Intro…) y Bloq Mayús se rechazan con motivo; Esc cancela.
    func testLettersAndCapsLockAreRejectedWithAReasonAndEscCancels() {
        for code in [0, 1, 18, 49, 36, 48, 51, 123, 126] {
            guard case .rejected(let why) = HotkeyCapture.keyDown(keyCode: code, autorepeat: false) else { return XCTFail("código \(code) debía rechazarse") }
            XCTAssertTrue(why.contains("letra"), why)
        }
        guard case .rejected(let caps) = HotkeyCapture.flagsChanged(keyCode: 57, rawFlags: 0x10000) else { return XCTFail() }
        XCTAssertTrue(caps.contains("Bloq Mayús"))
        XCTAssertEqual(HotkeyCapture.keyDown(keyCode: 53, autorepeat: false), .cancelled)
    }

    func testAdviceFlagsOtherAppAndSystemClashes() {
        XCTAssertTrue(HotkeyCapture.advice(for: .rightCommand).joined().contains("app de dictado"))
        XCTAssertFalse(HotkeyCapture.advice(for: .rightOption).joined().contains("app de dictado"))
        XCTAssertTrue(HotkeyCapture.advice(for: HotkeySetting(keyCode: 63, deviceMask: 0x800000)).joined().contains("emojis"))
        XCTAssertTrue(HotkeyCapture.advice(for: HotkeySetting(keyCode: 55, deviceMask: 0x8)).joined().contains("atajos"))
        let f5 = HotkeyCapture.advice(for: HotkeySetting(keyCode: 96, deviceMask: 0)).joined()
        XCTAssertTrue(f5.contains("sistema") && f5.contains("sigue llegando"))
        XCTAssertFalse(HotkeyCapture.advice(for: HotkeySetting(keyCode: 105, deviceMask: 0)).joined().contains("brillo"), "F13 no choca con el sistema")
    }
}

final class HotkeyPickerModelTests: XCTestCase {
    private func picker(_ s: Settings = Settings()) -> (HotkeyPickerModel, SettingsAccess.Box) {
        let (a, box) = SettingsAccess.inMemory(s); return (HotkeyPickerModel(settings: a), box)
    }

    func testListenThenAModifierIsSavedAndStopsListening() {
        var s = Settings(); s.vocabulary = ["a"]
        let (p, box) = picker(s)
        var changes: [Bool] = []
        p.onListeningChanged = { changes.append($0) }
        XCTAssertEqual(p.name, "⌥ derecho")
        p.startListening()
        p.receiveFlagsChanged(keyCode: 62, rawFlags: 0x2000)
        XCTAssertEqual(box.settings.hotkey, HotkeySetting(keyCode: 62, deviceMask: 0x2000)); XCTAssertEqual(p.name, "⌃ derecho")
        XCTAssertFalse(p.isListening); XCTAssertEqual(changes, [true, false])
        XCTAssertEqual(box.settings.vocabulary, ["a"], "solo cambia la tecla")
    }

    func testALetterIsRejectedWithAReasonKeepsListeningAndChangesNothing() {
        let (p, box) = picker()
        p.startListening()
        p.receiveKeyDown(keyCode: 0, autorepeat: false)
        XCTAssertNotNil(p.rejection); XCTAssertTrue(p.isListening)
        XCTAssertEqual(box.settings.hotkey, HotkeySetting(), "la tecla de siempre sigue")
        XCTAssertEqual(box.saves, 0)
        p.receiveKeyDown(keyCode: 96, autorepeat: false)             // F5 sí vale
        XCTAssertNil(p.rejection); XCTAssertEqual(p.name, "F5"); XCTAssertEqual(box.saves, 1)
    }

    func testEscCancelsAndNothingIsHeardWhenNotListening() {
        let (p, box) = picker()
        p.receiveFlagsChanged(keyCode: 62, rawFlags: 0x2000)
        XCTAssertEqual(box.saves, 0, "sin «Cambiar…» no se escucha nada")
        p.startListening(); p.receiveKeyDown(keyCode: 53, autorepeat: false)
        XCTAssertFalse(p.isListening); XCTAssertEqual(box.saves, 0)
    }

    /// Control −: volver al valor por defecto deja ⌘ derecho.
    func testRestoreDefaultGoesBackToRightCommand() {
        var s = Settings(); s.hotkey = HotkeySetting(keyCode: 96, deviceMask: 0)
        let (p, box) = picker(s)
        XCTAssertTrue(p.canRestore)
        p.restoreDefault()
        XCTAssertEqual(box.settings.hotkey, HotkeySetting(keyCode: 54, deviceMask: 0x10)); XCTAssertEqual(p.name, "⌘ derecho"); XCTAssertFalse(p.canRestore)
        XCTAssertTrue(p.advice.joined().contains("app de dictado"))
    }

    func testHomeShowsTheNewKeyName() {
        XCTAssertEqual(HotkeyChoice.title(for: HotkeySetting(keyCode: 96, deviceMask: 0)), "F5")
        XCTAssertEqual(HotkeyChoice.title(for: HotkeySetting(keyCode: 63, deviceMask: 0x800000)), "fn")
    }
}

final class FakeLoginItem: LoginItemService {
    var status: LoginItemStatus = .notRegistered
    var registerResult: LoginItemStatus = .enabled
    var failRegister = false
    private(set) var registers = 0, unregisters = 0, opened = 0
    func register() throws { registers += 1; if failRegister { throw NSError(domain: "x", code: 1) }; status = registerResult }
    func unregister() throws { unregisters += 1; status = .notRegistered }
    func openSystemSettings() { opened += 1 }
}

final class LaunchAtLoginModelTests: XCTestCase {
    /// Control −: sin tocar el interruptor, el estado es «no registrado» y no se registró nada.
    func testOffByDefaultAndNothingRegisteredUntilToggled() {
        let svc = FakeLoginItem(); let m = LaunchAtLoginModel(service: svc)
        XCTAssertFalse(m.isOn); XCTAssertEqual(m.status, .notRegistered); XCTAssertEqual(svc.registers, 0)
        let (a, _) = SettingsAccess.inMemory()
        let prefs = PreferencesModel(settings: a, paths: AppPaths(root: URL(fileURLWithPath: "/tmp/x")), loginItem: svc)
        XCTAssertFalse(prefs.launchAtLogin.isOn); XCTAssertEqual(svc.registers, 0)
    }

    func testTurningOnLeavesItEnabledAndOffLeavesItNotRegistered() {
        let svc = FakeLoginItem(); let m = LaunchAtLoginModel(service: svc)
        m.setOn(true); XCTAssertEqual(svc.status, .enabled); XCTAssertTrue(m.isOn); XCTAssertFalse(m.needsApproval)
        m.setOn(false); XCTAssertEqual(svc.status, .notRegistered); XCTAssertFalse(m.isOn); XCTAssertEqual(svc.unregisters, 1)
        m.setOn(false); XCTAssertEqual(svc.unregisters, 1, "apagar lo que ya está apagado no llama a nadie")
    }

    func testBlockedByMacOSSaysSoAndLeadsToThePanel() {
        let svc = FakeLoginItem(); svc.registerResult = .requiresApproval
        let m = LaunchAtLoginModel(service: svc)
        m.setOn(true)
        XCTAssertTrue(m.needsApproval); XCTAssertTrue(m.isOn)
        XCTAssertTrue(LaunchAtLoginModel.approvalText.contains("Ajustes del Sistema"))
        m.openSystemSettings(); XCTAssertEqual(svc.opened, 1)
    }

    func testFailureIsReportedAndStateStaysHonest() {
        let svc = FakeLoginItem(); svc.failRegister = true
        let m = LaunchAtLoginModel(service: svc)
        m.setOn(true)
        XCTAssertNotNil(m.errorText); XCTAssertFalse(m.isOn)
    }
}

final class FakePlayer: SoundPlaying {
    private(set) var played: [SoundCue] = []
    func play(_ cue: SoundCue) { played.append(cue) }
}

final class SoundsTests: XCTestCase {
    private func dictation(_ c: SoundCenter, handsFree: Bool) {
        c.handle(.listening(handsFree: false))
        if handsFree { c.handle(.listening(handsFree: true)) }
        c.handle(.processing); c.handle(.pasted)
    }

    /// 5.6 control +: encendido suenan los cuatro eventos en 20 de 20. Apagado: 0 en 20.
    func testFourEventsInTwentyOfTwentyAndZeroWhenOff() {
        let p = FakePlayer(); var on = true
        let c = SoundCenter(player: p, isEnabled: { on })
        for _ in 0..<20 { dictation(c, handsFree: true) }
        for cue in SoundCue.allCases { XCTAssertEqual(p.played.filter { $0 == cue }.count, 20, "\(cue)") }
        XCTAssertEqual(p.played.count, 80)
        on = false
        let q = FakePlayer(); let off = SoundCenter(player: q, isEnabled: { on })
        for _ in 0..<20 { dictation(off, handsFree: true) }
        XCTAssertEqual(q.played.count, 0)
        XCTAssertFalse(Settings().sounds.enabled, "apagados de fábrica")
    }

    /// Para comparar los sonidos con los de otra app (solo lectura): con `SW_VOLCAR_SONIDOS=<carpeta>` escribe los cuatro WAV ahí.
    func testDumpSoundsWhenAsked() throws {
        guard let dir = ProcessInfo.processInfo.environment["SW_VOLCAR_SONIDOS"] else { throw XCTSkip("solo con SW_VOLCAR_SONIDOS") }
        for cue in SoundCue.allCases { try SoundSynth.wavData(cue).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(cue.rawValue).wav")) }
    }

    func testOtherStatesMakeNoSound() {
        let p = FakePlayer(); let c = SoundCenter(player: p, isEnabled: { true })
        for s in [DictationState.idle, .noSpeech, .secureInput, .clipboardChanged, .error("x")] { c.handle(s) }
        XCTAssertEqual(p.played, [])
    }

    func testSoundsAreOursShortAndSoftAndDifferent() throws {
        var hashes = Set<Data>()
        for cue in SoundCue.allCases {
            let s = SoundSynth.samples(cue)
            XCTAssertFalse(s.isEmpty)
            XCTAssertLessThanOrEqual(cue.durationMs, 130, "\(cue) es corto")
            XCTAssertLessThanOrEqual(s.map { abs($0) }.max() ?? 1, 0.25, "\(cue) es discreto")
            XCTAssertGreaterThan(s.map { abs($0) }.max() ?? 0, 0.05, "\(cue) se oye")
            XCTAssertEqual(s.count, SoundSynth.sampleRate * cue.durationMs / 1000)
            let wav = SoundSynth.wavData(cue)
            XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF"); XCTAssertEqual(wav.count, 44 + s.count * 2)
            hashes.insert(wav)
        }
        XCTAssertEqual(hashes.count, 4, "los cuatro son distintos")
        XCTAssertEqual(SoundSynth.wavData(.start), SoundSynth.wavData(.start), "generados, no al azar")
    }
}

/// Observador que apunta cuándo llega cada estado.
private final class StampObserver: DictationObserver {
    private let lock = NSLock()
    private(set) var listeningAt: Date?
    func dictation(_ state: DictationState) { if case .listening(false) = state { lock.lock(); listeningAt = Date(); lock.unlock() } }
}

private final class StampSource: AudioSource {
    let sampleRate: Double = 16_000
    private let inner = FakeAudioSource()
    private(set) var startedAt: Date?
    func start() throws { startedAt = Date(); try inner.start() }
    func stop() { inner.stop() }
    func nextChunk() -> [Float]? { inner.nextChunk() }
}

final class DictationExtrasTests: XCTestCase {
    private func rig(_ cfg: DictationController.Config, transcriber: FakeTranscriber = FakeTranscriber(), source: @escaping () -> AudioSource) throws -> (DictationController, AppPaths, HistoryStore) {
        let dir = try makeTempDir("extras"); let paths = AppPaths(root: dir); try paths.ensureDirectories()
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let h = try HistoryStore(url: paths.history, reserveBytes: testReserveBytes)
        return (DictationController(paths: paths, history: h, transcriber: transcriber, sink: FakeSink(), makeSource: { source() }, config: cfg), paths, h)
    }

    /// 5.6: el micrófono se abre DESPUÉS del sonido de inicio, así que no se cuela en la grabación. Control −: con los sonidos apagados no hay espera.
    func testMicOpensAfterTheStartCueOnlyWhenSoundsAreOn() throws {
        for (cueMs, expectWait) in [(SoundCue.start.durationMs, true), (0, false)] {
            var cfg = DictationController.Config(); cfg.startCueMs = cueMs
            let src = StampSource(); let obs = StampObserver()
            let (c, _, _) = try rig(cfg) { src }
            c.observer = obs
            c.perform(.startCapture, at: 0)
            let gap = try XCTUnwrap(src.startedAt).timeIntervalSince(try XCTUnwrap(obs.listeningAt)) * 1000
            if expectWait { XCTAssertGreaterThanOrEqual(gap, Double(cueMs) - 1, "el micrófono espera a que acabe el sonido") }
            else { XCTAssertLessThan(gap, Double(SoundCue.start.durationMs) / 2, "sin sonidos no se espera") }
            c.perform(.cancel, at: 1)
        }
    }

    func testSettingsApplierPassesCueAndKeepAudio() throws {
        var cfg = DictationController.Config(); cfg.startCueMs = 0
        let src = StampSource(); let obs = StampObserver()
        let (c, _, _) = try rig(cfg) { src }
        c.observer = obs
        var s = Settings(); s.sounds.enabled = true
        SettingsApplier.apply(s, to: c, cleaner: nil, cleanerAvailable: false)
        c.perform(.startCapture, at: 0)
        let gap = try XCTUnwrap(src.startedAt).timeIntervalSince(try XCTUnwrap(obs.listeningAt)) * 1000
        XCTAssertGreaterThanOrEqual(gap, Double(SoundCue.start.durationMs) - 1)
        c.perform(.cancel, at: 1)
    }

    /// 4.6 «Nunca»: el dictado se pega y queda su texto, pero ni el archivo ni la ruta de audio. Control +: con «Siempre» sí quedan.
    func testNeverKeepsTextButNoAudioAndForeverKeepsBoth() throws {
        for keep in [false, true] {
            var cfg = DictationController.Config(); cfg.keepAudio = keep
            let (c, paths, h) = try rig(cfg) { FakeAudioSource() }
            c.perform(.startCapture, at: 0); c.perform(.stopAndTranscribe, at: 1); XCTAssertTrue(c.waitIdle(timeout: 10))
            let rows = try h.audioRows(createdBefore: Date().addingTimeInterval(3600))
            XCTAssertEqual(try h.count(), 1)
            let dirs = (try? FileManager.default.contentsOfDirectory(atPath: paths.recordings.path)) ?? []
            XCTAssertEqual(dirs.count, keep ? 1 : 0); XCTAssertEqual(rows.count, keep ? 1 : 0)
            XCTAssertEqual(try h.search("hola").count, 1, "el texto siempre queda")
        }
    }

    func testNeverStillKeepsTheAudioOfADictationTheEngineFailed() throws {
        var cfg = DictationController.Config(); cfg.keepAudio = false
        let t = FakeTranscriber(); t.shouldFail = true
        let (c, paths, h) = try rig(cfg, transcriber: t) { FakeAudioSource() }
        c.perform(.startCapture, at: 0); c.perform(.stopAndTranscribe, at: 1); XCTAssertTrue(c.waitIdle(timeout: 10))
        XCTAssertEqual(((try? FileManager.default.contentsOfDirectory(atPath: paths.recordings.path)) ?? []).count, 1, "es lo único que queda de lo que dijiste")
        XCTAssertEqual(try h.count(), 1)
    }
}
