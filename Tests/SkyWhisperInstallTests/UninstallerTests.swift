import XCTest
import SQLite3
import SkyWhisperCore
@testable import SkyWhisperInstall

/// Una «casa de prueba»: la carpeta del usuario con lo que SkyWhisper deja, más cosas AJENAS que no se pueden tocar.
final class House {
    let root: URL            // la casa (= la carpeta del usuario)
    let data: URL
    let bundleID: String
    let appURL: URL
    let trash: URL
    var skyFiles: [String] = []
    init(bundleID: String = "com.scalasai.skywhisper") throws {
        // /tmp resuelto: así los listados no dependen del enlace /tmp → /private/tmp
        root = UninstallGuard.resolved(tempDir("casa")); self.bundleID = bundleID
        data = root.appendingPathComponent("Library/Application Support/SkyWhisper")
        appURL = root.appendingPathComponent("Applications/SkyWhisper.app")
        trash = root.appendingPathComponent(".Trash")
        let fm = FileManager.default
        func put(_ rel: String, _ n: Int = 64, sky: Bool = true) throws {
            let u = root.appendingPathComponent(rel)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try testBytes(n, seed: UInt64(abs(rel.hashValue) % 1000 + 1)).write(to: u)
            if sky { skyFiles.append(rel) }
        }
        let a = "Library/Application Support/SkyWhisper/"
        for f in ["whisper-large-v3-turbo/weights.safetensors", "whisper-large-v3-turbo/config.json", "whisper-large-v3-turbo/.completo",
                  "qwen3-4b-instruct-2507-4bit/model.safetensors", "qwen3-4b-instruct-2507-4bit/tokenizer.json", "qwen3-4b-instruct-2507-4bit/.completo",
                  "qwen3-4b-instruct-2507-4bit/.descargas/x.parcial"] { try put(a + "Models/" + f, 4096) }
        for f in ["settings.json", "install.json", "medida.lock", "logs/app.log", "logs/pipeline.log", "respaldos/antes-de-v1/settings.json"] { try put(a + f) }
        try put(a + "recordings/1700000000000/output.wav", 2048); try put(a + "recordings/1700000000001/output.wav", 2048)
        // la base de verdad (con filas) para el caso «conservar»
        try fm.createDirectory(at: data, withIntermediateDirectories: true)
        skyFiles.append("Library/Application Support/SkyWhisper/history.sqlite")
        for f in ["Library/Preferences/\(bundleID).plist", "Library/Caches/\(bundleID)/Cache.db", "Library/Caches/\(bundleID)/fsCachedData/1",
                  "Library/HTTPStorages/\(bundleID)/httpstorages.sqlite", "Library/WebKit/\(bundleID)/WebsiteData/x",
                  "Library/Saved Application State/\(bundleID).savedState/windows.plist", "Library/Logs/SkyWhisper/a.log",
                  "Library/Logs/DiagnosticReports/SkyWhisper-2026-12-16-101010.ips"] { try put(f) }
        // lo ajeno: NO se toca
        for f in ["Library/Application Support/SkyWhisper-dev/history.sqlite", "Library/Preferences/com.otra.app.plist", "Library/Caches/com.otra.app/x",
                  "Library/Logs/DiagnosticReports/SkyWhisper-dev-2026-12-16-101010.ips", "Library/Logs/DiagnosticReports/Otra-2026-12-16.ips",
                  "Documents/mis-cosas.txt", "Library/Application Support/SkyWhispering/x"] { try put(f, 64, sky: false) }
        try fm.createDirectory(at: appURL.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try Data("bin".utf8).write(to: appURL.appendingPathComponent("Contents/MacOS/SkyWhisper"))
        try makeHistory()
    }
    @discardableResult
    func makeHistory(rows: Int = 5, keepOpen: Bool = false) throws -> OpaquePointer? {
        let path = data.appendingPathComponent("history.sqlite").path
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        sqlite3_exec(db, "PRAGMA journal_mode=WAL; CREATE TABLE IF NOT EXISTS recording(id TEXT PRIMARY KEY, t TEXT);", nil, nil, nil)
        for i in 0..<rows { sqlite3_exec(db, "INSERT OR IGNORE INTO recording VALUES('id\(i)','x')", nil, nil, nil) }
        if keepOpen { return db }
        sqlite3_close(db); return nil
    }
    func list() -> [String] {
        let en = FileManager.default.enumerator(atPath: root.path)
        var out: [String] = []
        while let f = en?.nextObject() as? String {
            var d: ObjCBool = false; FileManager.default.fileExists(atPath: root.appendingPathComponent(f).path, isDirectory: &d)
            if !d.boolValue { out.append(f) }
        }
        return out.sorted()
    }
    func env() -> UninstallEnvironment {
        UninstallEnvironment(home: root, dataRoot: data, bundleID: bundleID, appBundle: appURL, trashDirectory: trash, house: root, requireHouse: true)
    }
    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

final class UninstallerTests: XCTestCase {
    private func uninstaller(_ h: House, _ env: UninstallEnvironment? = nil) -> Uninstaller {
        Uninstaller(env: env ?? h.env(), loginItem: nil, clearDefaults: { _ in })
    }
    /// Lo que de SkyWhisper queda en una casa (los archivos AJENOS y la «Papelera» no cuentan).
    private func skyLeft(_ h: House) -> [String] {
        h.list().filter { f in
            if f.hasPrefix(".Trash/") || f.hasPrefix("Applications/") { return false }
            return f.contains("SkyWhisper/") || f.contains("com.scalasai.skywhisper") || f.hasPrefix("Library/Logs/SkyWhisper/")
                || f.contains("DiagnosticReports/SkyWhisper-2026-12-16-101010")
        }
    }
    private let ajenos = ["Library/Application Support/SkyWhisper-dev/history.sqlite", "Library/Preferences/com.otra.app.plist", "Library/Caches/com.otra.app/x",
                          "Library/Logs/DiagnosticReports/SkyWhisper-dev-2026-12-16-101010.ips", "Library/Logs/DiagnosticReports/Otra-2026-12-16.ips",
                          "Documents/mis-cosas.txt", "Library/Application Support/SkyWhispering/x"]

    func testControlPositiveTheHouseHasAtLeast20SkyWhisperFilesBefore() throws {
        let h = try House(); defer { h.cleanup() }
        XCTAssertGreaterThanOrEqual(skyLeft(h).count, 20, "control +: la casa de prueba trae ≥ 20 archivos de SkyWhisper antes de quitar")
    }

    func testRemoveEverythingLeavesZeroSkyWhisperFilesAndOnlyTheTrashEntry() throws {
        let h = try House(); defer { h.cleanup() }
        let before = h.list()
        let r = try uninstaller(h).run(mode: .everything(keepDictations: false))
        XCTAssertEqual(skyLeft(h), [], "0 archivos de SkyWhisper tras «Quitar todo»")
        XCTAssertTrue(r.failed.isEmpty)
        XCTAssertEqual(r.appTrashedTo, "SkyWhisper.app")
        XCTAssertTrue(FileManager.default.fileExists(atPath: h.trash.appendingPathComponent("SkyWhisper.app/Contents/MacOS/SkyWhisper").path), "la app está en la «Papelera» de la casa")
        for a in ajenos { XCTAssertTrue(h.list().contains(a), "lo ajeno no se toca: \(a)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: h.data.path), "la carpeta de datos vacía también se quita")
        XCTAssertGreaterThanOrEqual(before.count - h.list().count, 20, "se quitaron ≥ 20 archivos (más la app, que pasó a la «Papelera»)")
    }

    func testKeepDictationsLeavesExactlyHistoryAndRecordings() throws {
        let h = try House(); defer { h.cleanup() }
        let db = try h.makeHistory(rows: 7, keepOpen: true)       // la base de la app, abierta mientras se desinstala, con 2 filas nuevas que aún están en el -wal
        XCTAssertTrue(FileManager.default.fileExists(atPath: h.data.appendingPathComponent("history.sqlite-wal").path), "control: hay un -wal antes")
        try uninstaller(h).run(mode: .everything(keepDictations: true))
        sqlite3_close(db)                                           // la app sale: ya no usa la base
        let left = skyLeft(h).filter { !$0.contains("DiagnosticReports") }
        XCTAssertEqual(left, ["Library/Application Support/SkyWhisper/history.sqlite", "Library/Application Support/SkyWhisper/recordings/1700000000000/output.wav",
                              "Library/Application Support/SkyWhisper/recordings/1700000000001/output.wav"])
        // ni una fila perdida: el volcado pasó lo del -wal al archivo principal
        var d: OpaquePointer?; XCTAssertEqual(sqlite3_open_v2(h.data.appendingPathComponent("history.sqlite").path, &d, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        var st: OpaquePointer?; let prc = sqlite3_prepare_v2(d, "select count(*) from recording", -1, &st, nil); XCTAssertEqual(prc, SQLITE_OK, String(cString: sqlite3_errmsg(d))); XCTAssertEqual(sqlite3_step(st), SQLITE_ROW)
        XCTAssertEqual(sqlite3_column_int(st, 0), 7, "las 2 filas que estaban solo en el -wal no se pierden"); sqlite3_finalize(st); sqlite3_close(d)
    }

    func testModelsOnlyRemovesJustTheModelsAndNothingElseChangesByteForByte() throws {
        let h = try House(); defer { h.cleanup() }
        let before = h.list().filter { !$0.contains("/Models/") }
        let r = try uninstaller(h).run(mode: .modelsOnly)
        XCTAssertEqual(h.list().filter { !$0.contains("/Models/") }, before)
        XCTAssertFalse(h.list().contains { $0.contains("/Models/") })
        XCTAssertGreaterThanOrEqual(r.removedBytes, 7 * 4096); XCTAssertNil(r.appTrashedTo)
    }

    // MARK: se niega

    func testWithoutATestHouseTheUninstallerRefusesAndDeletesNothing() throws {
        let h = try House(); defer { h.cleanup() }
        let before = h.list()
        var env = h.env(); env.house = nil                  // control −: sin la casa de prueba declarada
        XCTAssertThrowsError(try uninstaller(h, env).run(mode: .everything(keepDictations: false))) { XCTAssertEqual($0 as? UninstallRefusal, .noTestHouse) }
        XCTAssertEqual(h.list(), before, "no se borró NADA")
    }

    func testModelsOnlyWithoutATestHouseAlsoRefusesAndKeepsTheModels() throws {
        let h = try House(); defer { h.cleanup() }
        let before = h.list()
        var env = h.env(); env.house = nil
        XCTAssertThrowsError(try uninstaller(h, env).run(mode: .modelsOnly)) { XCTAssertEqual($0 as? UninstallRefusal, .noTestHouse) }
        XCTAssertEqual(h.list(), before, "los 3,8 GB de modelos siguen ahí")
    }

    func testAResolvedFolderOutsideTheHouseIsRefusedAndNothingIsDeleted() throws {
        let h = try House(); defer { h.cleanup() }
        let decoy = try House(); defer { decoy.cleanup() }     // «la carpeta real»: otra casa que NO es la declarada
        let before = decoy.list()
        var env = decoy.env(); env.house = h.root              // la casa declarada es h, pero las rutas resueltas son las de decoy
        XCTAssertThrowsError(try Uninstaller(env: env, loginItem: nil, clearDefaults: { _ in }).run(mode: .everything(keepDictations: false))) {
            guard case .outsideTestHouse? = $0 as? UninstallRefusal else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(decoy.list(), before)
    }

    func testPrefixLookalikeFolderIsNotInsideTheHouse() throws {
        let base = UninstallGuard.resolved(tempDir("p")); defer { try? FileManager.default.removeItem(at: base) }
        let casa = base.appendingPathComponent("casa"), casa2 = base.appendingPathComponent("casa2/Library/x")
        try FileManager.default.createDirectory(at: casa2, withIntermediateDirectories: true)
        XCTAssertFalse(UninstallGuard.isInside(casa2, of: casa))
        XCTAssertThrowsError(try UninstallGuard.verify([casa2], home: base, house: casa, requireHouse: true))
    }

    func testTheHomeFolderAndItsBigFoldersAreNeverTargets() throws {
        let h = try House(); defer { h.cleanup() }
        for bad in [h.root, h.root.appendingPathComponent("Library"), h.root.appendingPathComponent("Library/Application Support"), h.root.appendingPathComponent("Documents"), URL(fileURLWithPath: "/")] {
            XCTAssertThrowsError(try UninstallGuard.verify([bad], home: h.root, house: h.root, requireHouse: true), bad.path)
        }
    }

    func testPathOutsideTheHomeIsRefusedEvenWithoutAHouse() throws {
        let h = try House(); defer { h.cleanup() }
        let other = try House(); defer { other.cleanup() }
        XCTAssertThrowsError(try UninstallGuard.verify([other.data], home: h.root, house: nil, requireHouse: false)) { XCTAssertEqual(($0 as? UninstallRefusal)?.code, "ruta_no_permitida") }
    }

    func testASymlinkInTheCachesRemovesTheLinkNotWhatItPointsTo() throws {
        let h = try House(); defer { h.cleanup() }
        let outside = UninstallGuard.resolved(tempDir("fuera")); defer { try? FileManager.default.removeItem(at: outside) }
        try Data("importante".utf8).write(to: outside.appendingPathComponent("a.txt"))
        let link = h.root.appendingPathComponent("Library/WebKit/\(h.bundleID)")
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        try uninstaller(h).run(mode: .everything(keepDictations: false))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.appendingPathComponent("a.txt").path), "lo que señala el enlace no se toca")
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path), "el enlace sí se quitó")
    }

    // MARK: la lista y los permisos

    func testPlanSizesAddUpAndKeepIsReportedApart() throws {
        let h = try House(); defer { h.cleanup() }
        let p = uninstaller(h).plan(keepDictations: true)
        XCTAssertEqual(p.item(.models)?.bytes, 7 * 4096)
        XCTAssertEqual(p.item(.dictations)?.present, false)
        XCTAssertGreaterThan(p.keptBytes, 4096)
        let all = uninstaller(h).plan(keepDictations: false)
        XCTAssertEqual(all.item(.dictations)?.present, true); XCTAssertEqual(all.keptBytes, 0)
        XCTAssertEqual(all.item(.caches)?.present, true); XCTAssertEqual(all.item(.preferences)?.present, true)
        XCTAssertNotNil(all.item(.app))
    }

    func testPermissionsAreSimulatedWithTheExactCommandAndNeverRunInTests() throws {
        let h = try House(); defer { h.cleanup() }
        let r = try uninstaller(h).run(mode: .everything(keepDictations: false), permissions: .simulate)
        XCTAssertEqual(r.permissionsCommand, "/usr/bin/tccutil reset All com.scalasai.skywhisper"); XCTAssertFalse(r.permissionsRan)
        let h2 = try House(); defer { h2.cleanup() }
        XCTAssertNil(try uninstaller(h2).run(mode: .everything(keepDictations: false), permissions: .skip).permissionsCommand)
    }

    func testTheLoginItemIsListedAndUnregisteredOnlyWhenRemovingEverything() throws {
        let h = try House(); defer { h.cleanup() }
        let login = InertLoginItem(status: .enabled)
        let u = Uninstaller(env: h.env(), loginItem: login, clearDefaults: { _ in })
        XCTAssertEqual(u.plan(keepDictations: true).item(.loginItem)?.present, true, "la lista lo enseña")
        try u.run(mode: .modelsOnly)
        XCTAssertEqual(login.status, .enabled, "«solo los modelos» no toca el arranque al encender")
        let r = try u.run(mode: .everything(keepDictations: false))
        XCTAssertEqual(login.status, .notRegistered); XCTAssertTrue(r.loginItemRemoved)
        let off = InertLoginItem(status: .notRegistered)
        XCTAssertEqual(Uninstaller(env: h.env(), loginItem: off, clearDefaults: { _ in }).plan(keepDictations: true).item(.loginItem)?.present, false, "apagado: no sale en la lista")
    }

    func testTheDevelopmentCopyNeverTouchesTheProductionFolders() throws {
        let h = try House(bundleID: "com.scalasai.skywhisper.dev"); defer { h.cleanup() }
        try uninstaller(h).run(mode: .everything(keepDictations: false))
        // con el identificador .dev solo se quitan sus cosas: la carpeta de datos de producción de esta casa no es la suya (dataRoot es explícito) y el informe de la copia dev no es el de producción
        XCTAssertTrue(h.list().contains("Library/Logs/DiagnosticReports/SkyWhisper-2026-12-16-101010.ips"), "el informe de producción no es de la copia dev")
        XCTAssertFalse(h.list().contains("Library/Logs/DiagnosticReports/SkyWhisper-dev-2026-12-16-101010.ips"), "el de la copia dev, sí (es suyo)")
    }
}
