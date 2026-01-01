import Foundation
import SQLite3
import XCTest
@testable import SkyWhisperCore

/// Historial: I5 (disco lleno), I6 (base ocupada), I7 (historial dañado), M3 (NUL) y M4 (cifras de Inicio).
final class HistoryOutboxTests: XCTestCase {
    private func row(_ id: String, text: String = "texto") -> RecordingRow { RecordingRow(id: id, durationMs: 1000, modelName: "m", rawResult: text) }

    private func waitUntil(_ timeout: TimeInterval = 10, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if cond() { return true }; Thread.sleep(forTimeInterval: 0.02) }
        return cond()
    }

    /// Otra conexión que retiene la escritura (una copia, una migración, otra app).
    private func holdWriter(_ path: String) -> OpaquePointer {
        var other: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &other), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        return other!
    }
    private func release(_ db: OpaquePointer) { sqlite3_exec(db, "ROLLBACK", nil, nil, nil); sqlite3_close(db) }

    // MARK: I6 · base ocupada

    /// El dictado no espera a la base: con otro escritor retenido, la fila queda en la cola, aparte en un archivo y avisada; al soltarse entra SOLA (sin que nadie lea).
    func testBusyDatabase_rowWaitsThenEntersByItself() throws {
        let dir = try makeTempDir("safeh"); defer { try? FileManager.default.removeItem(at: dir) }
        HistoryStore.retryDelays = [0.05]; defer { HistoryStore.retryDelays = [0.25, 0.5, 1, 2, 5, 10, 30] }
        let notices = NoticeCenter()
        let s = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes); s.notices = notices
        let other = holdWriter(dir.appendingPathComponent("history.sqlite").path)
        let t0 = Date()
        for i in 0..<3 { s.enqueue(row("b\(i)")) }
        s.settleWriter()
        XCTAssertLessThan(Date().timeIntervalSince(t0), 1.0, "entregar la fila no espera a la base (antes: 5,3 s por dictado)")
        XCTAssertEqual(s.pendingCount, 3)
        let spill = try String(contentsOf: s.pendingURL, encoding: .utf8)
        XCTAssertEqual(spill.split(separator: "\n").count, 3, "las filas esperan también en el archivo aparte")
        XCTAssertNotNil(notices.items.first { $0.key == "history.pending" }, "el usuario lo ve")
        release(other)
        XCTAssertTrue(waitUntil { s.pendingCount == 0 }, "al volver la base, las filas entran solas, sin que nadie lea")
        XCTAssertEqual(try s.count(), 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: s.pendingURL.path), "sin filas pendientes no queda archivo")
        XCTAssertTrue(waitUntil { notices.items.isEmpty }, "el aviso desaparece al resolverse")
    }

    /// Lo que esperaba en el archivo aparte entra al volver a abrir (cierre con filas pendientes).
    func testPendingRowsSurviveRestart() throws {
        let dir = try makeTempDir("safeh"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("history.sqlite")
        do {
            let s = try HistoryStore(url: url, reserveBytes: testReserveBytes)
            let other = holdWriter(url.path)
            s.enqueue(row("p1", text: "primero")); s.enqueue(row("p2", text: "segundo")); s.settleWriter()
            XCTAssertEqual(s.pendingCount, 2)
            release(other)
            s.shutdown()           // la app se cierra: lo que quedó, queda en el archivo aparte
            XCTAssertEqual(try s.count(), 2, "shutdown intenta guardarlas")
        }
        // Segunda vida: simulamos que NO entraron (base ocupada al cerrar).
        let s1 = try HistoryStore(url: url, reserveBytes: testReserveBytes)
        try s1.delete(id: "p1"); try s1.delete(id: "p2")
        let busy = holdWriter(url.path)
        s1.enqueue(row("p3", text: "tercero")); s1.settleWriter()
        XCTAssertEqual(s1.pendingCount, 1)
        let pending = s1.pendingURL
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path))
        let saved = try Data(contentsOf: pending)
        release(busy)
        // La app muere (sin shutdown) con el archivo aparte en disco; otra copia de la app lo encuentra al abrir.
        let dir2 = try makeTempDir("a2h2"); defer { try? FileManager.default.removeItem(at: dir2) }
        try saved.write(to: dir2.appendingPathComponent("history.sqlite.pendiente.jsonl"))
        let s2 = try HistoryStore(url: dir2.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes)
        s2.settleWriter()
        XCTAssertTrue(waitUntil { (try? s2.count()) == 1 })
        XCTAssertEqual(try s2.fetch(id: "p3")?.rawResult, "tercero", "la fila vuelve entera")
    }

    /// Reintentar no duplica: una fila que ya está no se vuelve a insertar.
    func testRetryDoesNotDuplicate() throws {
        let dir = try makeTempDir("safeh"); defer { try? FileManager.default.removeItem(at: dir) }
        let s = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes)
        try s.insert(row("dup"))
        s.enqueue(row("dup")); s.settleWriter()
        XCTAssertEqual(s.pendingCount, 0, "la fila repetida se da por guardada (no se queda reintentando para siempre)")
        XCTAssertEqual(try s.count(), 1); XCTAssertEqual(try s.ftsCount(), 1)
    }

    /// De punta a punta con el controlador: el dictado se pega, cierra rápido y la fila llega aunque la base esté ocupada.
    func testDictationDoesNotBlockOnBusyDatabase() throws {
        let dir = try makeTempDir("safeh"); defer { try? FileManager.default.removeItem(at: dir) }
        let paths = AppPaths(root: dir); try paths.ensureDirectories()
        let s = try HistoryStore(url: paths.history, reserveBytes: testReserveBytes)
        let other = holdWriter(paths.history.path)
        let sink = FakeSink()
        let c = DictationController(paths: paths, history: s, transcriber: FakeTranscriber(texts: ["uno", "dos", "tres"]), sink: sink, makeSource: { FakeAudioSource() })
        let t0 = Date()
        for _ in 0..<3 {
            c.perform(.startCapture, at: SystemClock().now); Thread.sleep(forTimeInterval: 0.05)
            c.perform(.stopAndTranscribe, at: SystemClock().now); _ = c.waitIdle(timeout: 20)
        }
        let spent = Date().timeIntervalSince(t0)
        XCTAssertEqual(sink.inserted, ["uno", "dos", "tres"])
        XCTAssertLessThan(spent, 3.0, "3 dictados con la base retenida: antes 3 × 5,3 s")
        release(other)
        XCTAssertEqual(try s.count(), 3)
    }

    // MARK: I5 · disco lleno

    /// Con el disco lleno y SIN reserva: las filas esperan (memoria + archivo aparte en otro disco), el usuario lo ve y entran al volver el espacio.
    func testFullDisk_rowsWaitAndEnterWhenSpaceReturns() throws {
        let disk = try SmallDisk(mb: 8); defer { disk.detach() }
        let other = try makeTempDir("safeo"); defer { try? FileManager.default.removeItem(at: other) }
        HistoryStore.retryDelays = [0.05]; defer { HistoryStore.retryDelays = [0.25, 0.5, 1, 2, 5, 10, 30] }
        let notices = NoticeCenter()
        let s = try HistoryStore(url: disk.mount.appendingPathComponent("history.sqlite"), pendingURL: other.appendingPathComponent("pendiente.jsonl"), reserveBytes: 0)
        s.notices = notices
        try disk.fill(leaveKB: 0)
        let big = String(repeating: "palabra ", count: 20_000)
        s.enqueue(row("f1", text: big)); s.enqueue(row("f2", text: big)); s.settleWriter()
        XCTAssertEqual(s.pendingCount, 2, "no entraron: disco lleno")
        XCTAssertEqual(try String(contentsOf: s.pendingURL, encoding: .utf8).split(separator: "\n").count, 2, "esperan en el archivo aparte")
        XCTAssertTrue(notices.items.contains { $0.key == "history.pending" && $0.message.contains("disco está lleno") }, "el usuario lo ve, con la causa")
        // Vuelve el espacio.
        for f in (try FileManager.default.contentsOfDirectory(atPath: disk.mount.path)).filter({ $0.hasPrefix("relleno") || $0.hasPrefix("pequeno") }) {
            try? FileManager.default.removeItem(at: disk.mount.appendingPathComponent(f))
        }
        XCTAssertTrue(waitUntil(15) { s.pendingCount == 0 }, "al volver el espacio entran solas")
        XCTAssertEqual(try s.count(), 2)
        XCTAssertEqual(try s.fetch(id: "f2")?.rawResult, big)
    }

    /// La reserva de emergencia: se crea al abrir, se usa cuando el disco se llena y avisa; sin ella (control −) la fila no entra.
    func testEmergencyReserveSavesTheRow() throws {
        for (reserve, expectRows) in [(HistoryStore.defaultReserveBytes, 2), (0, 0)] {
            let disk = try SmallDisk(mb: 8); defer { disk.detach() }
            let notices = NoticeCenter()
            let s = try HistoryStore(url: disk.mount.appendingPathComponent("history.sqlite"), reserveBytes: reserve); s.notices = notices
            XCTAssertEqual(FileManager.default.fileExists(atPath: s.reserveURL.path), reserve > 0, "reserva creada al abrir (si hay sitio)")
            try disk.fill(leaveKB: 0)
            s.enqueue(row("r1", text: String(repeating: "palabra ", count: 20_000))); s.enqueue(row("r2", text: String(repeating: "palabra ", count: 20_000))); s.settleWriter()
            XCTAssertEqual(try s.count(), expectRows, "reserva \(reserve): filas guardadas")
            if reserve > 0 { XCTAssertTrue(notices.items.contains { $0.key == "history.disk-full" }, "usar la reserva se avisa: el próximo dictado ya no tendría") }
        }
    }

    // MARK: I7 · historial dañado

    func testDamagedHistoryIsSetAsideNotDeleted() throws {
        let dir = try makeTempDir("safeh"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("history.sqlite")
        do { let g = try HistoryStore(url: url, reserveBytes: testReserveBytes); for i in 0..<30 { try g.insert(row("x\(i)", text: "fila \(i)")) }; try g.exec("PRAGMA wal_checkpoint(TRUNCATE)") }
        var data = try Data(contentsOf: url); data.replaceSubrange(0..<200, with: Data(repeating: 0x41, count: 200)); try data.write(to: url)
        let damaged = try Data(contentsOf: url)
        for suf in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suf) }
        let notices = NoticeCenter()
        let result = HistoryStore.openOrRepair(url: url, notices: notices)
        guard case .repaired(let fresh, let aside) = result else { return XCTFail("esperaba .repaired, salió \(result)") }
        XCTAssertTrue(aside.hasPrefix("history.sqlite.dañado-"), "se aparta con su fecha: \(aside)")
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(aside)), damaged, "el archivo dañado se conserva byte a byte")
        XCTAssertEqual(try fresh.count(), 0); try fresh.insert(row("nuevo")); XCTAssertEqual(try fresh.count(), 1, "el historial nuevo funciona")
        XCTAssertTrue(notices.items.contains { $0.key == "history.repaired" && $0.message.contains(aside) }, "se dice en la ventana")
        // Segunda rotura: no pisa la primera.
        fresh.shutdown()
        var d2 = try Data(contentsOf: url); d2.replaceSubrange(0..<200, with: Data(repeating: 0x42, count: 200)); try d2.write(to: url)
        for suf in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suf) }
        guard case .repaired(_, let aside2) = HistoryStore.openOrRepair(url: url, notices: notices, now: Date().addingTimeInterval(1)) else { return XCTFail("2.ª rotura") }
        XCTAssertNotEqual(aside, aside2)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(aside)), damaged, "la primera copia sigue intacta")
    }

    func testHealthyHistoryOpensUntouched_newerSchemaIsNotMoved() throws {
        let dir = try makeTempDir("safeh"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("history.sqlite")
        let notices = NoticeCenter()
        guard case .opened(let s) = HistoryStore.openOrRepair(url: url, notices: notices) else { return XCTFail("sano") }
        try s.insert(row("a")); XCTAssertTrue(notices.items.isEmpty, "un historial sano no avisa de nada")
        try s.exec("PRAGMA user_version = 99")
        s.shutdown()
        let before = try Data(contentsOf: url)
        guard case .unavailable = HistoryStore.openOrRepair(url: url, notices: notices) else { return XCTFail("esquema nuevo") }
        XCTAssertEqual(try Data(contentsOf: url), before, "un historial de versión más nueva no se toca")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains("dañado") }, [])
        XCTAssertTrue(notices.items.contains { $0.key == "history.unavailable" })
    }

    // MARK: M3 · búsqueda con NUL

    func testSearchWithNulDoesNotThrow() throws {
        let dir = try makeTempDir("safeh"); defer { try? FileManager.default.removeItem(at: dir) }
        let s = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes)
        try s.insert(row("n1", text: "hola mundo"))
        XCTAssertEqual(HistoryStore.sanitizedMatch("a\u{0}b"), "\"a\" \"b\"")
        XCTAssertEqual(try s.count(filter: HistoryFilter.library.withText("hola\u{0}mundo")), 1, "el NUL separa palabras, no rompe la consulta")
        XCTAssertNoThrow(try s.page(limit: 10, filter: HistoryFilter.library.withText("\u{0}")))
        XCTAssertNil(HistoryStore.sanitizedMatch("\u{0}\u{1}"))
    }

    // MARK: M4 · cifras de Inicio

    /// Referencia lenta: fila a fila con `DateFormatter` (lo que hacía antes).
    private func slowStats(_ s: HistoryStore, from: Date, to: Date, tz: TimeZone) throws -> HistoryStats {
        var out = HistoryStats()
        let day = DateFormatter(); day.locale = Locale(identifier: "en_US_POSIX"); day.timeZone = tz; day.dateFormat = "yyyy-MM-dd"
        for r in try s.allRaw() where r.source != "bench" {
            let d = HistoryStore.dateFormat.date(from: r.createdAt)!
            guard d >= from, d < to else { continue }
            out.dictations += 1; out.words += r.wordCount; out.speakingMs += r.durationMs; out.perDay[day.string(from: d), default: 0] += 1
        }
        return out
    }

    func testStatsFastAndEqualToRowByRow() throws {
        let dir = try makeTempDir("safeh"); defer { try? FileManager.default.removeItem(at: dir) }
        let s = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes)
        var rng = SystemRandomNumberGenerator()
        let base = ISO8601DateFormatter().date(from: "2026-03-01T00:00:00Z")!         // 10.000 dictados que cruzan los dos cambios de horario de 2026
        try s.exec("BEGIN")
        for i in 0..<10_000 {
            let when = base.addingTimeInterval(Double.random(in: 0..<(300 * 86_400), using: &rng))
            try s.insert(RecordingRow(id: "m\(i)", createdAt: when, durationMs: Int.random(in: 500...60_000), modelName: "m",
                                      rawResult: "x", wordCount: Int.random(in: 1...300), source: i % 17 == 0 ? "bench" : "dictation"))
        }
        try s.exec("COMMIT")
        let from = base.addingTimeInterval(86_400 * 3), to = base.addingTimeInterval(86_400 * 290)
        for zone in ["Europe/Madrid", "America/Los_Angeles", "Pacific/Auckland", "Asia/Kolkata", "UTC", "America/Sao_Paulo"] {
            let tz = TimeZone(identifier: zone)!
            let t0 = Date(); let fast = try s.stats(from: from, to: to, timeZone: tz); let ms = Date().timeIntervalSince(t0) * 1000
            let slow = try slowStats(s, from: from, to: to, tz: tz)
            XCTAssertEqual(fast, slow, "\(zone): el cálculo en SQL da lo mismo que fila a fila")
            XCTAssertLessThan(ms, 100, "\(zone): stats con 10.000 filas tardó \(Int(ms)) ms (antes 468 ms)")
            Harness.note("stats", "\(zone): stats 10.000 filas = \(String(format: "%.1f", ms)) ms; \(fast.dictations) dictados en \(fast.perDay.count) días")
        }
        XCTAssertGreaterThan(try s.stats(from: from, to: to).dictations, 8_000)     // 10.000 menos los `bench` (1 de cada 17) y los días fuera del rango
    }
}
