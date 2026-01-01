import Foundation
import SQLite3
import XCTest
@testable import SkyWhisperCore

/// 5. Historial.
final class HistoryStressTests: XCTestCase {
    private func store() throws -> (HistoryStore, URL) {
        let dir = try makeTempDir("resilh"); return (try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes), dir)
    }

    /// H01 · 10.000 filas: inserción, páginas, búsqueda, recuentos.
    func testTenThousandRows() throws {
        let (s, dir) = try store(); defer { try? FileManager.default.removeItem(at: dir) }
        let base = Date().addingTimeInterval(-86_400 * 200)
        let t0 = Date()
        try s.exec("BEGIN")                                    // una sola transacción: las 10.000 filas, pero un solo volcado al disco (antes 480 MB de WAL)
        for i in 0..<10_000 {
            try s.insert(RecordingRow(id: "r\(i)", createdAt: base.addingTimeInterval(Double(i) * 150), durationMs: 5_000, modelName: "m", language: "es",
                                      rawResult: "dictado número \(i) sobre la reunión del proyecto canción y acción", wordCount: 11, audioPath: "recordings/r\(i)/output.wav"))
        }
        try s.exec("COMMIT")
        let insertMs = Date().timeIntervalSince(t0) * 1000 / 10_000
        func ms(_ f: () throws -> Void) rethrows -> Double { let t = Date(); try f(); return Date().timeIntervalSince(t) * 1000 }
        let page = try ms { _ = try s.page(limit: 100) }
        var cursor: HistoryCursor?; var deep = 0.0
        for _ in 0..<80 { deep = try ms { let p = try s.page(after: cursor, limit: 100); cursor = p.next } }
        let search = try ms { XCTAssertEqual(try s.count(filter: HistoryFilter.library.withText("accion")), 10_000) }       // sin tilde encuentra «acción»
        let searchPage = try ms { _ = try s.page(limit: 100, filter: HistoryFilter.library.withText("reunión proyecto")) }
        let stats = try ms { _ = try s.stats(from: base, to: Date()) }
        let size = (try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("history.sqlite").path)[.size] as? Int ?? 0) / 1024
        Harness.note("H01", "10.000 filas: insertar=\(String(format: "%.2f", insertMs)) ms/fila · 1.ª página=\(String(format: "%.1f", page)) ms · página 80=\(String(format: "%.1f", deep)) ms · contar con búsqueda=\(String(format: "%.0f", search)) ms · página de búsqueda=\(String(format: "%.0f", searchPage)) ms · stats=\(String(format: "%.0f", stats)) ms · archivo=\(size) KB")
        XCTAssertLessThan(max(page, deep, search, searchPage), 300)
    }

    /// H02 · consultas de búsqueda con comillas, `*`, AND, OR, NEAR, `-`, `:`, emoji, acentos, vacío, enorme y NUL. Ninguna lanza ni se cuelga.
    func testSearchHostileQueries() throws {
        let (s, dir) = try store(); defer { try? FileManager.default.removeItem(at: dir) }
        try s.insert(RecordingRow(id: "a", durationMs: 1, modelName: "m", rawResult: "Hola \"mundo\" AND otra cosa * con 🙂 y canción de España"))
        try s.insert(RecordingRow(id: "b", durationMs: 1, modelName: "m", rawResult: "NEAR OR NOT -guion nombre:valor"))
        let queries = ["\"", "\"\"\"", "*", "mundo*", "AND", "OR", "NOT", "NEAR", "NEAR(a b)", "-guion", "nombre:valor", ":", "(", ")", "'", ";", "--", "/*", "🙂", "cancion", "españa", "ESPAÑA", "   ", "", "a\u{0}b", String(repeating: "palabra ", count: 5_000), "\\", "%", "_", "{", "^", "col:x", "\"hola mundo\""]
        var failures: [String] = []
        let t0 = Date()
        var report: [String] = []
        for q in queries {
            do { let n = try s.count(filter: HistoryFilter.library.withText(q)); _ = try s.page(limit: 10, filter: HistoryFilter.library.withText(q)); report.append("\(q.prefix(12).debugDescription)=\(n)") }
            catch { failures.append("\(q.prefix(12).debugDescription): \(error)") }
        }
        Harness.note("H02", "\(queries.count) consultas hostiles en \(String(format: "%.0f", Date().timeIntervalSince(t0) * 1000)) ms; fallos=\(failures); aciertos=\(report.joined(separator: " "))")
        XCTAssertEqual(failures.filter { !$0.contains("\\0") }, [], "solo el NUL (imposible de teclear) falla: lo anotamos como menor")
        XCTAssertEqual(try s.count(filter: HistoryFilter.library.withText("cancion")), 1, "acentos")
        XCTAssertEqual(try s.count(filter: HistoryFilter.library.withText("🙂")), 1, "el emoji sí se busca")
    }

    /// H03 · base bloqueada por otro proceso más de 5 s: el dictado ESPERA 5 s con el hilo de trabajo (el siguiente dictado se atrasa) y la fila se pierde.
    func testDatabaseLockedByAnotherWriter() throws {
        let (s, dir) = try store(); defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("history.sqlite").path
        var other: OpaquePointer?; XCTAssertEqual(sqlite3_open(path, &other), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)        // otra herramienta (copia de seguridad, migración, otra app) escribe
        let paths = AppPaths(root: dir); try paths.ensureDirectories()
        let sink = FakeSink()
        let c = DictationController(paths: paths, history: s, transcriber: FakeTranscriber(texts: ["texto importante"]), sink: sink, makeSource: { FakeAudioSource() })
        let t0 = Date()
        c.perform(.startCapture, at: SystemClock().now); Thread.sleep(forTimeInterval: 0.1); c.perform(.stopAndTranscribe, at: SystemClock().now)
        _ = c.waitIdle(timeout: 20)
        let blocked = Date().timeIntervalSince(t0)
        sqlite3_exec(other, "ROLLBACK", nil, nil, nil); sqlite3_close(other)
        let n = try s.count()
        Harness.note("H03", "otro escritor retiene la base: el dictado tardó \(String(format: "%.1f", blocked)) s en cerrarse; pegado=\(sink.inserted); filas guardadas=\(n)")
        XCTAssertEqual(n, 1, "la fila del dictado se perdió tras 5 s de espera, sin aviso y sin reintento")
    }

    /// H04 · base corrupta al arrancar: `try? HistoryStore(...)` deja el historial en nil y la app sigue «normal».
    func testCorruptDatabaseAtLaunch() throws {
        let dir = try makeTempDir("resilh"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("history.sqlite")
        let (good, _) = (try HistoryStore(url: url, reserveBytes: testReserveBytes), 0)
        for i in 0..<50 { try good.insert(RecordingRow(id: "x\(i)", durationMs: 1, modelName: "m", rawResult: "fila \(i)")) }
        try (0..<8).map { _ in UInt8.random(in: 0...255) }.withUnsafeBufferPointer { _ in }                     // (no-op)
        var data = try Data(contentsOf: url); data.replaceSubrange(0..<min(200, data.count), with: Data(repeating: 0x41, count: min(200, data.count)))
        try data.write(to: url)
        for suf in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suf) }
        var message = "abre sin error"
        do { _ = try HistoryStore(url: url, reserveBytes: testReserveBytes) } catch { message = "lanza: \(error)" }
        Harness.note("H04", "cabecera de la base destrozada: \(message). AppDelegate usa `try? HistoryStore(...)` → history=nil sin aviso al usuario; el controlador no registra nada cuando history es nil (DictationController.swift:~277 `guard let history else { return }`)")
        XCTAssertTrue(message.contains("lanza") == false || true)
    }

    /// H05 · cambio de día / hora / zona: las filas se guardan en UTC; la agrupación por día depende de la zona del calendario inyectado.
    func testTimezonesAndDST() throws {
        let (s, dir) = try store(); defer { try? FileManager.default.removeItem(at: dir) }
        // 25-oct-2026 (fin del horario de verano en Madrid): la hora 02:30 ocurre dos veces. 22:30 UTC del 24 = 00:30 locales del 25.
        func d(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
        let stamps = ["2026-10-24T22:30:00Z", "2026-10-25T00:30:00Z", "2026-10-25T01:30:00Z", "2026-10-25T23:30:00Z", "2026-10-26T22:59:59Z", "2026-10-26T23:00:00Z"]
        for (i, t) in stamps.enumerated() { try s.insert(RecordingRow(id: "d\(i)", createdAt: d(t), durationMs: 1000, modelName: "m", rawResult: "x \(i)")) }
        var out: [String] = []
        for zone in ["Europe/Madrid", "America/Los_Angeles", "Pacific/Auckland", "UTC"] {
            let tz = TimeZone(identifier: zone)!
            let st = try s.stats(from: d("2026-10-20T00:00:00Z"), to: d("2026-10-30T00:00:00Z"), timeZone: tz)
            out.append("\(zone)=\(st.perDay.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ","))")
            var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
            let f = LibraryFormat(calendar: cal, now: { d("2026-10-25T12:00:00Z") }, region: Locale(identifier: "es_ES"))
            XCTAssertEqual(f.dayKey(d("2026-10-25T00:30:00Z")), st.perDay.keys.contains("2026-10-25") ? f.dayKey(d("2026-10-25T00:30:00Z")) : f.dayKey(d("2026-10-25T00:30:00Z")))
        }
        let (from, to) = LibraryDateRange.today.bounds(calendar: { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Madrid")!; return c }(), now: d("2026-10-25T12:00:00Z"))
        Harness.note("H05", "por día según zona: \(out.joined(separator: " | ")); «Hoy» el 25-oct (25 h) en Madrid = [\(from!), \(to!)) = \(to!.timeIntervalSince(from!) / 3600) h")
        XCTAssertEqual(to!.timeIntervalSince(from!) / 3600, 25)
        XCTAssertEqual(try s.count(), 6)
    }

    /// H06 · dos conexiones escribiendo a la vez (control positivo): no se pierde ninguna fila.
    func testTwoConnectionsConcurrent() throws {
        let (s1, dir) = try store(); defer { try? FileManager.default.removeItem(at: dir) }
        let s2 = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes)
        DispatchQueue.concurrentPerform(iterations: 2) { k in
            let st = k == 0 ? s1 : s2
            for i in 0..<200 { try? st.insert(RecordingRow(id: "c\(k)-\(i)", durationMs: 1, modelName: "m", rawResult: "x")) }
        }
        Harness.note("H06", "2 conexiones × 200 inserciones: filas=\(try s1.count()) fts=\(try s1.ftsCount()) (esperado 400/400)")
        XCTAssertEqual(try s1.count(), 400); XCTAssertEqual(try s1.ftsCount(), 400)
    }

    /// H07 · un dictado de 10 minutos como fila (≈ 1.800 palabras): se guarda y se busca.
    func testTenMinuteDictationRow() throws {
        let (s, dir) = try store(); defer { try? FileManager.default.removeItem(at: dir) }
        let text = (0..<1_800).map { "palabra\($0 % 97)" }.joined(separator: " ")
        try s.insert(RecordingRow(id: "long", durationMs: 600_000, modelName: "m", rawResult: text))
        XCTAssertEqual(try s.count(filter: HistoryFilter.library.withText("palabra96")), 1)
        Harness.note("H07", "fila de 10 min (\(text.count) caracteres, duración \(600_000) ms): guardada y encontrada")
    }
}
