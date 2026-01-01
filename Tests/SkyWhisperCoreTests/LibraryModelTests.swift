import XCTest
@testable import SkyWhisperCore

/// Base inventada de 10.400 filas (más 30 de prueba `bench`) para la Biblioteca: tiempos, paginación, búsqueda, fechas y días.
final class LibraryModelTests: XCTestCase {
    static let now = Date(timeIntervalSince1970: 1_797_433_200)        // 2026-12-16 15:00 UTC
    static var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    static var format: LibraryFormat { LibraryFormat(calendar: utc, now: { now }, region: Locale(identifier: "es_ES")) }

    func makeStore(rows n: Int = 10_400, bench: Int = 30) throws -> HistoryStore {
        let dir = try makeTempDir("lib")
        let h = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes)
        var out: [RawRecording] = []
        out.reserveCapacity(n + bench)
        // Un dictado cada 55 min hacia atrás desde «ahora − 1 h»: el último es de hoy y los más viejos de hace casi un año.
        for i in 0..<n {
            let t = Self.now.addingTimeInterval(-3_600 - Double(i) * 3_300)
            let word = i % 10 == 0 ? "reservas" : (i % 7 == 0 ? "corriendo" : "normal")
            let raw = "eh dictado número \(i) sobre \(word) y más palabras"
            out.append(RawRecording(id: String(format: "id-%06d", i), createdAt: HistoryStore.dateFormat.string(from: t), durationMs: 4_000 + i,
                                    route: "local", modelName: "m", language: i % 5 == 0 ? nil : "es", rawResult: raw, result: raw,
                                    llmResult: i % 3 == 0 ? "Dictado número \(i) sobre \(word) y más palabras." : nil, wordCount: 8, source: "migrated"))
        }
        for i in 0..<bench {
            let raw = "prueba reservas \(i)"
            out.append(RawRecording(id: "bench-\(i)", createdAt: HistoryStore.dateFormat.string(from: Self.now.addingTimeInterval(-Double(i) * 60)),
                                    durationMs: 1, route: "local", modelName: "m", rawResult: raw, result: raw, wordCount: 3, source: "bench"))
        }
        XCTAssertEqual(try h.insertMigrated(out).inserted, n + bench)
        return h
    }

    func model(_ h: HistoryStore) -> LibraryModel { LibraryModel(history: h, format: Self.format, dispatch: .immediate) }

    func testFirstPageDaysAndCountsExcludeBench() throws {
        let h = try makeStore()
        let m = model(h); m.reload()
        XCTAssertEqual(m.flatRows.count, 100)
        XCTAssertEqual(m.overall, 10_400, "las filas bench no cuentan")
        XCTAssertEqual(m.matching, 10_400); XCTAssertTrue(m.hasMore)
        XCTAssertEqual(m.subtitle, "10.400 dictados")
        XCTAssertFalse(m.flatRows.contains { $0.source == "bench" })
        XCTAssertEqual(m.days.first?.title, "Hoy")
        XCTAssertEqual(m.days.map(\.rows.count).reduce(0, +), 100)
        // El recuento del día es el del día entero aunque solo haya cargado parte (el último día de la página puede estar cortado).
        let last = try XCTUnwrap(m.days.last)
        let from = Self.utc.startOfDay(for: last.rows[0].createdAt)
        let truth = try h.count(filter: HistoryFilter(from: from, to: Self.utc.date(byAdding: .day, value: 1, to: from), excludeSources: ["bench"]))
        XCTAssertEqual(last.count, truth)
        XCTAssertGreaterThanOrEqual(last.count, last.rows.count)
    }

    func testPagingWalksEveryRowOnce() throws {
        let m = model(try makeStore(rows: 450, bench: 5)); m.reload()
        var guardLoops = 0
        while m.hasMore && guardLoops < 20 { m.loadMore(); guardLoops += 1 }
        XCTAssertEqual(m.flatRows.count, 450); XCTAssertEqual(Set(m.flatRows.map(\.id)).count, 450)
        XCTAssertEqual(m.flatRows.first?.id, "id-000000"); XCTAssertEqual(m.flatRows.last?.id, "id-000449")
        XCTAssertEqual(m.days.map(\.count).reduce(0, +), 450)
    }

    func testSearchMatchesStoreAndNonexistentGivesZero() throws {
        let h = try makeStore(); let m = model(h)
        m.setQuery("corriendo")
        let truth = try h.count(filter: HistoryFilter.library.withText("corriendo"))
        XCTAssertGreaterThan(truth, 100)
        XCTAssertEqual(m.matching, truth); XCTAssertEqual(m.flatRows.count, 100)
        XCTAssertEqual(m.subtitle, "\(m.format.count(truth)) de 10.400 dictados")
        // Control −: un término que no existe da 0 filas.
        m.setQuery("zzzqqxx")
        XCTAssertEqual(m.matching, 0); XCTAssertTrue(m.flatRows.isEmpty); XCTAssertTrue(m.days.isEmpty); XCTAssertFalse(m.hasMore)
        // Las filas bench contienen «reservas» y no salen.
        m.setQuery("reservas")
        XCTAssertFalse(m.flatRows.contains { $0.id.hasPrefix("bench") })
        XCTAssertEqual(m.matching, try h.count(filter: HistoryFilter.library.withText("reservas")))
        m.clearFilters()
        XCTAssertEqual(m.matching, 10_400); XCTAssertFalse(m.isFiltered)
    }

    func testDateRangesAndTheirCounts() throws {
        let h = try makeStore(); let m = model(h)
        m.reload()
        let counts = m.rangeCounts
        XCTAssertEqual(counts[.any], 10_400)
        let nowD = Self.now
        func truth(_ r: LibraryDateRange) throws -> Int {
            let b = r.bounds(calendar: Self.utc, now: nowD)
            return try h.count(filter: HistoryFilter(from: b.from, to: b.to, excludeSources: ["bench"]))
        }
        for r in [LibraryDateRange.today, .yesterday, .last7, .last30] { XCTAssertEqual(counts[r], try truth(r), "\(r)") }
        XCTAssertEqual(counts[.today], 16)         // desde las 14:00 hacia atrás cada 55 min hasta las 00:00: 16 dictados
        m.setRange(.yesterday)
        XCTAssertEqual(m.matching, try truth(.yesterday)); XCTAssertEqual(m.days.first?.title, "Ayer")
        XCTAssertEqual(m.subtitle, "\(m.format.count(m.matching)) de 10.400 dictados")
        let monthTotal = m.monthOptions.compactMap { m.rangeCounts[$0] }.reduce(0, +)
        XCTAssertEqual(monthTotal, 10_400, "los meses del menú suman todos los dictados")
        XCTAssertEqual(m.monthOptions.first, .month(year: 2026, month: 12))
    }

    func testSelectionAndKeyboardMoves() throws {
        let m = model(try makeStore(rows: 250, bench: 0)); m.reload()
        m.selectFirst(); XCTAssertEqual(m.selected?.id, "id-000000")
        m.moveSelection(+1); XCTAssertEqual(m.selected?.id, "id-000001")
        m.moveSelection(-5); XCTAssertEqual(m.selected?.id, "id-000000", "no pasa del principio")
        for _ in 0..<99 { m.moveSelection(+1) }
        XCTAssertGreaterThan(m.flatRows.count, 100, "cerca del final pide la página siguiente")
        m.reveal(id: "id-000010"); XCTAssertEqual(m.selectedId, "id-000010"); XCTAssertFalse(m.isFiltered)
    }

    func testEmptyLibrary() throws {
        let m = model(try makeStore(rows: 0, bench: 3)); m.reload()
        XCTAssertEqual(m.overall, 0); XCTAssertTrue(m.days.isEmpty); XCTAssertEqual(m.subtitle, "0 dictados")
    }

    // MARK: textos

    func testFormats() {
        let f = Self.format
        XCTAssertEqual(f.dayTitle(Self.now), "Hoy")
        XCTAssertEqual(f.dayTitle(Self.now.addingTimeInterval(-86_400)), "Ayer")
        XCTAssertEqual(f.dayTitle(Date(timeIntervalSince1970: 1_797_433_200 - 5 * 86_400)), "Viernes 11 de diciembre")
        XCTAssertEqual(f.dayTitle(Date(timeIntervalSince1970: 1_780_000_000)), "Jueves 28 de mayo")
        XCTAssertEqual(f.dayTitle(Date(timeIntervalSince1970: 1_757_000_000)), "Jueves 4 de septiembre de 2025")
        XCTAssertEqual(f.when(Self.now), "Hoy a las 15:00".replacingOccurrences(of: "15:00", with: "15:00"))
        XCTAssertEqual(f.duration(ms: 12_400), "12,4 s"); XCTAssertEqual(f.duration(ms: 65_000), "1 min 05 s")
        XCTAssertEqual(LibraryFormat.clock(65.4), "1:05")
        XCTAssertEqual(f.language("es"), "Español"); XCTAssertEqual(f.language(nil), "Desconocido"); XCTAssertEqual(f.language("it"), "Italiano")
        XCTAssertEqual(f.count(10_248), "10.248"); XCTAssertEqual(f.dictations(1), "1 dictado")
        XCTAssertEqual(f.origin(source: "migrated"), "Traído de otra app de dictado")
        XCTAssertEqual(f.origin(source: "recovered"), "Recuperado de un audio de otra app de dictado")
        XCTAssertEqual(f.origin(source: "dictation"), "Dictado con SkyWhisper")
        XCTAssertEqual(f.pasteDelay(source: "migrated", timingsJson: nil), "Sin medir")
        XCTAssertEqual(f.pasteDelay(source: "recovered", timingsJson: nil), "No se pegó")
        XCTAssertEqual(f.pasteDelay(source: "dictation", timingsJson: #"{"releaseToText":1374}"#), "1,4 s")
        XCTAssertEqual(LibraryDateRange.month(year: 2026, month: 9).title, "Septiembre 2026")
    }

    func testLibraryDiffMarksRemovedWords() {
        let r = LibraryDiff.compare(raw: "Eh, mira, este, o sea, la reunión es mañana mañana", final: "Mira, la reunión es mañana.")
        XCTAssertEqual(r.removedCount, 5)       // eh · este · o · sea · una «mañana»
        XCTAssertEqual(r.tokens.filter(\.removed).map(\.text).first, "Eh,")
        XCTAssertEqual(r.tokens.count, 10)
        let same = LibraryDiff.compare(raw: "hola mundo", final: "Hola, mundo.")
        XCTAssertEqual(same.removedCount, 0, "la puntuación y las mayúsculas no cuentan")
        XCTAssertEqual(LibraryDiff.compare(raw: "", final: "").tokens, [])
    }

    func testWaveformPeaks() throws {
        let quiet = [Float](repeating: 0.01, count: 7600), loud = [Float](repeating: 0.5, count: 7600)
        let p = WaveformPeaks.peaks(samples: quiet + loud, bars: 76)
        XCTAssertEqual(p.count, 76); XCTAssertEqual(p[0], 0.06, accuracy: 0.001); XCTAssertEqual(p[75], 1, accuracy: 0.001)
        XCTAssertEqual(WaveformPeaks.peaks(samples: [Float](repeating: 0, count: 100), bars: 10), [Float](repeating: 0.06, count: 10))
        let url = try makeTempDir("wf").appendingPathComponent("a.wav"); try writeTestWAV(url, seconds: 1)
        let r = try XCTUnwrap(WaveformPeaks.compute(url: url)); XCTAssertEqual(r.seconds, 1, accuracy: 0.01)
        XCTAssertNil(WaveformPeaks.compute(url: URL(fileURLWithPath: "/no/existe.wav")))
    }
}
