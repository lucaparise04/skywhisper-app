import Foundation
import SQLite3
import XCTest
@testable import SkyWhisperCore
@testable import SkyWhisperInstall

/// El importador de WhisperMax, con una WhisperMax inventada (`WhisperMaxFixture`). Sin ventanas, teclas ni micrófono.
final class WhisperMaxImporterTests: XCTestCase {
    nonisolated(unsafe) static var fixture: WhisperMaxFixture!
    nonisolated(unsafe) static var base: URL!
    var wm: URL { Self.fixture.folder }
    var fx: WhisperMaxFixture { Self.fixture }

    override class func setUp() {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("wmimport-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fixture = try! WhisperMaxFixture.make(at: base.appendingPathComponent("WhisperMax", isDirectory: true))
    }
    override class func tearDown() {
        shell("chmod", "-R", "u+w", base.path)
        try? FileManager.default.removeItem(at: base)
    }

    @discardableResult static func shell(_ args: String...) -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/env"); p.arguments = args
        p.standardError = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit(); return p.terminationStatus
    }

    func newDest(_ tag: String = "dest") -> AppPaths { AppPaths(root: tempDir(tag).appendingPathComponent("SkyWhisper", isDirectory: true)) }
    /// Una instalación nueva (sin `settings.json`) arranca con 30 días de retención (S1 B-3) y el importador solo trae el audio de ese plazo:
    /// las pruebas que cuentan TODOS los audios escriben antes los ajustes con «siempre» (lo de 30 días lo cubre `testFreshInstallOnlyTakesTheLastThirtyDaysOfAudio`).
    func keepAllAudio(_ p: AppPaths) -> AppPaths {
        try? FileManager.default.createDirectory(at: p.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? #"{"version":1,"audio":{"retention":"forever"}}"#.write(to: p.settings, atomically: true, encoding: .utf8)
        return p
    }
    func freshInstallDest(_ tag: String = "nueva") -> AppPaths { AppPaths(root: tempDir(tag).appendingPathComponent("SkyWhisper", isDirectory: true)) }
    func importer(_ dest: AppPaths, origin: URL? = nil, free: Int64 = .max / 4, now: Date? = nil, hooks: WhisperMaxImporter.Hooks = .init()) -> WhisperMaxImporter {
        WhisperMaxImporter(origin: origin ?? wm, destination: dest, freeSpace: FakeFree(bytes: free), now: { now ?? Date(timeIntervalSince1970: Double(self.fx.baseMs + 1_300 * 3_600 * 1000) / 1000) }, hooks: hooks)
    }
    let all = ImportOptions(dictionary: true, cleanupPrompt: true, history: true, audios: true)

    // MARK: mirar y traer, con una WhisperMax sintética

    func testPreviewCountsAndWritesNothing() throws {
        let dest = newDest()
        let before = treeSignature(wm)
        let p = try importer(dest).inspect()
        XCTAssertEqual(p.replacements, 40); XCTAssertEqual(p.vocabulary, 50)
        XCTAssertEqual(p.historyRows, 1_200); XCTAssertEqual(p.historyNew, 1_200)
        XCTAssertEqual(p.audiosLinked, fx.expectedLinks.count)
        XCTAssertEqual(p.unfinishedDictations, 10)
        XCTAssertTrue(p.cleanupPromptOffered)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.root.path), "mirar no crea nada en el destino")
        XCTAssertEqual(treeSignature(wm), before)
    }

    func testImportEverythingCountsMatch() throws {
        let dest = keepAllAudio(newDest())
        let rep = try importer(dest).run(all)
        XCTAssertEqual(rep.history, .done); XCTAssertEqual(rep.dictionary, .done); XCTAssertEqual(rep.audios, .done)
        XCTAssertEqual(rep.historyInserted, 1_200)
        XCTAssertEqual(rep.addedReplacements, 40); XCTAssertEqual(rep.addedVocabulary, 50)
        XCTAssertEqual(rep.skippedVocabulary, 5, "las 5 repetidas (por clave) no entran dos veces")
        let load = SettingsStore.load(from: dest.settings).settings
        XCTAssertEqual(load.replacements.count, 40); XCTAssertEqual(load.vocabulary.count, 50)
        XCTAssertEqual(load.cleanupPrompt, "", "la instrucción se ofrece, no se activa")
        XCTAssertEqual(load.cleanupEnabled, Settings().cleanupEnabled, "la limpieza no se activa ni se apaga")
        XCTAssertEqual(load.importedCleanupPrompt, fx.config.cleanupPrompt)
        let s = try HistoryStore(url: dest.history, reserveBytes: 0).summary()
        XCTAssertEqual(s.rows, 1_200); XCTAssertEqual(s.ftsRows, 1_200); XCTAssertEqual(s.duplicatesById, 0); XCTAssertEqual(s.integrity, "ok")
        XCTAssertEqual(s.withAudio, fx.expectedLinks.count); XCTAssertEqual(rep.audiosCopied, fx.expectedLinks.count)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.root.appendingPathComponent("importar-tmp").path), "restos en importar-tmp: 0")
    }

    func testDurationsBecomeTheRealOnesWhereThereIsAudio() throws {
        let dest = keepAllAudio(newDest())
        let rep = try importer(dest).run(all)
        XCTAssertEqual(rep.durationsCorrected, fx.expectedLinks.count)
        XCTAssertEqual(rep.durationsKept, 1_200 - fx.expectedLinks.count)
        let rows = try HistoryStore(url: dest.history, reserveBytes: 0).allRaw()
        var checked = 0
        for r in rows {
            guard let rel = r.audioPath else { continue }
            let size = try FileManager.default.attributesOfItem(atPath: dest.root.appendingPathComponent(rel).path)[.size] as! Int
            XCTAssertLessThanOrEqual(abs(Double(r.durationMs) - Double(size - 44) / 32), 1.0); checked += 1
        }
        XCTAssertEqual(checked, fx.expectedLinks.count)
        // Una fila sin audio conserva la duración de WhisperMax (no se le resta nada inventado).
        let noAudio = rows.first { $0.audioPath == nil }!
        let i = fx.ids.firstIndex(of: noAudio.id)!
        let origin = try WhisperMaxCopy(url: try copyOrigin().appendingPathComponent("history.sqlite")).rows()
        XCTAssertEqual(noAudio.durationMs, origin.first { $0.id == fx.ids[i] }!.durationMs)
    }

    func testSearchMatchesTheOriginFTS() throws {
        let dest = newDest()
        _ = try importer(dest).run(ImportOptions(dictionary: false, cleanupPrompt: false, history: true, audios: false))
        let store = try HistoryStore(url: dest.history, reserveBytes: 0)
        let ref = try WhisperMaxCopy(url: try copyOrigin().appendingPathComponent("history.sqlite"))
        var freq: [String: Int] = [:]
        for t in fx.texts { for w in searchWords(t) { freq[w, default: 0] += 1 } }
        let ranked = freq.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
        var same = 0, discriminating = 0
        let ranks = [3, 30, 100, 250, 380]
        for r in ranks where r <= ranked.count {
            let term = ranked[r - 1]
            let mine = try store.ids(filter: HistoryFilter.all.withText(term))
            let theirs = try ref.ftsIds(match: HistoryStore.sanitizedMatch(term)!)
            if mine == theirs { same += 1 }
            if !mine.isEmpty && mine.count < 1_200 { discriminating += 1 }
        }
        XCTAssertEqual(same, 5, "5 términos por rango de frecuencia dan los mismos ids que la FTS de origen")
        XCTAssertGreaterThanOrEqual(discriminating, 3, "control: los términos separan filas (una búsqueda que devuelve todo no mide)")
    }

    func testSecondPassAddsNothingAndChangesNothing() throws {
        let dest = keepAllAudio(newDest())
        let imp = importer(dest)
        _ = try imp.run(all)
        let dumpBefore = try historyDump(dest.history), settingsBefore = sha(dest.settings)
        let audioBefore = treeSignature(dest.recordings)
        let rep = try imp.run(all)
        XCTAssertEqual(rep.historyInserted, 0); XCTAssertEqual(rep.historyAlreadyThere, 1_200)
        XCTAssertEqual(rep.addedReplacements, 0); XCTAssertEqual(rep.addedVocabulary, 0)
        XCTAssertEqual(rep.audiosCopied, 0); XCTAssertEqual(rep.audiosLinkedRows, 0); XCTAssertEqual(rep.audiosAlreadyThere, fx.expectedLinks.count)
        XCTAssertEqual(try historyDump(dest.history), dumpBefore)
        XCTAssertEqual(sha(dest.settings), settingsBefore)
        XCTAssertEqual(treeSignature(dest.recordings), audioBefore)
        XCTAssertFalse(rep.backedUp)
    }

    // MARK: un destino que ya tenía datos

    /// 20 filas (5 con el `id` de una del origen y el texto editado), 3 reemplazos (uno con la misma clave y otro valor), otra tecla y 7 días.
    func makeDestinationWithData() throws -> (dest: AppPaths, before: [RawRecording], settings: Settings) {
        let dest = newDest("conDatos")
        let store = try HistoryStore(url: dest.history, reserveBytes: 0)
        var rows: [RawRecording] = []
        for k in 0..<20 {
            let id = k < 5 ? fx.ids[k] : "dddddddd-0000-4000-8000-\(String(format: "%012x", k))"
            rows.append(RawRecording(id: id, createdAt: WhisperMaxFixture.stamp(fx.baseMs - 86_400_000 + k * 1_000), durationMs: 3_000 + k, route: "local",
                                     modelName: "propio", rawResult: "editado \(k) mio", result: "editado \(k) mio", wordCount: 3, source: "dictation"))
        }
        _ = try store.insertMigrated(rows)
        var s = Settings()
        s.hotkey = HotkeySetting(keyCode: 62, deviceMask: 0x2000)
        s.audioRetention = .days7
        s.cleanupPrompt = "la mia"
        s.replacements = [Replacement(id: "aaaaaaaa-0000-4000-8000-000000000001", original: "orig " + WhisperMaxFixture.syllableWord(5000), with: "valor propio"),
                          Replacement(id: "aaaaaaaa-0000-4000-8000-000000000002", original: "solo mio uno", with: "uno"),
                          Replacement(id: "aaaaaaaa-0000-4000-8000-000000000003", original: "solo mio dos", with: "dos")]
        try SettingsStore.saveMerging(s, to: dest.settings)
        return (dest, try store.allRaw(), s)
    }

    func testDestinationWithDataKeepsEverything() throws {
        let (dest, before, s0) = try makeDestinationWithData()
        let rep = try importer(dest).run(all)
        let store = try HistoryStore(url: dest.history, reserveBytes: 0)
        let after = try store.allRaw()
        let mine = Set(before.map(\.id))
        XCTAssertEqual(after.filter { mine.contains($0.id) }.sorted { $0.id < $1.id }, before.sorted { $0.id < $1.id }, "las 20 filas, idénticas")
        XCTAssertEqual(after.count, 20 + 1_200 - 5)
        XCTAssertEqual(rep.historyAlreadyThere, 5); XCTAssertEqual(rep.historyKeptDifferent, 5)
        XCTAssertTrue(rep.backedUp, "el destino tenía filas: hay respaldo")
        XCTAssertEqual((try FileManager.default.contentsOfDirectory(atPath: dest.root.appendingPathComponent("respaldos").path)).count, 1)
        let s = SettingsStore.load(from: dest.settings).settings
        XCTAssertEqual(s.hotkey, s0.hotkey); XCTAssertEqual(s.audioRetention, .days7); XCTAssertEqual(s.cleanupPrompt, "la mia")
        XCTAssertEqual(rep.replacementConflicts, 1)
        XCTAssertEqual(s.replacements.first { $0.id == s0.replacements[0].id }?.with, "valor propio", "el conflicto se cuenta y no se pisa")
        XCTAssertEqual(s.replacements.count, 3 + 39)
        XCTAssertEqual(s.importedCleanupPrompt, fx.config.cleanupPrompt)
        _ = rep
    }

    func testCleanupPromptIsNotOverwritten() throws {
        let dest = newDest()
        var s = Settings(); s.importedCleanupPrompt = "la que ya tenia"
        try SettingsStore.saveMerging(s, to: dest.settings)
        let rep = try importer(dest).run(all)
        XCTAssertEqual(rep.cleanupPrompt, .skipped("destination-has-one")); XCTAssertFalse(rep.cleanupPromptSaved)
        XCTAssertEqual(SettingsStore.load(from: dest.settings).settings.importedCleanupPrompt, "la que ya tenia")
    }

    // MARK: plazo de retención y disco

    func windowExpectation(now: Date, days: Int) -> (inside: Int, outside: Int) {
        let cutoff = Int(now.timeIntervalSince1970 * 1000) - days * 86_400_000
        let linked = fx.expectedLinks.keys
        return (linked.filter { fx.createdMs[$0] >= cutoff }.count, linked.filter { fx.createdMs[$0] < cutoff }.count)
    }

    /// S1 B-3 × importador: quien instala de cero (sin `settings.json`) tiene 30 días de fábrica, y el importador solo trae el audio de ese plazo
    /// (el barrido lo borraría al arrancar). Control: con los ajustes en «siempre» entran todos.
    func testFreshInstallOnlyTakesTheLastThirtyDaysOfAudio() throws {
        let now = Date(timeIntervalSince1970: Double(fx.baseMs + 1_300 * 3_600 * 1000) / 1000)
        let want = windowExpectation(now: now, days: 30)
        XCTAssertGreaterThan(want.inside, 0); XCTAssertGreaterThan(want.outside, 0)
        let fresh = freshInstallDest()
        XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.settings.path))
        let rep = try importer(fresh, now: now).run(all)
        XCTAssertEqual(rep.audiosCopied, want.inside); XCTAssertEqual(rep.audiosOutsideWindow, want.outside)
        XCTAssertEqual(SettingsStore.load(from: fresh.settings).settings.audioRetention, .days30, "lo que escribió el importador sigue en 30 días")
        let rep2 = try importer(keepAllAudio(newDest("todos")), now: now).run(all)
        XCTAssertEqual(rep2.audiosCopied, fx.expectedLinks.count)
    }

    func testRetentionWindowDecidesWhichAudiosEnter() throws {
        let now = Date(timeIntervalSince1970: Double(fx.baseMs + 1_300 * 3_600 * 1000) / 1000)
        let want = windowExpectation(now: now, days: 30)
        XCTAssertGreaterThan(want.inside, 0); XCTAssertGreaterThan(want.outside, 0, "control: el plazo corta de verdad")
        let dest = newDest("plazo")
        var s = Settings(); s.audioRetention = .days30
        try SettingsStore.saveMerging(s, to: dest.settings)
        let rep = try importer(dest, now: now).run(all)
        XCTAssertEqual(rep.audiosCopied, want.inside); XCTAssertEqual(rep.audiosOutsideWindow, want.outside)
        XCTAssertEqual(rep.historyInserted, 1_200, "el texto entra siempre")
        let full = keepAllAudio(newDest("siempre"))
        let rep2 = try importer(full, now: now).run(all)
        XCTAssertEqual(rep2.audiosCopied, fx.expectedLinks.count); XCTAssertEqual(rep2.audiosOutsideWindow, 0)
    }

    func testDiskIsMeasuredBeforeTheFirstByte() throws {
        let probe = keepAllAudio(newDest("probe"))
        let p = try importer(probe).inspect()
        let needed = p.audiosToCopyBytes
        XCTAssertGreaterThan(needed, 0)
        let short = keepAllAudio(newDest("corto"))
        let r1 = try importer(short, free: needed + DiskGuard.margin - 1).run(all)
        XCTAssertEqual(r1.audios, .rejected("disk-short")); XCTAssertEqual(r1.audiosMissingBytes, 1)
        XCTAssertEqual(r1.history, .done, "el texto entra aunque los audios no quepan")
        XCTAssertFalse(FileManager.default.fileExists(atPath: short.recordings.path), "0 archivos de audio")
        XCTAssertEqual(try HistoryStore(url: short.history, reserveBytes: 0).summary().withAudio, 0)
        let exact = keepAllAudio(newDest("justo"))
        let r2 = try importer(exact, free: needed + DiskGuard.margin).run(all)
        XCTAssertEqual(r2.audios, .done); XCTAssertEqual(r2.audiosCopied, fx.expectedLinks.count)
    }

    // MARK: todo o nada

    func testFailureDuringAudioCopyLeavesNoAudiosAndKeepsTheHistory() throws {
        let n = fx.expectedLinks.count
        for failAt in [0, n / 2, n - 1] {
            let dest = keepAllAudio(newDest("fallo\(failAt)"))
            struct Boom: Error {}
            var hooks = WhisperMaxImporter.Hooks()
            hooks.beforeAudioCopy = { i in if i == failAt { throw Boom() } }
            let rep = try importer(dest, hooks: hooks).run(all)
            XCTAssertEqual(rep.audios, .failed("audio-copy"), "fallo en el audio \(failAt)")
            XCTAssertEqual(rep.history, .done)
            let leftovers = (FileManager.default.enumerator(atPath: dest.root.appendingPathComponent("recordings").path)?.allObjects.count) ?? 0
            XCTAssertEqual(leftovers, 0, "0 audios ni carpetas creadas")
            let s = try HistoryStore(url: dest.history, reserveBytes: 0).summary()
            XCTAssertEqual(s.withAudio, 0); XCTAssertEqual(s.rows, 1_200)
        }
        // Control positivo: sin fallo, todo entra.
        let ok = keepAllAudio(newDest("sinfallo"))
        XCTAssertEqual(try importer(ok).run(all).audiosCopied, n)
    }

    // MARK: WhisperMax intacta

    func testOriginReadOnlyIsImportedAndStaysIdentical() throws {
        let copy = try copyOrigin(keep: true)
        // Control positivo de la protección: con el origen en solo lectura, crear un archivo ahí da EACCES.
        Self.shell("chmod", "-R", "a-w", copy.path)
        defer { Self.shell("chmod", "-R", "u+w", copy.path) }
        let fd = open(copy.appendingPathComponent("intruso").path, O_WRONLY | O_CREAT, 0o600)
        XCTAssertEqual(fd, -1); XCTAssertEqual(errno, EACCES)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.appendingPathComponent("intruso").path))
        let before = treeSignature(copy)
        let dest = keepAllAudio(newDest("solo-lectura"))
        let rep = try importer(dest, origin: copy).run(all)
        XCTAssertEqual(rep.historyInserted, 1_200); XCTAssertEqual(rep.audiosCopied, fx.expectedLinks.count)
        XCTAssertEqual(treeSignature(copy), before, "nombres, tamaños, modos y sha256 del origen: idénticos")
        _ = try importer(newDest("solo-lectura-mirar"), origin: copy).inspect()
        XCTAssertEqual(treeSignature(copy), before)
    }

    func testGuardRefusesTheOriginFolderInThreeWays() throws {
        let before = treeSignature(wm)
        // 1. destino igual al origen
        XCTAssertThrowsError(try importer(AppPaths(root: wm)).run(all)) { XCTAssertEqual($0 as? ImportError, .refused("destination")) }
        // 2. trabajo dentro del origen: `importar-tmp` es un enlace al origen
        let d2 = newDest("enlace-trabajo")
        try FileManager.default.createDirectory(at: d2.root, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: d2.root.appendingPathComponent("importar-tmp"), withDestinationURL: wm)
        XCTAssertThrowsError(try importer(d2).run(all)) { XCTAssertEqual($0 as? ImportError, .refused("work")) }
        // 3. enlace simbólico al origen como carpeta de destino
        let d3 = tempDir("enlace-destino").appendingPathComponent("SkyWhisper")
        try FileManager.default.createSymbolicLink(at: d3, withDestinationURL: wm)
        XCTAssertThrowsError(try importer(AppPaths(root: d3)).run(all)) { XCTAssertEqual($0 as? ImportError, .refused("destination")) }
        XCTAssertEqual(treeSignature(wm), before)
    }

    // MARK: formato desconocido

    func copyOrigin(keep: Bool = false) throws -> URL {
        let dst = tempDir("origen").appendingPathComponent("WhisperMax", isDirectory: true)
        try FileManager.default.copyItem(at: wm, to: dst)
        return dst
    }

    func smallOrigin() throws -> URL {
        var c = WhisperMaxFixture.Config(); c.rows = 40; c.audioRows = 8; c.emptyAudios = 1; c.orphanFolders = 2; c.checkpointed = true
        c.replacements = 5; c.vocabulary = 8; c.repeatedWords = 2
        let u = tempDir("chico").appendingPathComponent("WhisperMax", isDirectory: true)
        _ = try WhisperMaxFixture.make(at: u, config: c)
        return u
    }

    func testAlteredFormatsAbortWritingNothing() throws {
        let cases: [(String, (URL) throws -> Void, String)] = [
            ("version 2", { o in try self.rewriteSettings(o) { $0["version"] = 2 } }, "settings-version"),
            ("JSON truncado", { o in let u = o.appendingPathComponent("settings.json"); let d = try Data(contentsOf: u); try d.prefix(d.count / 2).write(to: u) }, "settings-unreadable"),
            ("diccionario como lista", { o in try self.rewriteSettings(o) { $0["dictionary"] = ["a", "b"] } }, "settings-dictionary"),
            ("recording sin rawResult", { o in sqlExec(o.appendingPathComponent("history.sqlite"), "ALTER TABLE recording DROP COLUMN rawResult") }, "db-columns"),
            ("migración v2", { o in sqlExec(o.appendingPathComponent("history.sqlite"), "INSERT INTO grdb_migrations VALUES('v2_extra')") }, "db-migrations"),
            ("integrity_check distinto de ok", { o in try self.corruptIndex(o.appendingPathComponent("history.sqlite")) }, "db-"),
        ]
        // Control positivo: el origen pequeño sin alterar se importa.
        let good = try smallOrigin()
        let goodDest = try makeDestinationWithData().dest
        XCTAssertEqual(try importer(goodDest, origin: good).run(all).history, .done)
        var aborted = 0
        for (name, alter, reason) in cases {
            let origin = try smallOrigin()
            try alter(origin)
            let (dest, _, _) = try makeDestinationWithData()
            let destBefore = treeSignature(dest.root), originBefore = treeSignature(origin)
            XCTAssertThrowsError(try importer(dest, origin: origin).run(all), name) { e in
                guard case .unknownFormat(let r, _)? = e as? ImportError else { return XCTFail("\(name): \(e)") }
                print("FORMATO \(name) → \(r)")
                XCTAssertTrue(r.hasPrefix(reason), "\(name): \(r)")
                aborted += 1
            }
            XCTAssertEqual(treeSignature(dest.root), destBefore, "\(name): el destino no cambió ni un byte")
            XCTAssertEqual(treeSignature(origin), originBefore)
        }
        XCTAssertEqual(aborted, 6)
    }

    func rewriteSettings(_ origin: URL, _ edit: (inout [String: Any]) -> Void) throws {
        let u = origin.appendingPathComponent("settings.json")
        var d = try JSONSerialization.jsonObject(with: Data(contentsOf: u)) as! [String: Any]
        edit(&d)
        try JSONSerialization.data(withJSONObject: d).write(to: u)
    }

    /// Estropea una página del índice de `createdAt`: la base abre, pero `integrity_check` ya no dice `ok`.
    func corruptIndex(_ db: URL) throws {
        var h: OpaquePointer?; sqlite3_open(db.path, &h)
        var st: OpaquePointer?; sqlite3_prepare_v2(h, "SELECT rootpage FROM sqlite_master WHERE name='recording_on_createdAt'", -1, &st, nil)
        sqlite3_step(st); let page = Int(sqlite3_column_int(st, 0)); sqlite3_finalize(st)
        var ps: Int32 = 4096
        sqlite3_prepare_v2(h, "PRAGMA page_size", -1, &st, nil); if sqlite3_step(st) == SQLITE_ROW { ps = sqlite3_column_int(st, 0) }; sqlite3_finalize(st)
        sqlite3_close(h)
        let fh = try FileHandle(forUpdating: db)
        try fh.seek(toOffset: UInt64((page - 1) * Int(ps) + Int(ps) - 300))
        try fh.write(contentsOf: Data(repeating: 0x5A, count: 120))
        try fh.close()
    }

    func testOriginThatKeepsChangingIsRefusedAndOneThatSettlesIsAccepted() throws {
        let origin = try copyOrigin()
        let wal = origin.appendingPathComponent("history.sqlite-wal")
        var tick = 0
        func touch() { tick += 1; var t = [timeval(tv_sec: 1_900_000_000 + tick, tv_usec: 0), timeval(tv_sec: 1_900_000_000 + tick, tv_usec: 0)]; utimes(wal.path, &t) }
        var hooks = WhisperMaxImporter.Hooks(); hooks.afterStableCopy = { _ in touch() }
        let dest = newDest("inestable")
        XCTAssertThrowsError(try importer(dest, origin: origin, hooks: hooks).run(all)) { XCTAssertEqual($0 as? ImportError, .unstable) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.root.path), "0 escrituras en el destino")
        var once = WhisperMaxImporter.Hooks(); once.afterStableCopy = { n in if n == 1 { touch() } }
        let ok = try importer(newDest("settle"), origin: origin, hooks: once).run(ImportOptions(audios: false))
        XCTAssertEqual(ok.stableCopyAttempts, 2); XCTAssertEqual(ok.historyInserted, 1_200)
    }

    // MARK: privacidad

    func testNoDictatedWordLeavesTheDatabaseOrTheSettings() throws {
        let canary = "bumblefoxx"
        var c = WhisperMaxFixture.Config(); c.rows = 200; c.audioRows = 40; c.emptyAudios = 1; c.orphanFolders = 2; c.canary = canary
        c.replacements = 10; c.vocabulary = 20; c.repeatedWords = 2
        let origin = tempDir("canario").appendingPathComponent("WhisperMax", isDirectory: true)
        _ = try WhisperMaxFixture.make(at: origin, config: c)
        let dest = newDest("canario")
        let imp = importer(dest, origin: origin)
        let preview = try imp.inspect()
        let rep = try imp.run(all)
        var seen = "\(preview) \(rep) \(rep.description)"
        // También lo que sale al fallar
        let bad = try smallOrigin(); try rewriteSettings(bad) { $0["version"] = 3 }
        XCTAssertThrowsError(try importer(dest, origin: bad).run(all)) { seen += " \($0) \(String(describing: $0))" }
        if let logs = FileManager.default.enumerator(atPath: dest.logs.path) {
            for case let f as String in logs { seen += (try? String(contentsOf: dest.logs.appendingPathComponent(f), encoding: .utf8)) ?? "" }
        }
        XCTAssertFalse(seen.contains(canary), "0 apariciones en registros, informe y descripciones")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.logs.path), "control: el registro existe y se leyó")
        let rows = try HistoryStore(url: dest.history, reserveBytes: 0).allRaw()
        XCTAssertTrue(rows.contains { $0.rawResult.contains(canary) }, "el canario sí está en la base de destino")
        XCTAssertTrue(try String(contentsOf: dest.settings, encoding: .utf8).contains(canary), "…y en los ajustes de destino")
    }

    // MARK: sin Llavero

    /// Cuenta los usos de la API del Llavero en los archivos `.swift` de una carpeta.
    func keychainHits(in dir: URL) -> Int {
        var n = 0
        let rx = try! NSRegularExpression(pattern: "SecItem|SecKeychain|kSecClass|import Security")
        guard let en = FileManager.default.enumerator(atPath: dir.path) else { return -1 }
        for case let f as String in en where f.hasSuffix(".swift") {
            let t = (try? String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8)) ?? ""
            n += rx.numberOfMatches(in: t, range: NSRange(t.startIndex..., in: t))
        }
        return n
    }

    func testTheImporterNeverTouchesTheKeychain() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/SkyWhisperInstall/WhisperMaxImport")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sources.path))
        XCTAssertGreaterThanOrEqual((try FileManager.default.contentsOfDirectory(atPath: sources.path)).count, 4)
        XCTAssertEqual(keychainHits(in: sources), 0)
        // Control negativo: el escáner SÍ halla un archivo plantado.
        let planted = tempDir("plantado")
        try "import Security\nlet q = [kSecClass: kSecClassGenericPassword]\nSecItemCopyMatching(q as CFDictionary, nil)\n".write(to: planted.appendingPathComponent("x.swift"), atomically: true, encoding: .utf8)
        XCTAssertGreaterThanOrEqual(keychainHits(in: planted), 3)
    }
}
