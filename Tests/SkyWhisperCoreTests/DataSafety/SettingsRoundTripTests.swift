import XCTest
@testable import SkyWhisperCore

/// Todo campo de los ajustes sobrevive controlador → archivo → controlador,
/// y un dictado privado interrumpido se borra al abrir aunque el modo privado ya esté apagado.
final class SettingsRoundTripTests: XCTestCase {
    /// Ajustes con TODOS los campos distintos de fábrica.
    private func everything() -> Settings {
        var s = Settings()
        s.modeKey = "k"; s.modeName = "n"; s.route = "local"; s.language = "es"; s.cleanupEnabled = false; s.cleanupPrompt = "p"; s.autocapitalize = true
        s.vocabulary = ["Kiteflyo"]; s.replacements = [Replacement(id: UUID().uuidString, original: "a", with: "b")]
        s.hotkey = HotkeySetting(keyCode: 54, deviceMask: 0x10)
        s.limits.diskDropGB = 3; s.limits.diskWindowSec = 61; s.limits.minFreeGiB = 26
        s.engine.restartMax = 4; s.engine.restartWindowSec = 61; s.engine.requestTimeoutSec = 31
        s.cleanup.maxMs = 1600; s.cleanup.ceilingMs = 2600; s.cleanup.pasteReserveMs = 160; s.cleanup.onlyFor = ["es"]; s.cleanup.prefixCache = false
        s.fixNames = false; s.keepLast = false; s.nameExceptions = ["x"]; s.sounds.enabled = true; s.audioRetention = .days30
        s.learnFromCorrections = false
        s.learned = [LearnedEntry(word: "w", from: "f", addedWord: false, replacementId: "r", date: Date(timeIntervalSince1970: 1_800_000_000))]
        s.learnedBlocked = ["b"]; s.importedCleanupPrompt = "wm"
        s.voiceShortcuts = [VoiceShortcut(id: "v", trigger: "mi firma", expansion: "el usuario")]
        s.pasteLast = PasteLastSetting(enabled: false, key: ShortcutKey(keyCode: 0, mods: [.control, .option]))
        s.privateMode = true; s.readAppContext = false; s.languages = ["en", "it"]
        s.categoryPrompts = ["mail": "formal"]; s.categoryEndings = ["mail": StyleEnding.none.rawValue]
        return s
    }

    /// Todo campo se guarda por el controlador real y vuelve igual. Si alguien añade un campo a `Settings`, esta prueba avisa (cuenta los campos).
    func testEveryFieldSurvivesControllerRoundTrip() throws {
        XCTAssertEqual(Mirror(reflecting: Settings()).children.count, 30, "cambió el número de campos de Settings: añade el nuevo a `everything()`")
        let url = try makeTempDir("a3rt").appendingPathComponent("settings.json")
        let want = everything()
        XCTAssertNotEqual(want, Settings())
        try SettingsController(url: url).update { $0 = want }
        XCTAssertEqual(SettingsController(url: url).settings, want, "algún campo no se guardó por el controlador")
        // el cambio de un ajuste ajeno no apaga el modo privado
        let c = SettingsController(url: url)
        try c.update { $0.sounds.enabled = false }
        XCTAssertTrue(c.settings.privateMode); XCTAssertTrue(SettingsController(url: url).settings.privateMode)
        // y `save` y el controlador escriben lo mismo
        let url2 = try makeTempDir("a3rt2").appendingPathComponent("settings.json")
        try SettingsStore.save(want, to: url2)
        XCTAssertEqual(SettingsController(url: url2).settings, want)
    }

    /// Un número enorme o con decimales en un entero se descarta con aviso; el resto del archivo carga.
    func testHugeOrFractionalIntegersAreDroppedWithAWarning() throws {
        let json = #"{"version":1,"hotkey":{"keyCode":1e30,"deviceMask":64},"engine":{"restartMax":2.5,"requestTimeoutSec":9},"cleanup":{"maxMs":1e300}}"#
        let load = SettingsStore.parse(Data(json.utf8))
        XCTAssertEqual(load.settings.hotkey.keyCode, HotkeySetting().keyCode, "valor de fábrica")
        XCTAssertEqual(load.settings.hotkey.deviceMask, 64); XCTAssertEqual(load.settings.engine.requestTimeoutSec, 9)
        XCTAssertEqual(load.settings.engine.restartMax, EngineSetting().restartMax); XCTAssertEqual(load.settings.cleanup.maxMs, CleanupSetting().maxMs)
        XCTAssertEqual(Set(load.issues.map { "\($0)" }).count, 3, "tres avisos: \(load.issues)")
        XCTAssertTrue(SettingsStore.parse(Data(#"{"hotkey":{"keyCode":54}}"#.utf8)).issues.isEmpty, "control +: un entero normal no avisa")
    }

    /// El dictado privado deja un marcador; si la app muere y al abrir el modo privado ya está apagado, el audio se borra y no hay fila.
    func testInterruptedPrivateDictationIsDeletedEvenIfPrivateModeIsNowOff() throws {
        var priv = DictationController.Config(); priv.noSave = true
        let b = try DictationBench(transcriber: FakeTranscriber(), config: priv)
        b.controller.perform(.startCapture, at: SystemClock().now); Thread.sleep(forTimeInterval: 0.4)
        let id = try XCTUnwrap(b.recordingDirs.first)
        let dir = b.paths.recordings.appendingPathComponent(id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent(DictationController.privateMarker).path), "el dictado privado deja su marcador")
        let side = try makeTempDir("a3side"); defer { try? FileManager.default.removeItem(at: side) }
        let leftover = side.appendingPathComponent(id)
        try FileManager.default.copyItem(at: dir, to: leftover)                 // lo que queda en disco si la app se cae ahora
        b.controller.perform(.cancel, at: SystemClock().now); XCTAssertTrue(b.controller.waitIdle(timeout: 5)); b.cleanup()

        for withMarker in [true, false] {
            let c = try DictationBench(transcriber: FakeTranscriber(), config: DictationController.Config())      // modo privado YA apagado
            let target = c.paths.recordings.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: c.paths.recordings, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: leftover, to: target)
            if !withMarker { try FileManager.default.removeItem(at: target.appendingPathComponent(DictationController.privateMarker)) }
            let n = c.controller.recoverOrphanAudio()
            XCTAssertEqual(n, withMarker ? 0 : 1, withMarker ? "privado interrumpido: ni fila" : "control +: sin marcador sí se recupera")
            XCTAssertEqual(FileManager.default.fileExists(atPath: target.path), !withMarker, withMarker ? "ni audio" : "control +: el audio sigue")
            c.cleanup()
        }
    }
}
