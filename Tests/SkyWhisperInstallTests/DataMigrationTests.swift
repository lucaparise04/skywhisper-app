import XCTest
import SQLite3
@testable import SkyWhisperInstall

final class DataMigrationTests: XCTestCase {
    let MB = 1 << 20
    private func makeRoot(schema: Int = 1, rows: Int = 4) throws -> URL {
        let root = tempDir("mig")
        var st = InstallState(); st.schemaVersion = schema; st.bienvenida = .done
        st.modelos["whisper-large-v3-turbo"] = ModelRecord(revision: "a4aaeec0", estado: "listo")
        try InstallStateStore.save(st, to: root.appendingPathComponent("install.json"))
        try Data(#"{"version":1,"dictionary":{"replacements":[1,2,3]},"hotkey":{"keyCode":54}}"#.utf8).write(to: root.appendingPathComponent("settings.json"))
        var db: OpaquePointer?; sqlite3_open(root.appendingPathComponent("history.sqlite").path, &db)
        sqlite3_exec(db, "PRAGMA journal_mode=WAL; CREATE TABLE recording(id TEXT PRIMARY KEY, t TEXT);", nil, nil, nil)
        for i in 0..<rows { sqlite3_exec(db, "INSERT INTO recording VALUES('id\(i)','x')", nil, nil, nil) }
        sqlite3_close(db)
        return root
    }
    private func rows(_ root: URL, _ name: String = "history.sqlite") -> Int {
        var db: OpaquePointer?; guard sqlite3_open_v2(root.appendingPathComponent(name).path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return -1 }
        defer { sqlite3_close(db) }
        var st: OpaquePointer?; guard sqlite3_prepare_v2(db, "select count(*) from recording", -1, &st, nil) == SQLITE_OK, sqlite3_step(st) == SQLITE_ROW else { return -1 }
        defer { sqlite3_finalize(st) }
        return Int(sqlite3_column_int(st, 0))
    }
    private func read(_ root: URL, _ n: String) -> Data? { try? Data(contentsOf: root.appendingPathComponent(n)) }

    func testNoInstallJsonMeansNothingIsWrittenAtAll() throws {
        let root = tempDir("sin"); defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("settings.json"))
        XCTAssertEqual(DataMigration.run(root: root), .untracked)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["settings.json"], "la app de siempre no gana ningún archivo")
    }

    func testSameSchemaChangesNothing() throws {
        let root = try makeRoot(schema: 1); defer { try? FileManager.default.removeItem(at: root) }
        let before = ["install.json", "settings.json", "history.sqlite"].map { read(root, $0) }
        XCTAssertEqual(DataMigration.run(root: root, appSchema: 1), .upToDate)
        XCTAssertEqual(["install.json", "settings.json", "history.sqlite"].map { read(root, $0) }, before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("respaldos").path))
    }

    func testOlderSchemaMakesABackupFirstThenMigratesAndStampsTheNewVersion() throws {
        let root = try makeRoot(schema: 1); defer { try? FileManager.default.removeItem(at: root) }
        let original = read(root, "settings.json")
        let step = DataMigration.Step(from: 1) { r in   // v1 → v2: añade una clave a los ajustes
            let u = r.appendingPathComponent("settings.json")
            var o = try JSONSerialization.jsonObject(with: Data(contentsOf: u)) as! [String: Any]; o["nuevo"] = true
            try JSONSerialization.data(withJSONObject: o).write(to: u)
        }
        let out = DataMigration.run(root: root, appSchema: 2, steps: [step], now: Date(timeIntervalSince1970: 1_800_000_000))
        guard case .migrated(let f, let t, let b) = out else { return XCTFail("\(out)") }
        XCTAssertEqual([f, t], [1, 2]); XCTAssertTrue(b.hasPrefix("antes-de-v1-"))
        let backup = root.appendingPathComponent("respaldos/" + b)
        XCTAssertEqual(read(backup, "settings.json"), original, "la copia previa es el ajuste de ANTES")
        XCTAssertNotEqual(read(root, "settings.json"), original, "la migración sí cambió el actual")
        XCTAssertEqual(rows(backup), 4, "la copia previa lleva el historial entero")
        XCTAssertEqual(InstallStateStore.load(url: root.appendingPathComponent("install.json"))?.schemaVersion, 2)
        XCTAssertEqual(InstallStateStore.load(url: root.appendingPathComponent("install.json"))?.modelos["whisper-large-v3-turbo"]?.revision, "a4aaeec0", "lo demás de install.json se conserva")
        XCTAssertEqual(rows(root), 4)
    }

    func testAFailingStepPutsEverythingBackAndKeepsTheOldVersion() throws {
        let root = try makeRoot(schema: 1); defer { try? FileManager.default.removeItem(at: root) }
        let original = read(root, "settings.json"), state = read(root, "install.json")
        struct Boom: Error {}
        let step = DataMigration.Step(from: 1) { r in
            try Data("roto".utf8).write(to: r.appendingPathComponent("settings.json")); throw Boom()
        }
        guard case .failed = DataMigration.run(root: root, appSchema: 2, steps: [step]) else { return XCTFail("debía fallar") }
        XCTAssertEqual(read(root, "settings.json"), original, "los ajustes vuelven a como estaban")
        XCTAssertEqual(read(root, "install.json"), state, "la versión de los datos no cambió")
        XCTAssertEqual(rows(root), 4)
    }

    func testAMissingStepFailsInsteadOfStampingTheNewVersion() throws {
        let root = try makeRoot(schema: 1); defer { try? FileManager.default.removeItem(at: root) }
        guard case .failed = DataMigration.run(root: root, appSchema: 3, steps: [DataMigration.Step(from: 2) { _ in }]) else { return XCTFail("debía fallar") }
        XCTAssertEqual(InstallStateStore.load(url: root.appendingPathComponent("install.json"))?.schemaVersion, 1)
    }

    func testDataFromANewerVersionIsNotTouchedAndSaysSo() throws {
        let root = try makeRoot(schema: 5); defer { try? FileManager.default.removeItem(at: root) }
        let before = ["install.json", "settings.json", "history.sqlite"].map { read(root, $0) }
        XCTAssertEqual(DataMigration.run(root: root, appSchema: 2), .newerThanApp(found: 5, appSchema: 2))
        XCTAssertEqual(["install.json", "settings.json", "history.sqlite"].map { read(root, $0) }, before)
    }

    func testTheCurrentAppSchemaIsOne() { XCTAssertEqual(InstallState.currentSchema, 1); XCTAssertTrue(DataMigration.steps.isEmpty) }

    // MARK: actualizar con un modelo a medias

    /// Un `.parcial` de modelo a medias sobrevive a la actualización byte a byte y la descarga lo REANUDA (no empieza de cero).
    func testUpdateKeepsAHalfDownloadedModelAndTheDownloadResumesFromIt() throws {
        let rig = Rig(size: 8 * MB, seed: 77); defer { rig.cleanup() }
        let confirmed = 5 * MB
        try rig.layout.downloads.createDir()
        try rig.data.prefix(confirmed).write(to: rig.layout.partialURL(rig.file))
        PartialMeta(url: rig.url.absoluteString, size: rig.file.bytes, etag: "\"v1\"", confirmed: Int64(confirmed)).write(rig.layout.partialMetaURL(rig.file))
        let root = rig.dir                                        // la «carpeta de datos»: el modelo vive en root/modelo
        var st = InstallState(); st.bienvenida = .step(2); try InstallStateStore.save(st, to: root.appendingPathComponent("install.json"))
        let partialBefore = try Data(contentsOf: rig.layout.partialURL(rig.file)), metaBefore = try Data(contentsOf: rig.layout.partialMetaURL(rig.file))
        // «instalar B encima»: la app nueva abre con un esquema nuevo y migra
        let step = DataMigration.Step(from: 1) { _ in }
        guard case .migrated = DataMigration.run(root: root, appSchema: 2, steps: [step]) else { return XCTFail("debía migrar") }
        XCTAssertEqual(try Data(contentsOf: rig.layout.partialURL(rig.file)), partialBefore, "el parcial no se tocó")
        XCTAssertEqual(try Data(contentsOf: rig.layout.partialMetaURL(rig.file)), metaBefore)
        try rig.downloader().run()
        XCTAssertEqual(rig.finalData, rig.data)
        XCTAssertEqual(rig.stats.resumedAt, [Int64(confirmed)], "reanuda donde iba")
        XCTAssertEqual(rig.stats.networkBytes, Int64(8 * MB - confirmed), "baja solo lo que faltaba")
        XCTAssertEqual(rig.stats.restartsFromScratch, 0)
    }

    /// Control −: si la actualización borrara la nota del parcial, SÍ empezaría de cero (la medida distingue las dos cosas).
    func testControlWithoutTheNoteTheDownloadStartsOverFromZero() throws {
        let rig = Rig(size: 8 * MB, seed: 78); defer { rig.cleanup() }
        try rig.layout.downloads.createDir()
        try rig.data.prefix(5 * MB).write(to: rig.layout.partialURL(rig.file))        // sin .parcial.json
        try rig.downloader().run()
        XCTAssertEqual(rig.finalData, rig.data)
        XCTAssertEqual(rig.stats.networkBytes, Int64(8 * MB), "sin la nota baja TODO otra vez")
    }
}

private extension URL {
    func createDir() throws { try FileManager.default.createDirectory(at: self, withIntermediateDirectories: true) }
}
