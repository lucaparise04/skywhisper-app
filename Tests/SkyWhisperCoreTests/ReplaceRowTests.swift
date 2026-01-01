import XCTest
@testable import SkyWhisperCore

/// Al unir dos cambios, `replace` (Reintentar) tenía su propio INSERT sin `editedResult`: la corrección a mano se perdía en silencio.
final class ReplaceRowTests: XCTestCase {
    func testReplaceKeepsEveryField() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("skywhisper-test-replace-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        let h = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes)
        var r = RecordingRow(id: "x", durationMs: 1_000, modelName: "m", rawResult: "hola", audioPath: "recordings/x/output.wav")
        r.editedResult = "hola, corregido"; r.correctionsJson = "[]"; r.llmResult = "Hola."
        try h.insert(r); try h.replace(r)
        let back = try XCTUnwrap(try h.fetch(id: "x"))
        XCTAssertEqual(back.editedResult, r.editedResult); XCTAssertEqual(back.correctionsJson, r.correctionsJson); XCTAssertEqual(back.llmResult, r.llmResult)
        XCTAssertEqual(try h.count(), 1)
    }
}
