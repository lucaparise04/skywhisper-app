import XCTest
import SQLite3
@testable import SkyWhisperCore

final class NamesSettingsHistoryTests: XCTestCase {
    // MARK: settings.json

    func testSwitchesAreOnByDefaultAndExceptionsEmpty() {
        let s = Settings()
        XCTAssertTrue(s.fixNames); XCTAssertTrue(s.keepLast); XCTAssertTrue(s.nameExceptions.isEmpty)
        let loaded = SettingsStore.parse(Data("{\"version\":1}".utf8)).settings
        XCTAssertTrue(loaded.fixNames && loaded.keepLast, "un settings.json anterior arranca con las dos funciones puestas")
    }

    func testSwitchesAndExceptionsRoundTripAndKeepWhatTheCodeDoesNotKnow() throws {
        let url = try makeTempDir("setn").appendingPathComponent("settings.json")
        try Data("{\"version\":1,\"names\":{\"exceptions\":[\"x\"],\"learned\":[{\"a\":1}]},\"otraClave\":7}".utf8).write(to: url)
        let c = SettingsController(url: url)
        XCTAssertEqual(c.settings.nameExceptions, ["x"])
        try c.update { $0.fixNames = false; $0.keepLast = false; $0.addNameException(heard: "Versel") }
        let reread = SettingsStore.load(from: url)
        XCTAssertEqual(reread.issues, [])
        XCTAssertFalse(reread.settings.fixNames); XCTAssertFalse(reread.settings.keepLast)
        XCTAssertEqual(reread.settings.nameExceptions, ["x", "Versel"])
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(raw["otraClave"] as? Int, 7)
        let names = try XCTUnwrap(raw["names"] as? [String: Any])
        XCTAssertNotNil(names["learned"], "el sitio de lo aprendido sobrevive a una escritura")
    }

    func testABadValueIsReportedAndTheDefaultKept() {
        let r = SettingsStore.parse(Data("{\"style\":{\"fixNames\":\"si\"},\"names\":{\"exceptions\":3}}".utf8))
        XCTAssertTrue(r.settings.fixNames)
        XCTAssertTrue(r.issues.contains(.invalidField("style.fixNames"))); XCTAssertTrue(r.issues.contains(.invalidField("names.exceptions")))
    }

    // MARK: historial

    func testCorrectionsAreStoredInTheRowAndReadBack() throws {
        let h = try HistoryStore(url: try makeTempDir("hist").appendingPathComponent("h.sqlite"), reserveBytes: testReserveBytes)
        let items = [CorrectionItem(kind: .name, from: "Versel", to: "Vercel"), CorrectionItem(kind: .rectification, from: "a las seis, no,")]
        try h.insert(RecordingRow(id: "a", durationMs: 10, modelName: "m", rawResult: "x", correctionsJson: Corrections.encode(items)))
        try h.insert(RecordingRow(id: "b", durationMs: 10, modelName: "m", rawResult: "y"))
        XCTAssertEqual(Corrections.decode(try h.fetch(id: "a")?.correctionsJson), items)
        XCTAssertNil(try h.fetch(id: "b")?.correctionsJson)
        XCTAssertEqual(try h.userVersion(), HistoryStore.schemaVersion, "la columna nueva no sube la versión: una app anterior sigue abriendo el historial")
    }

    /// Un historial de antes (sin la columna) se abre, se completa solo y no pierde nada; abrirlo dos veces no falla.
    func testAnOlderHistoryGetsTheColumnAndKeepsItsRows() throws {
        let url = try makeTempDir("old").appendingPathComponent("h.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        sqlite3_exec(db, """
        CREATE TABLE recording(id TEXT PRIMARY KEY NOT NULL, createdAt DATETIME NOT NULL, durationMs INTEGER NOT NULL, route TEXT NOT NULL,
          modelName TEXT NOT NULL, processingMs INTEGER, language TEXT, rawResult TEXT NOT NULL, result TEXT NOT NULL, llmResult TEXT,
          wordCount INTEGER NOT NULL, audioPath TEXT, source TEXT NOT NULL DEFAULT 'dictation', cleanupOutcome TEXT, pasteOutcome TEXT, timingsJson TEXT);
        INSERT INTO recording VALUES('old','2026-01-01 00:00:00.000',100,'local','m',NULL,'es','hola','hola',NULL,1,NULL,'migrated',NULL,NULL,NULL);
        PRAGMA user_version = 1;
        """, nil, nil, nil)
        sqlite3_close(db)
        let ro = try HistoryStore(url: url, readOnly: true)
        XCTAssertEqual(try ro.fetch(id: "old")?.rawResult, "hola"); XCTAssertNil(try ro.fetch(id: "old")?.correctionsJson, "se lee sin la columna")
        let h = try HistoryStore(url: url, reserveBytes: testReserveBytes)
        XCTAssertEqual(try h.count(), 1)
        try h.insert(RecordingRow(id: "new", durationMs: 10, modelName: "m", rawResult: "z", correctionsJson: "[]"))
        XCTAssertEqual(try HistoryStore(url: url, reserveBytes: testReserveBytes).count(), 2)
        XCTAssertEqual(try h.fetch(id: "new")?.correctionsJson, "[]")
    }

    // MARK: Estilo

    func testStyleSwitchesPersist() throws {
        let (access, box) = SettingsAccess.inMemory()
        let m = StyleModel(settings: access)
        XCTAssertTrue(m.fixNames); XCTAssertTrue(m.keepLast)
        m.setFixNames(false); m.setKeepLast(false)
        XCTAssertFalse(box.settings.fixNames); XCTAssertFalse(box.settings.keepLast)
        XCTAssertFalse(StyleModel(settings: access).fixNames, "otra pantalla lo lee apagado")
    }
}
