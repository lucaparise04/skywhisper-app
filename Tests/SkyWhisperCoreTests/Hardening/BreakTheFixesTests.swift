import XCTest
@testable import SkyWhisperCore

/// Intentar romper los arreglos. Cada prueba afirma lo correcto; una roja es un hallazgo.
final class BreakTheFixesTests: XCTestCase {
    private func file() throws -> URL { try makeTempDir("tmp").appendingPathComponent("settings.json") }

    // MARK: B1
    func test_01_AllF3Fields_RealController_WithInterveningChanges() throws {
        let url = try file(); let a = SettingsController(url: url)
        try a.update { $0.privateMode = true; $0.readAppContext = false; $0.categoryPrompts = ["email": "Saluda.", "code": "Tal cual."]; $0.categoryEndings = ["email": "none", "code": "always"] }
        try a.update { $0.sounds.enabled = true }
        try a.update { $0.hotkey = HotkeySetting(keyCode: 54, deviceMask: 16) }
        try a.update { $0.replacements.append(Replacement(original: "a", with: "b")) }
        try a.update { $0.voiceShortcuts = [VoiceShortcut(id: "x", trigger: "mi firma", expansion: "L")] }
        try a.update { $0.language = "it" }
        let b = SettingsController(url: url).settings
        XCTAssertTrue(b.privateMode); XCTAssertFalse(b.readAppContext)
        XCTAssertEqual(b.categoryPrompts, ["email": "Saluda.", "code": "Tal cual."]); XCTAssertEqual(b.categoryEndings, ["email": "none", "code": "always"])
        XCTAssertTrue(b.sounds.enabled); XCTAssertEqual(b.language, "it"); XCTAssertEqual(b.voiceShortcuts.count, 1)
    }
    /// Una copia vieja en memoria (otro proceso, otra ventana) cambia otro ajuste: no puede apagar lo que otra puso.
    func test_02_StaleSecondController_DoesNotRevertPrivacy() throws {
        let url = try file(); let stale = SettingsController(url: url); let a = SettingsController(url: url)
        try a.update { $0.privateMode = true; $0.categoryPrompts = ["email": "X"] }
        try stale.update { $0.sounds.enabled = true }
        XCTAssertTrue(stale.settings.privateMode, "en memoria de la copia vieja")
        let f = SettingsController(url: url).settings
        XCTAssertTrue(f.privateMode); XCTAssertEqual(f.categoryPrompts, ["email": "X"]); XCTAssertTrue(f.sounds.enabled)
        let r = SettingsController(url: url); try a.update { $0.privateMode = false }; r.reload(); XCTAssertFalse(r.settings.privateMode, "reload() lee lo escrito")
    }
    func test_03_ThroughTheScreenModels() throws {
        let url = try file(); let c = SettingsController(url: url); let acc = SettingsAccess(controller: c)
        let p = PrivacyModel(settings: acc); p.setPrivateMode(true); p.setReadContext(false)
        _ = DictionaryModel(settings: acc).addWord("Quintarolo")
        PreferencesModel(settings: acc, paths: AppPaths(root: url.deletingLastPathComponent())).choose(.rightOption)
        let s = SettingsController(url: url).settings
        XCTAssertTrue(s.privateMode); XCTAssertFalse(s.readAppContext); XCTAssertTrue(s.vocabulary.contains("Quintarolo"))
        // y desmarcar de verdad se guarda (no se queda en true)
        p.setPrivateMode(false); XCTAssertFalse(SettingsController(url: url).settings.privateMode)
    }
    /// Una clave desconocida dentro de `privacy` o `style` (de otra versión) sobrevive.
    func test_04_UnknownKeysInsidePrivacyAndStyleSurvive() throws {
        let url = try file()
        try Data(#"{"version":1,"privacy":{"noSave":true,"readContext":true,"rara":7},"style":{"fixNames":true,"keepLast":true,"categories":{"email":"A"},"endings":{"email":"none"},"otra":[1]}}"#.utf8).write(to: url)
        let c = SettingsController(url: url); try c.update { $0.sounds.enabled = true }
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual((o["privacy"] as? [String: Any])?["rara"] as? Int, 7); XCTAssertNotNil((o["style"] as? [String: Any])?["otra"])
        XCTAssertEqual(c.settings.privateMode, true)
    }
    /// Un ending desconocido en el archivo (de una versión futura) no se pierde al guardar otro ajuste.
    func test_05_UnknownEndingValueIsNotErasedByAnotherChange() throws {
        let url = try file()
        try Data(#"{"version":1,"style":{"endings":{"email":"futuro"}}}"#.utf8).write(to: url)
        let c = SettingsController(url: url); try c.update { $0.sounds.enabled = true }
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(((o["style"] as? [String: Any])?["endings"] as? [String: String])?["email"], "futuro")
    }

    // MARK: I2
    private func orphanFixture(marker: Bool, privateNow: Bool) throws -> (DictationBench, URL) {
        var cfg = DictationController.Config(); cfg.noSave = privateNow
        let b = try DictationBench(transcriber: FakeTranscriber(), config: cfg)
        let dir = b.paths.recordings.appendingPathComponent("1800000000777")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try writeTestWAV(dir.appendingPathComponent("output.wav"), seconds: 3)
        if marker { FileManager.default.createFile(atPath: dir.appendingPathComponent(".privado").path, contents: Data()) }
        return (b, dir)
    }
    func test_10_PrivateOrphan_Matrix() throws {
        for privateNow in [true, false] {
            let (b, dir) = try orphanFixture(marker: true, privateNow: privateNow); defer { b.cleanup() }
            XCTAssertEqual(b.controller.recoverOrphanAudio(dryRun: true), 0); XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path), "dryRun no borra")
            XCTAssertEqual(b.controller.recoverOrphanAudio(), 0, "privateNow=\(privateNow)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path), "audio privado sigue en disco, privateNow=\(privateNow)")
            XCTAssertEqual(try b.history.count(), 0)
        }
        // control +: sin marcador y sin modo privado sí se recupera
        let (c, d2) = try orphanFixture(marker: false, privateNow: false); defer { c.cleanup() }
        XCTAssertEqual(c.controller.recoverOrphanAudio(), 1); XCTAssertTrue(FileManager.default.fileExists(atPath: d2.path))
    }
    /// De punta a punta: un dictado privado en curso lleva marcador; si la app «muere» (otro controlador abre la misma carpeta) no queda fila ni audio.
    func test_11_LivePrivateCaptureHasMarker_AndCrashLeavesNothing() throws {
        var cfg = DictationController.Config(); cfg.noSave = true
        let b = try DictationBench(transcriber: FakeTranscriber(texts: ["x"], delays: [3]), config: cfg); defer { b.cleanup() }
        b.dictate(holdMs: 100)                                   // transcribe 3 s: el audio está en disco
        Thread.sleep(forTimeInterval: 0.5)
        let dirs = b.recordingDirs; XCTAssertEqual(dirs.count, 1, "durante la transcripción hay una carpeta")
        let marker = b.paths.recordings.appendingPathComponent(dirs[0]).appendingPathComponent(".privado")
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path), "marcador presente")
        // «la app muere»: otro arranque (modo privado apagado) mira la misma carpeta
        var off = DictationController.Config(); off.noSave = false
        let h2 = try HistoryStore(url: b.paths.history, reserveBytes: testReserveBytes)
        let c2 = DictationController(paths: b.paths, history: h2, transcriber: FakeTranscriber(), sink: FakeSink(), makeSource: { FakeAudioSource() }, config: off)
        XCTAssertEqual(c2.recoverOrphanAudio(), 0); XCTAssertEqual(try h2.count(), 0)
        XCTAssertEqual(b.recordingDirs, [], "audio privado borrado por la recuperación")
        _ = b.controller.waitIdle(timeout: 10)
    }
    /// El mismo dictado privado, normal (sin muerte): la carpeta desaparece con su marcador.
    func test_12_PrivateCompletedLeavesNoMarkerDir() throws {
        var cfg = DictationController.Config(); cfg.noSave = true
        let b = try DictationBench(transcriber: FakeTranscriber(), config: cfg); defer { b.cleanup() }
        b.dictate(); XCTAssertTrue(b.controller.waitIdle(timeout: 10)); XCTAssertEqual(b.recordingDirs, [])
    }
    /// Un dictado NO privado con el marcador no se crea (no se borra audio normal).
    func test_13_NonPrivateHasNoMarker_AndSurvivesRecovery() throws {
        let b = try DictationBench(transcriber: FakeTranscriber(texts: ["x"], delays: [2])); defer { b.cleanup() }
        b.dictate(holdMs: 100); Thread.sleep(forTimeInterval: 0.4)
        let d = b.paths.recordings.appendingPathComponent(b.recordingDirs[0])
        XCTAssertFalse(FileManager.default.fileExists(atPath: d.appendingPathComponent(".privado").path))
        _ = b.controller.waitIdle(timeout: 10)
    }

    // MARK: atajos
    private func ap(_ t: String, _ s: [(String, String)]) -> String { VoiceShortcutApplier.apply(t, shortcuts: s.enumerated().map { VoiceShortcut(id: "s\($0.offset)", trigger: $0.element.0, expansion: $0.element.1) }).text }
    func test_20_ApostropheAndHyphen_Matrix() {
        XCTAssertEqual(ap("Scrivi l'indirizzo grazie.", [("l'indirizzo", "Via Roma 1")]), "Scrivi Via Roma 1 grazie.")
        XCTAssertEqual(ap("Scrivi l’indirizzo grazie.", [("l'indirizzo", "Via Roma 1")]), "Scrivi Via Roma 1 grazie.", "’ del texto contra ' del atajo")
        XCTAssertEqual(ap("Scrivi l'indirizzo grazie.", [("l’indirizzo", "Via Roma 1")]), "Scrivi Via Roma 1 grazie.", "al revés")
        XCTAssertEqual(ap("Mi e-mail.", [("mi e-mail", "ana@example.com")]), "ana@example.com")
        XCTAssertEqual(ap("Dime tu e-mail, por favor.", [("e-mail", "ana@example.com")]), "Dime tu ana@example.com, por favor.")
        // lo que NO debe casar: guion o apóstrofo entre palabras distintas
        XCTAssertEqual(ap("Mi firma-sello es mío.", [("mi firma", "X")]), "Mi firma-sello es mío.")
        XCTAssertEqual(ap("Quiero l'indirizzo.", [("indirizzo", "X")]), "Quiero l'indirizzo.", "«indirizzo» no es una palabra suelta dentro de «l'indirizzo»")
        // un guion largo con espacios separa palabras como antes
        XCTAssertEqual(ap("Mi firma - gracias.", [("mi firma", "X")]), "X - gracias.")
        XCTAssertEqual(ap("Mi firma — gracias.", [("mi firma", "X")]), "X — gracias.")
        // apóstrofo al final o guion al principio: no se pegan
        XCTAssertEqual(ap("«Mi firma» dijo.", [("mi firma", "X")]), "«X» dijo.")
        XCTAssertEqual(ap("rock'n'roll", [("rock'n'roll", "R")]), "R", "dos apóstrofos")
    }
    func test_21_EnyeAndOpening() {
        XCTAssertEqual(ap("Mi año.", [("mi año", "X")]), "X"); XCTAssertEqual(ap("MI AÑO.", [("mi año", "X")]), "X")
        XCTAssertEqual(ap("Mi año.", [("mi ano", "X")]), "Mi año."); XCTAssertEqual(ap("Mi ano.", [("mi año", "X")]), "Mi ano.")
        XCTAssertEqual(ap("Mi an\u{0303}o.", [("mi año", "X")]), "X", "ñ descompuesta (n + tilde)")
        XCTAssertEqual(ap("Mi año.", [("mi an\u{0303}o", "X")]), "X", "atajo con ñ descompuesta")
        XCTAssertEqual(ap("Mi canción.", [("mi cancion", "X")]), "X", "los demás acentos siguen plegados")
        XCTAssertEqual(ap("¿Mi firma?", [("mi firma", "Ana")]), "Ana"); XCTAssertEqual(ap("¡Mi firma!", [("mi firma", "Ana")]), "Ana")
        XCTAssertEqual(ap("¿¡Mi firma!?", [("mi firma", "Ana")]), "Ana")
        XCTAssertEqual(ap("¿Qué? Mi firma.", [("mi firma", "Ana")]), "¿Qué? Ana.", "con más texto delante, en su sitio")
        XCTAssertEqual(ap("¿Mi firma? ¿Mi firma?", [("mi firma", "L")]), "¿L? ¿L?", "dos veces: en su sitio")
    }
    /// «año» y «ano» son atajos distintos: el Diccionario los acepta a los dos (si no, M4 queda a medias).
    func test_22_ModelAcceptsAnoAndAnioAsDifferent() throws {
        let c = SettingsController(url: try file()); let m = VoiceShortcutsModel(settings: SettingsAccess(controller: c))
        XCTAssertNil(m.add(trigger: "mi año", expansion: "A")); XCTAssertNil(m.add(trigger: "mi ano", expansion: "B"), "la validación de duplicados pliega ñ→n")
        XCTAssertEqual(m.count, 2)
    }

    // MARK: M1
    private func row(_ id: String, _ t: TimeInterval, raw: String = "", result: String = "", llm: String? = nil, edited: String? = nil, source: String = "dictation") -> RecordingRow {
        var r = RecordingRow(id: id, createdAt: Date(timeIntervalSince1970: 1_800_000_000 + t), durationMs: 1000, modelName: "m", rawResult: raw, result: result, source: source)
        r.llmResult = llm; r.editedResult = edited; return r
    }
    private func latest(_ rows: [RecordingRow]) throws -> String? {
        let h = try HistoryStore(url: try makeTempDir("k3m1").appendingPathComponent("h.sqlite"), reserveBytes: testReserveBytes); for r in rows { try h.insert(r) }
        return PasteLast.latestText(in: h)
    }
    func test_30_PasteLast_SkipsEmpties() throws {
        XCTAssertEqual(try latest([row("g", 0, result: "bueno")] + (1...30).map { row("e\($0)", Double($0)) }), "bueno", "30 vacíos (cruza páginas de 25)")
        XCTAssertEqual(try latest([row("g", 0, result: "bueno")] + (1...60).map { row("e\($0)", Double($0)) }), "bueno", "60 vacíos")
        XCTAssertEqual(try latest([row("g", 0, result: "bueno"), row("b", 1, result: "   \n "), row("c", 2, result: "", llm: "  ")]), "bueno", "solo espacios")
        XCTAssertEqual(try latest([row("g", 0, result: "viejo"), row("n", 5, result: "nuevo")]), "nuevo", "el más nuevo con texto, no el más viejo")
        XCTAssertEqual(try latest([row("g", 0, result: "crudo", edited: "editado"), row("v", 1)]), "editado")
        XCTAssertEqual(try latest([row("g", 0, result: "crudo", llm: "limpio")]), "limpio")
        XCTAssertNil(try latest([row("v", 1)]), "solo vacíos"); XCTAssertNil(try latest([]))
        XCTAssertEqual(try latest([row("g", 0, result: "bueno"), row("bench", 9, result: "de banco", source: "bench")]), "bueno", "las filas de banco no cuentan")
    }
    /// Mismo `createdAt` en muchas filas (el cursor puede saltarse o repetir): el bueno está después de 40 vacías con la misma marca.
    func test_31_PasteLast_SameTimestampTies() throws {
        XCTAssertEqual(try latest([row("g", 0, result: "bueno")] + (1...40).map { row("e\($0)", 5) }), "bueno")
        XCTAssertEqual(try latest((1...40).map { row("e\($0)", 5) } + [row("g", 5, result: "bueno")]), "bueno", "el bueno comparte la marca de los vacíos")
    }
    /// Más de 200 vacíos seguidos: el límite del escaneo. Debe decirlo («no hay nada») sin colgarse; se anota como límite.
    func test_32_PasteLast_ScanLimitIsFinite() throws {
        let t = Date(); let r = try latest([row("g", 0, result: "bueno")] + (1...260).map { row("e\($0)", Double($0)) })
        print("scan-limit: 260 vacíos → \(String(describing: r)) en \(Date().timeIntervalSince(t)) s")
    }

    // MARK: M3
    func test_40_HugeNumbers_ParseSafely() {
        for v in ["1e30", "-1e30", "1e19", "9.3e18", "2.5", "-0.5", "\"61\"", "null", "true"] {
            let d = Data(#"{"version":1,"hotkey":{"keyCode":\#(v),"deviceMask":64},"engine":{"restartMax":\#(v)},"cleanup":{"maxMs":\#(v),"ceilingMs":\#(v),"pasteReserveMs":\#(v)},"dictionary":{"vocabulary":["a"]}}"#.utf8)
            let r = SettingsStore.parse(d)
            XCTAssertEqual(r.settings.vocabulary, ["a"], "v=\(v): lo demás carga"); XCTAssertEqual(r.settings.hotkey.deviceMask, 64, "v=\(v)")
            XCTAssertFalse(r.issues.contains(.unreadable), "v=\(v)")
        }
        XCTAssertTrue(SettingsStore.parse(Data(#"{"hotkey":{"keyCode":1e30}}"#.utf8)).issues.contains(.invalidField("hotkey.keyCode")))
        XCTAssertEqual(SettingsStore.parse(Data(#"{"hotkey":{"keyCode":1e30}}"#.utf8)).settings.hotkey.keyCode, 61, "queda el de fábrica")
        XCTAssertEqual(SettingsStore.parse(Data(#"{"hotkey":{"keyCode":54}}"#.utf8)).settings.hotkey.keyCode, 54, "control +")
        XCTAssertEqual(SettingsStore.parse(Data(#"{"hotkey":{"keyCode":54.0}}"#.utf8)).settings.hotkey.keyCode, 54, "54.0 es entero")
    }
    /// Un valor que cabe en Int pero es absurdo (−9e18 y 9e18) no debe tumbar la app DESPUÉS, al calcular el plazo de la limpieza.
    func test_41_ExtremeButValidInts_DoNotTrapLater() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SW_CRASH_SETTINGS"] == "1", "mata el proceso de pruebas: solo con SW_CRASH_SETTINGS=1")
        let s = SettingsStore.parse(Data(#"{"cleanup":{"maxMs":9e18,"ceilingMs":-9e18,"pasteReserveMs":9e18}}"#.utf8)).settings
        FileHandle.standardError.write(Data("cleanup parsed: \(s.cleanup)\n".utf8))
        _ = CleanupBudget.ms(maxMs: 1500, ceilingMs: 2500, spentMs: 1500, pasteReserveMs: 150)                       // control −: valores normales
        FileHandle.standardError.write(Data("control normal ok\n".utf8))
        _ = CleanupBudget.ms(maxMs: s.cleanup.maxMs, ceilingMs: s.cleanup.ceilingMs, spentMs: 1500, pasteReserveMs: 0)   // solo techo −9e18: cabe
        FileHandle.standardError.write(Data("techo extremo solo ok\n".utf8))
        _ = CleanupBudget.ms(maxMs: s.cleanup.maxMs, ceilingMs: s.cleanup.ceilingMs, spentMs: 1500, pasteReserveMs: s.cleanup.pasteReserveMs)
    }
}
