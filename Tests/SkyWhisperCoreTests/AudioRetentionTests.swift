import XCTest
@testable import SkyWhisperCore

/// 4.6: la retención del audio. Datos inventados, en carpetas temporales propias.
final class AudioRetentionTests: XCTestCase {
    private var root: URL!
    private var outside: URL!
    private var paths: AppPaths!
    private var history: HistoryStore!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        root = try makeTempDir("ret"); outside = try makeTempDir("ret-fuera")
        paths = AppPaths(root: root); try paths.ensureDirectories()
        history = try HistoryStore(url: paths.history, reserveBytes: testReserveBytes)
    }
    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: outside)
    }

    /// Una fila con su audio en `recordings/<id>/output.wav`, de hace `age` segundos.
    @discardableResult
    private func addDictation(_ id: String, age: TimeInterval, text: String = "texto inventado", wav: Bool = true) throws -> URL {
        let dir = paths.recordings.appendingPathComponent(id, isDirectory: true)
        let file = dir.appendingPathComponent("output.wav")
        if wav { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); try writeTestWAV(file, seconds: 0.1) }
        try history.insert(RecordingRow(id: id, createdAt: now.addingTimeInterval(-age), durationMs: 100, modelName: "inventado", language: "es",
                                        rawResult: text, audioPath: "recordings/\(id)/output.wav"))
        return file
    }

    private func service() -> AudioRetentionService { AudioRetentionService(paths: paths, history: history) }

    /// 100 audios de 0 a 99 días (más una hora). Con 30 días tocan los de 30 a 99: 70. La segunda pasada borra 0.
    func testHundredAudiosDeleteExactlyTheOldOnesTwiceInARow() throws {
        var files: [Int: URL] = [:]
        for k in 0..<100 { files[k] = try addDictation("a\(k)", age: Double(k) * 86_400 + 3_600) }
        let plan = try service().plan(.days30, now: now)
        XCTAssertEqual(plan.audios, 70)
        XCTAssertGreaterThan(plan.bytes, 0)
        let first = try service().apply(.days30, now: now)
        XCTAssertEqual(first.deleted, 70); XCTAssertEqual(first.refused, 0); XCTAssertEqual(first.bytes, plan.bytes, "el aviso dijo los mismos MB que se borraron")
        for k in 0..<100 {
            XCTAssertEqual(FileManager.default.fileExists(atPath: files[k]!.path), k < 30, "audio de \(k) días")
            XCTAssertEqual(FileManager.default.fileExists(atPath: files[k]!.deletingLastPathComponent().path), k < 30, "su carpeta vacía también se va")
        }
        let second = try service().apply(.days30, now: now)
        XCTAssertEqual(second.deleted, 0); XCTAssertEqual(second.refused, 0)
        XCTAssertEqual(try service().plan(.days30, now: now).audios, 0)
    }

    func testTextSurvivesAndIsStillSearchable() throws {
        for k in 0..<10 { try addDictation("t\(k)", age: Double(k + 25) * 86_400, text: "presupuesto canario \(k)") }
        _ = try service().apply(.days30, now: now)
        XCTAssertEqual(try history.count(), 10, "ninguna fila se borra")
        XCTAssertEqual(try history.search("canario").count, 10, "el texto de hace 34 días (sin audio) y de hace 25 (con audio) sigue buscable")
        let old = try XCTUnwrap(try history.fetch(id: "t9"))
        XCTAssertNil(old.audioPath); XCTAssertEqual(old.rawResult, "presupuesto canario 9")
        let kept = try XCTUnwrap(try history.fetch(id: "t0"))
        XCTAssertNotNil(kept.audioPath)
    }

    func testBoundaryIsExactlyTheChosenDays() throws {
        let day = 86_400.0
        let older = try addDictation("viejo", age: 7 * day + 60), newer = try addDictation("nuevo", age: 7 * day - 60)
        _ = try service().apply(.days7, now: now)
        XCTAssertFalse(FileManager.default.fileExists(atPath: older.path)); XCTAssertTrue(FileManager.default.fileExists(atPath: newer.path))
    }

    func testForeverNeverDeletesAndNeverDeletesEverythingOlderThanNow() throws {
        let f = try addDictation("x", age: 500 * 86_400)
        XCTAssertEqual(try service().apply(.forever, now: now).deleted, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.path))
        let recent = try addDictation("reciente", age: 60)
        XCTAssertEqual(try service().apply(.never, now: now).deleted, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: recent.path))
    }

    func testDefaultIsForever() {
        XCTAssertEqual(Settings().audioRetention, .forever)
        XCTAssertTrue(AudioRetention.forever.keepsNewAudio)
        XCTAssertFalse(AudioRetention.never.keepsNewAudio)
    }

    /// Control −: un enlace simbólico que apunta fuera no se sigue (ni el archivo ni la carpeta). Sin la comprobación, esta prueba falla.
    func testSymlinksPointingOutsideDeleteNothingOutside() throws {
        let secret1 = outside.appendingPathComponent("importante-1.wav"); try writeTestWAV(secret1, seconds: 0.1)
        let fm = FileManager.default
        // 1) el archivo es un enlace a un archivo de fuera
        let d1 = paths.recordings.appendingPathComponent("enlace-archivo", isDirectory: true)
        try fm.createDirectory(at: d1, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: d1.appendingPathComponent("output.wav"), withDestinationURL: secret1)
        try history.insert(RecordingRow(id: "enlace-archivo", createdAt: now.addingTimeInterval(-90 * 86_400), durationMs: 1, modelName: "m", rawResult: "uno", audioPath: "recordings/enlace-archivo/output.wav"))
        // 2) la carpeta es un enlace a una carpeta de fuera
        let outDir = outside.appendingPathComponent("carpeta", isDirectory: true); try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        let secret2 = outDir.appendingPathComponent("output.wav"); try writeTestWAV(secret2, seconds: 0.1)
        try fm.createSymbolicLink(at: paths.recordings.appendingPathComponent("enlace-carpeta"), withDestinationURL: outDir)
        try history.insert(RecordingRow(id: "enlace-carpeta", createdAt: now.addingTimeInterval(-90 * 86_400), durationMs: 1, modelName: "m", rawResult: "dos", audioPath: "recordings/enlace-carpeta/output.wav"))
        // 3) una ruta que se sale con «..»
        let secret3 = outside.appendingPathComponent("importante-3.wav"); try writeTestWAV(secret3, seconds: 0.1)
        try history.insert(RecordingRow(id: "punto-punto", createdAt: now.addingTimeInterval(-90 * 86_400), durationMs: 1, modelName: "m", rawResult: "tres",
                                        audioPath: "recordings/../../\(outside.lastPathComponent)/importante-3.wav"))
        let plan = try service().plan(.days30, now: now)
        XCTAssertEqual(plan.audios, 0, "el aviso no cuenta lo de fuera")
        let out = try service().apply(.days30, now: now)
        XCTAssertEqual(out.deleted, 0); XCTAssertEqual(out.refused, 3)
        for f in [secret1, secret2, secret3] { XCTAssertTrue(fm.fileExists(atPath: f.path), "\(f.lastPathComponent) sigue ahí") }
        XCTAssertNotNil(try history.fetch(id: "enlace-archivo")?.audioPath, "lo rechazado conserva su ruta")
    }

    func testRowWithoutTextKeepsItsAudio() throws {
        let f = try addDictation("fallido", age: 90 * 86_400, text: "")
        _ = try service().apply(.days7, now: now)
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.path), "el audio de un dictado que falló es lo único que queda")
    }

    func testMissingFileClearsItsPathWithoutCounting() throws {
        try addDictation("sin-archivo", age: 90 * 86_400, wav: false)
        XCTAssertEqual(try service().plan(.days30, now: now).audios, 0)
        let out = try service().apply(.days30, now: now)
        XCTAssertEqual(out.deleted, 0)
        XCTAssertNil(try history.fetch(id: "sin-archivo")?.audioPath)
    }

    func testUsageCountsRealAudiosAndIgnoresLinks() throws {
        try addDictation("u1", age: 10); try addDictation("u2", age: 10)
        let secret = outside.appendingPathComponent("grande.wav"); try writeTestWAV(secret, seconds: 5)
        try FileManager.default.createSymbolicLink(at: paths.recordings.appendingPathComponent("l.wav"), withDestinationURL: secret)
        let u = service().usage()
        XCTAssertEqual(u.audios, 2)
        let one = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: paths.recordings.appendingPathComponent("u1/output.wav").path)[.size] as? Int)
        XCTAssertEqual(u.bytes, Int64(one * 2))
    }

    // MARK: ajustes

    func testSettingsRoundTripAndUnknownKeysSurvive() throws {
        let url = root.appendingPathComponent("settings.json")
        try #"{"version":1,"futuro":{"x":1},"audio":{"retention":"days30","otra":true},"sounds":{"enabled":true}}"#.write(to: url, atomically: true, encoding: .utf8)
        let c = SettingsController(url: url)
        XCTAssertEqual(c.settings.audioRetention, .days30); XCTAssertTrue(c.settings.sounds.enabled)
        try c.update { $0.audioRetention = .days7 }
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        XCTAssertNotNil(raw["futuro"]); XCTAssertEqual((raw["audio"] as! [String: Any])["retention"] as? String, "days7")
        XCTAssertEqual((raw["audio"] as! [String: Any])["otra"] as? Bool, true)
    }

    func testUnknownRetentionValueFallsBackToForeverNeverToDeleting() {
        let l = SettingsStore.parse(Data(#"{"audio":{"retention":"14"}}"#.utf8))
        XCTAssertEqual(l.settings.audioRetention, .forever)
        XCTAssertTrue(l.issues.contains(.invalidField("audio.retention")))
        XCTAssertEqual(SettingsStore.parse(Data("{}".utf8)).settings.audioRetention, .forever)
        XCTAssertFalse(SettingsStore.parse(Data("{}".utf8)).settings.sounds.enabled)
    }

    /// S1 B-3: el valor de fábrica nuevo (30 días) solo vale para quien instala de cero; un archivo que ya existe conserva lo suyo.
    func testFactoryRetentionIsThirtyDaysOnlyWhenThereIsNoSettingsFile() throws {
        let url = root.appendingPathComponent("settings.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(SettingsStore.load(from: url).settings.audioRetention, .days30, "1: sin settings.json")
        XCTAssertEqual(SettingsController(url: url).settings.audioRetention, .days30)
        try #"{"version":1,"audio":{"retention":"forever"}}"#.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(SettingsStore.load(from: url).settings.audioRetention, .forever, "2: con retention forever")
        XCTAssertEqual(SettingsController(url: url).settings.audioRetention, .forever)
        try #"{"version":1,"audio":{"otra":true}}"#.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(SettingsStore.load(from: url).settings.audioRetention, .forever, "3a: con audio pero sin retention")
        try #"{"version":1,"sounds":{"enabled":true}}"#.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(SettingsStore.load(from: url).settings.audioRetention, .forever, "3b: sin la clave audio")
        XCTAssertEqual(SettingsController(url: url).settings.audioRetention, .forever)
    }

    /// Una instalación nueva que cambia otro ajuste escribe su `settings.json` y a partir de ahí el valor ya es suyo (sigue en 30 días).
    func testFreshInstallKeepsThirtyDaysAfterItsFirstWrite() throws {
        let url = root.appendingPathComponent("settings.json")
        let c = SettingsController(url: url)
        try c.update { $0.sounds.enabled = true }
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        XCTAssertEqual((raw["audio"] as! [String: Any])["retention"] as? String, "days30")
        XCTAssertEqual(SettingsController(url: url).settings.audioRetention, .days30)
    }

    // MARK: el modelo: aviso y confirmación

    private func model(retention: AudioRetention = .forever, onSweep: (() -> Void)? = nil) -> (AudioStorageModel, SettingsAccess.Box) {
        var s = Settings(); s.audioRetention = retention
        let (a, box) = SettingsAccess.inMemory(s)
        return (AudioStorageModel(settings: a, service: service(), dispatch: .immediate, now: { [now] in now }), box)
    }

    func testChoosingAShorterTermAsksFirstWithCountAndSizeAndDeletesOnlyAfterYes() throws {
        for k in 0..<10 { try addDictation("m\(k)", age: Double(k) * 86_400 * 10 + 3_600) }       // 0,10,…,90 días → con 30: tocan 30…90 = 7
        let (m, box) = model()
        m.choose(.days30)
        let p = try XCTUnwrap(m.pending)
        XCTAssertEqual(p.audios, 7); XCTAssertGreaterThan(p.bytes, 0)
        XCTAssertEqual(box.settings.audioRetention, .forever, "hasta el sí no cambia nada")
        XCTAssertEqual(service().usage().audios, 10)
        let text = m.confirmationText(p)
        XCTAssertTrue(text.contains("7 audios") && text.contains("MB") && text.contains("El texto de tus dictados se queda"), text)
        m.cancel()
        XCTAssertNil(m.pending); XCTAssertEqual(service().usage().audios, 10); XCTAssertEqual(m.retention, .forever)
        m.choose(.days30); m.confirm()
        XCTAssertEqual(box.settings.audioRetention, .days30); XCTAssertEqual(m.retention, .days30)
        XCTAssertEqual(service().usage().audios, 3)
        XCTAssertEqual(try history.count(), 10)
    }

    func testChoosingWithNothingToDeleteJustSavesAndForeverNeverAsks() throws {
        try addDictation("n1", age: 3_600)
        let (m, box) = model()
        m.choose(.days90)
        XCTAssertNil(m.pending); XCTAssertEqual(box.settings.audioRetention, .days90)
        m.choose(.forever)
        XCTAssertNil(m.pending); XCTAssertEqual(box.settings.audioRetention, .forever)
        XCTAssertEqual(service().usage().audios, 1)
    }
}
