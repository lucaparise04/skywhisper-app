import Foundation
import XCTest
@testable import SkyWhisperCore

/// Lo que el usuario ve: los avisos de datos y lo que dice el dictado cuando el portapapeles era demasiado grande.
final class DataNoticesTests: XCTestCase {
    func testNoticeCenterPostReplaceResolveAndDismiss() {
        let c = NoticeCenter()
        var seen: [[String]] = []
        let sub = c.observe { seen.append($0.map(\.message)) }; defer { sub.cancel() }
        c.post(key: "k", "uno"); c.post(key: "k", "uno")                  // el mismo aviso no se repite
        c.post(key: "k", "dos")                                           // misma clave: sustituye, no apila
        c.post(key: "otro", level: .info, "tres")
        XCTAssertEqual(c.items.map(\.message), ["dos", "tres"])
        XCTAssertEqual(seen.count, 3, "solo avisa cuando algo cambia")
        c.dismiss(key: "k")                                               // El usuario lo cierra
        c.post(key: "k", "dos")                                           // la causa sigue: no vuelve a salir igual…
        XCTAssertEqual(c.items.map(\.message), ["tres"])
        c.post(key: "k", "dos, y además otra cosa")                       // …pero si cambia, sí
        XCTAssertEqual(c.items.map(\.message), ["tres", "dos, y además otra cosa"])
        c.resolve(key: "k"); c.post(key: "k", "dos")                      // resuelta la causa, el aviso futuro vuelve a salir
        XCTAssertTrue(c.items.contains { $0.message == "dos" })
    }

    func testDictationSaysWhyWhenClipboardWasTooBig() throws {
        let dir = try makeTempDir("safen"); defer { try? FileManager.default.removeItem(at: dir) }
        let paths = AppPaths(root: dir); try paths.ensureDirectories()
        let history = try HistoryStore(url: paths.history, reserveBytes: testReserveBytes)
        let sink = FakeSink(); sink.outcome = .clipboardTooLarge
        let rec = StateRecorder()
        let c = DictationController(paths: paths, history: history, transcriber: FakeTranscriber(texts: ["texto"]), sink: sink, makeSource: { FakeAudioSource() })
        c.observer = rec
        c.perform(.startCapture, at: SystemClock().now); Thread.sleep(forTimeInterval: 0.1); c.perform(.stopAndTranscribe, at: SystemClock().now)
        _ = c.waitIdle(timeout: 10)
        let msgs = rec.snapshot.compactMap { s -> String? in if case .error(let m) = s { return m } else { return nil } }
        XCTAssertEqual(msgs.count, 1); XCTAssertTrue(msgs[0].contains("portapapeles es demasiado grande"), "el usuario ve por qué no se pegó: \(msgs)")
        let row = try XCTUnwrap(try history.page(limit: 1, filter: .library).rows.first)
        XCTAssertEqual(row.result, "texto", "el dictado NO se pierde: queda en la Biblioteca")
        XCTAssertEqual(row.pasteOutcome, "clipboard_too_large")
    }

    /// `reload()` con el archivo ilegible no cambia lo vivo por valores de fábrica.
    func testReloadOfUnreadableFileKeepsLiveSettings() throws {
        let dir = try makeTempDir("safen"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        let c = SettingsController(url: url)
        try c.update { $0.vocabulary = ["a", "b"] }
        try Data("{roto".utf8).write(to: url)
        c.reload()
        XCTAssertEqual(c.settings.vocabulary, ["a", "b"])
    }
}
