import XCTest
@testable import SkyWhisperCore

/// · «Corregir» en la Biblioteca: el texto corregido se guarda sin perder lo transcrito ni lo pegado, y la búsqueda lo ve.
final class CorrectionStoreTests: XCTestCase {
    private func store(_ name: String = "edit") throws -> (HistoryStore, URL) {
        let dir = try makeTempDir(name)
        let url = dir.appendingPathComponent("history.sqlite")
        return (try HistoryStore(url: url, reserveBytes: testReserveBytes), url)
    }

    func testSavedEditKeepsWhatWasSaidAndWhatWasPastedAndSearchFindsTheNewText() throws {
        let (h, _) = try store()
        try h.insert(RecordingRow(id: "1", durationMs: 1, modelName: "m", rawResult: "abre brisa montes hoy", result: "abre brisa montes hoy"))
        XCTAssertEqual(try h.search("BrisaMontes"), [])
        try h.saveEdit(id: "1", text: "abre BrisaMontes hoy")
        let row = try XCTUnwrap(try h.fetch(id: "1"))
        XCTAssertEqual(row.editedResult, "abre BrisaMontes hoy")
        XCTAssertEqual(row.rawResult, "abre brisa montes hoy", "lo transcrito no se pierde"); XCTAssertEqual(row.result, "abre brisa montes hoy", "lo pegado tampoco")
        XCTAssertEqual(try h.search("BrisaMontes").map(\.id), ["1"], "la búsqueda ve lo corregido")
        XCTAssertEqual(try h.ftsCount(), 1)
    }

    func testRevertingRestoresTheOriginalTextInTheRowAndTheSearch() throws {
        let (h, _) = try store("revert")
        try h.insert(RecordingRow(id: "1", durationMs: 1, modelName: "m", rawResult: "uno dos", result: "Uno dos.", llmResult: "Uno dos."))
        try h.saveEdit(id: "1", text: "Uno Quintarolo")
        try h.saveEdit(id: "1", text: nil)
        let row = try XCTUnwrap(try h.fetch(id: "1"))
        XCTAssertNil(row.editedResult)
        XCTAssertEqual(try h.search("Quintarolo"), []); XCTAssertEqual(try h.search("dos").map(\.id), ["1"])
    }

    func testSavingAnEditOfAMissingRowFails() throws {
        let (h, _) = try store("missing")
        XCTAssertThrowsError(try h.saveEdit(id: "no-existe", text: "x"))
    }

    /// Un historial de antes (sin la columna) se abre, se completa solo y no pierde filas; abrirlo dos veces no falla.
    func testOldHistoryWithoutTheColumnIsUpgradedOnOpen() throws {
        let (h, url) = try store("old")
        try h.insert(RecordingRow(id: "1", durationMs: 1, modelName: "m", rawResult: "hola"))
        try h.exec("ALTER TABLE recording DROP COLUMN editedResult")
        let a = try HistoryStore(url: url, reserveBytes: testReserveBytes); let b = try HistoryStore(url: url, reserveBytes: testReserveBytes)
        XCTAssertEqual(try a.fetch(id: "1")?.rawResult, "hola"); XCTAssertNil(try b.fetch(id: "1")?.editedResult)
        try b.saveEdit(id: "1", text: "hola Quintarolo")
        XCTAssertEqual(try a.fetch(id: "1")?.editedResult, "hola Quintarolo")
        XCTAssertEqual(try a.userVersion(), HistoryStore.schemaVersion, "no se sube el user_version: una app anterior sigue abriéndolo")
    }
}
