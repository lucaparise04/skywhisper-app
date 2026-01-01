import XCTest
@testable import SkyWhisperCore

final class HistoryStoreTests: XCTestCase {
    func testInsertFetchRoundTripWithNewColumns() throws {
        let dir = try makeTempDir("hist"); defer { try? FileManager.default.removeItem(at: dir) }
        let h = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes)
        let when = Date(timeIntervalSince1970: 1_800_000_000.123)
        let row = RecordingRow(id: "abc", createdAt: when, durationMs: 9_500, modelName: "whisper-large-v3-turbo",
                               processingMs: 640, language: "es", rawResult: "hola mundo cruel", result: "Hola mundo cruel",
                               audioPath: "recordings/1/output.wav", source: "bench", cleanupOutcome: "rules",
                               pasteOutcome: "pasted", timingsJson: Timings(engine: 640).json())
        try h.insert(row)
        let back = try XCTUnwrap(try h.fetch(id: "abc"))
        XCTAssertEqual(back.rawResult, "hola mundo cruel"); XCTAssertEqual(back.result, "Hola mundo cruel")
        XCTAssertEqual(back.wordCount, 3); XCTAssertEqual(back.source, "bench")
        XCTAssertEqual(back.cleanupOutcome, "rules"); XCTAssertEqual(back.pasteOutcome, "pasted")
        XCTAssertEqual(back.processingMs, 640); XCTAssertNil(back.llmResult)
        XCTAssertEqual(back.createdAt.timeIntervalSince1970, when.timeIntervalSince1970, accuracy: 0.002)
    }

    func testFullTextSearchWithPorterStemming() throws {
        let dir = try makeTempDir("fts"); defer { try? FileManager.default.removeItem(at: dir) }
        let h = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes)
        try h.insert(RecordingRow(id: "1", durationMs: 1, modelName: "m", rawResult: "estamos corriendo muy rápido"))
        try h.insert(RecordingRow(id: "2", durationMs: 1, modelName: "m", rawResult: "las reservas de la clínica"))
        XCTAssertEqual(try h.search("reservas").map(\.id), ["2"])
        // Porter: «running» y «run» comparten raíz (control de que es FTS5 con porter y no un LIKE).
        try h.insert(RecordingRow(id: "3", durationMs: 1, modelName: "m", rawResult: "he estado running"))
        XCTAssertEqual(try h.search("run").map(\.id), ["3"])
        XCTAssertEqual(try h.search("inexistentepalabra"), [])
    }

    func testDeleteRemovesFtsRow() throws {
        let dir = try makeTempDir("del"); defer { try? FileManager.default.removeItem(at: dir) }
        let h = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes)
        try h.insert(RecordingRow(id: "1", durationMs: 1, modelName: "m", rawResult: "uno dos"))
        XCTAssertEqual(try h.ftsCount(), 1)
        try h.delete(id: "1")
        XCTAssertEqual(try h.count(), 0); XCTAssertEqual(try h.ftsCount(), 0)
    }

    func testMigrationSetsUserVersionAndReopenKeepsData() throws {
        let dir = try makeTempDir("mig"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("history.sqlite")
        do {
            let h = try HistoryStore(url: url, reserveBytes: testReserveBytes)
            XCTAssertEqual(try h.userVersion(), 1)
            try h.insert(RecordingRow(id: "x", durationMs: 1, modelName: "m", rawResult: "persistente"))
        }
        let h2 = try HistoryStore(url: url, reserveBytes: testReserveBytes)
        XCTAssertEqual(try h2.count(), 1)
        let mode = (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber).intValue
        XCTAssertEqual(mode & 0o777, 0o600)
    }

    func testRefusesNewerSchema() throws {
        let dir = try makeTempDir("new"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("history.sqlite")
        _ = try HistoryStore(url: url, reserveBytes: testReserveBytes)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        p.arguments = [url.path, "PRAGMA user_version=99"]; try p.run(); p.waitUntilExit()
        XCTAssertThrowsError(try HistoryStore(url: url, reserveBytes: testReserveBytes)) { e in
            guard case HistoryError.newerSchema(99) = e else { return XCTFail("\(e)") }
        }
    }

    func testDuplicateIdIsRejected() throws {
        let dir = try makeTempDir("dup"); defer { try? FileManager.default.removeItem(at: dir) }
        let h = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes)
        try h.insert(RecordingRow(id: "1", durationMs: 1, modelName: "m", rawResult: "a"))
        XCTAssertThrowsError(try h.insert(RecordingRow(id: "1", durationMs: 1, modelName: "m", rawResult: "b")))
    }
}
