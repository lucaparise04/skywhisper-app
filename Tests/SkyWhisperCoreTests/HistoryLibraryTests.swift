import XCTest
@testable import SkyWhisperCore

/// Base **inventada** de 200 filas: un dictado cada 7 min desde 2026-01-01 00:00:00 UTC, con ids que repiten el mismo `createdAt`
/// en las filas 49/50 (para probar el desempate del cursor), palabras conocidas y orígenes variados.
final class HistoryLibraryTests: XCTestCase {
    static let base = Date(timeIntervalSince1970: 1_767_225_600)   // 2026-01-01 00:00:00 UTC

    func makeStore(_ dir: URL) throws -> (HistoryStore, [RawRecording]) {
        let h = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes)
        var rows: [RawRecording] = []
        for i in 0..<200 {
            let t = HistoryLibraryTests.base.addingTimeInterval(Double(i == 50 ? 49 : i) * 420)   // la 50 comparte instante con la 49
            let word = i % 10 == 0 ? "reservas" : (i % 7 == 0 ? "corriendo" : "normal")
            let raw = "dictado número \(i) sobre \(word)"
            rows.append(RawRecording(id: String(format: "id-%03d", i), createdAt: HistoryStore.dateFormat.string(from: t),
                                     durationMs: 4_000 + i, route: "cloud", modelName: "m", rawResult: raw, result: raw,
                                     llmResult: i % 20 == 0 ? "Dictado limpio \(i)" : nil, wordCount: 5,
                                     source: i >= 190 ? "bench" : (i % 50 == 0 ? "recovered" : "migrated")))
        }
        let r = try h.insertMigrated(rows)
        XCTAssertEqual(r, InsertReport(inserted: 200, ignored: 0))
        return (h, rows)
    }

    func testPaginationWalksEveryRowOnceNewestFirst() throws {
        let dir = try makeTempDir("page"); defer { try? FileManager.default.removeItem(at: dir) }
        let (h, _) = try makeStore(dir)
        var seen: [String] = [], cursor: HistoryCursor? = nil, pages = 0
        repeat {
            let p = try h.page(after: cursor, limit: 30, filter: .all)
            seen += p.rows.map(\.id); cursor = p.next; pages += 1
        } while cursor != nil
        XCTAssertEqual(pages, 7); XCTAssertEqual(seen.count, 200); XCTAssertEqual(Set(seen).count, 200)
        XCTAssertEqual(seen.first, "id-199")
        // Más nuevos primero; con el mismo instante, el id mayor primero (id-050 antes que id-049).
        XCTAssertLessThan(try XCTUnwrap(seen.firstIndex(of: "id-050")), try XCTUnwrap(seen.firstIndex(of: "id-049")))
        XCTAssertEqual(seen.last, "id-000")
    }

    func testCursorSplitsTiedInstantAcrossPages() throws {
        let dir = try makeTempDir("tie"); defer { try? FileManager.default.removeItem(at: dir) }
        let (h, _) = try makeStore(dir)
        // Página que termina justo en id-050 (el primero del empate): la siguiente debe empezar por id-049, sin repetir ni saltar.
        let all = try h.page(limit: 500, filter: .all).rows.map(\.id)
        let cut = try XCTUnwrap(all.firstIndex(of: "id-050")) + 1
        let p1 = try h.page(limit: cut, filter: .all)
        let p2 = try h.page(after: p1.next, limit: 5, filter: .all)
        XCTAssertEqual(p1.rows.last?.id, "id-050"); XCTAssertEqual(p2.rows.first?.id, "id-049")
    }

    func testLibraryHidesBenchByDefault() throws {
        let dir = try makeTempDir("bench"); defer { try? FileManager.default.removeItem(at: dir) }
        let (h, _) = try makeStore(dir)
        XCTAssertEqual(try h.count(filter: .all), 200)
        XCTAssertEqual(try h.count(filter: .library), 190)
        XCTAssertEqual(try h.page(limit: 1).rows.first?.id, "id-189")
        XCTAssertEqual(try h.count(filter: HistoryFilter(sources: ["bench"])), 10)
        XCTAssertEqual(try h.count(filter: HistoryFilter(sources: ["recovered"])), 4)   // filas 0, 50, 100 y 150 (las ≥ 190 son bench)
    }

    func testSearchCountsMatchAndNonexistentIsZero() throws {
        let dir = try makeTempDir("search"); defer { try? FileManager.default.removeItem(at: dir) }
        let (h, rows) = try makeStore(dir)
        let want = Set(rows.filter { $0.rawResult.contains("reservas") }.map(\.id))
        XCTAssertEqual(want.count, 20)
        XCTAssertEqual(try h.ids(filter: HistoryFilter().withText("reservas")), want)
        XCTAssertEqual(try h.count(filter: HistoryFilter().withText("reservas")), 20)
        XCTAssertEqual(try h.count(filter: HistoryFilter().withText("términoinexistente")), 0)
        XCTAssertEqual(try h.page(filter: HistoryFilter().withText("términoinexistente")).rows, [])
        // Porter: «reserva» comparte raíz con «reservas»; el prefijo «reserv» no (sin prefijo, igual que la forma exacta de referencia).
        XCTAssertEqual(try h.count(filter: HistoryFilter().withText("reserva")), 20)
        XCTAssertEqual(try h.count(filter: HistoryFilter().withText("reserv")), 0)
        // Varias palabras = todas; las comillas y los operadores de FTS no rompen la consulta.
        XCTAssertEqual(try h.count(filter: HistoryFilter().withText("reservas número")), 20)
        XCTAssertEqual(try h.count(filter: HistoryFilter().withText("reservas OR \"corriendo")), 0)
        XCTAssertEqual(try h.count(filter: HistoryFilter().withText("   ")), 200)
        XCTAssertEqual(try h.count(filter: HistoryFilter().withText("\"\"")), 200)
        XCTAssertEqual(try h.count(filter: HistoryFilter().withText("...")), 0)   // solo signos: no es un error, no hay coincidencias
    }

    func testSearchPagesThroughResults() throws {
        let dir = try makeTempDir("sp"); defer { try? FileManager.default.removeItem(at: dir) }
        let (h, _) = try makeStore(dir)
        let f = HistoryFilter().withText("reservas")
        let p1 = try h.page(limit: 8, filter: f), p2 = try h.page(after: p1.next, limit: 8, filter: f)
        let p3 = try h.page(after: p2.next, limit: 8, filter: f)
        XCTAssertEqual(p1.rows.count + p2.rows.count + p3.rows.count, 20); XCTAssertNil(p3.next)
        XCTAssertEqual(Set((p1.rows + p2.rows + p3.rows).map(\.id)).count, 20)
    }

    func testDateRangeFilter() throws {
        let dir = try makeTempDir("date"); defer { try? FileManager.default.removeItem(at: dir) }
        let (h, _) = try makeStore(dir)
        let from = HistoryLibraryTests.base.addingTimeInterval(10 * 420), to = HistoryLibraryTests.base.addingTimeInterval(20 * 420)
        XCTAssertEqual(try h.count(filter: HistoryFilter(from: from, to: to)), 10)   // filas 10…19: [from, to)
    }

    func testFetchByIdsKeepsRequestedOrder() throws {
        let dir = try makeTempDir("fetch"); defer { try? FileManager.default.removeItem(at: dir) }
        let (h, _) = try makeStore(dir)
        XCTAssertEqual(try h.fetch(ids: ["id-005", "no-existe", "id-001", "id-199"]).map(\.id), ["id-005", "id-001", "id-199"])
        XCTAssertEqual(try h.fetch(ids: []).count, 0)
    }

    func testStatsUseInjectedTimeZoneAndSkipBench() throws {
        let dir = try makeTempDir("stats"); defer { try? FileManager.default.removeItem(at: dir) }
        let (h, _) = try makeStore(dir)
        // 2026-01-01 00:00 UTC + 3 h = día completo en Madrid (UTC+1) o en Nueva York (UTC−5) se reparte distinto.
        let from = HistoryLibraryTests.base, to = HistoryLibraryTests.base.addingTimeInterval(86_400)
        let utc = try h.stats(from: from, to: to, timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(utc.perDay, ["2026-01-01": utc.dictations])
        let ny = try h.stats(from: from, to: to, timeZone: TimeZone(identifier: "America/New_York")!)
        XCTAssertEqual(ny.dictations, utc.dictations)
        XCTAssertEqual(ny.perDay.keys.sorted(), ["2025-12-31", "2026-01-01"])   // las 00:00-05:00 UTC caen el día anterior
        XCTAssertEqual(ny.perDay["2025-12-31"], 43)                              // filas 0…42 (i × 7 min < 5 h)
        XCTAssertEqual(utc.dictations, 190)
        XCTAssertEqual(utc.words, utc.dictations * 5)
        XCTAssertEqual(utc.speakingMs, (0..<utc.dictations).map { 4_000 + $0 }.reduce(0, +))
        XCTAssertEqual(try h.stats(from: from, to: from, timeZone: .gmt).dictations, 0)
    }

    func testInsertMigratedIgnoresExistingAndCountsOnlyNew() throws {
        let dir = try makeTempDir("ig"); defer { try? FileManager.default.removeItem(at: dir) }
        let (h, rows) = try makeStore(dir)
        var edited = rows[3]; edited.rawResult = "texto distinto"; edited.result = "texto distinto"
        let extra = RawRecording(id: "nuevo", createdAt: "2026-02-01 00:00:00.000", durationMs: 1, route: "cloud", modelName: "m",
                                 rawResult: "x", result: "x", wordCount: 1)
        let r = try h.insertMigrated([edited, rows[4], extra])
        XCTAssertEqual(r, InsertReport(inserted: 1, ignored: 2))
        XCTAssertEqual(try h.count(), 201); XCTAssertEqual(try h.ftsCount(), 201)
        XCTAssertEqual(try h.fetch(id: rows[3].id)?.rawResult, rows[3].rawResult, "OR IGNORE no pisa")
        XCTAssertEqual(try h.insertMigrated([]), InsertReport(inserted: 0, ignored: 0))
    }

    func testInsertMigratedKeepsCreatedAtTextAndNilLanguage() throws {
        let dir = try makeTempDir("txt"); defer { try? FileManager.default.removeItem(at: dir) }
        let h = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes)
        _ = try h.insertMigrated([RawRecording(id: "a", createdAt: "2026-01-01 00:00:00.123", durationMs: 1, route: "cloud", modelName: "m",
                                               rawResult: "x", result: "x", wordCount: 1)])
        let p = try h.page(filter: .all)
        XCTAssertEqual(p.rows.count, 1); XCTAssertNil(p.rows[0].language); XCTAssertEqual(p.rows[0].source, "migrated")
        let all = try h.page(limit: 1, filter: .all)
        XCTAssertNil(all.next)
        let second = try h.page(limit: 1, filter: .all)   // cursor exacto: pedir «después» de la única fila da vacío
        XCTAssertEqual(try h.page(after: HistoryCursor(createdAt: "2026-01-01 00:00:00.123", id: "a"), filter: .all).rows, [])
        XCTAssertEqual(second.rows.count, 1)
    }

    func testReadOnlyOpenDoesNotCreateAnything() throws {
        let dir = try makeTempDir("ro"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("nada.sqlite")
        XCTAssertThrowsError(try HistoryStore(url: url, readOnly: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let (h, _) = try makeStore(dir)
        XCTAssertEqual(try h.count(), 200)
        let ro = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), readOnly: true)
        XCTAssertEqual(try ro.count(), 200)
        XCTAssertThrowsError(try ro.insertMigrated([RawRecording(id: "z", createdAt: "2026-01-01 00:00:00.000", durationMs: 1, route: "r",
                                                                 modelName: "m", rawResult: "x", result: "x", wordCount: 1)]))
    }

    func testSanitizedMatchShape() {
        XCTAssertEqual(HistoryStore.sanitizedMatch("hola  mundo"), "\"hola\" \"mundo\"")
        XCTAssertEqual(HistoryStore.sanitizedMatch("a\"b"), "\"ab\"")
        XCTAssertNil(HistoryStore.sanitizedMatch(" \" "))
    }
}
