import XCTest
@testable import SkyWhisperCore

/// W2 · escribir un ajuste desde un apartado conserva el diccionario y las claves que el código no conoce (cadena real: modelo →
/// SettingsAccess → SettingsController → archivo). Archivo inventado del tamaño del de un usuario: 44 reemplazos y 61 palabras.
final class WindowSettingsPersistenceTests: XCTestCase {
    private func bigFile() throws -> URL {
        let url = try makeTempDir("persist").appendingPathComponent("settings.json")
        let reps: [[String: Any]] = (1...44).map { ["id": "id-\($0)", "original": "dice \($0)", "with": "escribe \($0)", "nota": "clave desconocida \($0)"] }
        let root: [String: Any] = [
            "version": 1,
            "mode": ["key": "default", "name": "Default", "route": "local", "language": "auto", "cleanupEnabled": true, "cleanupPrompt": "", "autocapitalize": false, "claveRara": 7],
            "dictionary": ["vocabulary": (1...61).map { "palabra\($0)" }, "replacements": reps, "otraClave": ["a": 1]],
            "hotkey": ["keyCode": 54, "deviceMask": 16],
            "migration": ["importedCleanupPrompt": "Instrucción inventada importada", "sources": ["mini", "air"], "date": "2026-12-15"],
            "claveDeOtraFase": ["x": [1, 2, 3]],
        ]
        try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]).write(to: url)
        return url
    }

    private func assertIntact(_ url: URL, vocab: Int = 61, reps: Int = 44, file: StaticString = #filePath, line: UInt = #line) throws {
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any], file: file, line: line)
        let dict = try XCTUnwrap(obj["dictionary"] as? [String: Any], file: file, line: line)
        XCTAssertEqual((dict["vocabulary"] as? [Any])?.count, vocab, "palabras", file: file, line: line)
        XCTAssertEqual((dict["replacements"] as? [Any])?.count, reps, "reemplazos", file: file, line: line)
        XCTAssertNotNil(dict["otraClave"], "clave desconocida dentro de dictionary", file: file, line: line)
        XCTAssertNotNil(obj["claveDeOtraFase"], "clave desconocida de primer nivel", file: file, line: line)
        XCTAssertEqual((obj["mode"] as? [String: Any])?["claveRara"] as? Int, 7, "clave desconocida dentro de mode", file: file, line: line)
        XCTAssertEqual((obj["migration"] as? [String: Any])?["importedCleanupPrompt"] as? String, "Instrucción inventada importada", file: file, line: line)
        let r = (dict["replacements"] as? [[String: Any]]) ?? []
        XCTAssertTrue(r.allSatisfy { ($0["id"] as? String)?.isEmpty == false }, "ninguna sustitución sin id", file: file, line: line)
    }

    func testChangingTheHotkeyKeepsDictionaryAndUnknownKeys() throws {
        let url = try bigFile(); let controller = SettingsController(url: url)
        let p = PreferencesModel(settings: SettingsAccess(controller: controller), paths: AppPaths(root: url.deletingLastPathComponent()))
        p.choose(.rightOption)
        try assertIntact(url)
        XCTAssertEqual(SettingsStore.load(from: url).settings.hotkey, .rightOption)
        XCTAssertEqual(SettingsStore.load(from: url).settings.replacements.count, 44)
    }

    func testStyleChangesKeepDictionaryAndUnknownKeys() throws {
        let url = try bigFile(); let controller = SettingsController(url: url)
        let s = StyleModel(settings: SettingsAccess(controller: controller), importedPrompt: { controller.settings.importedCleanupPrompt }, saveDelay: 0.01)
        XCTAssertTrue(s.importedAvailable, "la instrucción importada guardada se ve desde Estilo")
        s.setCleanupEnabled(false); s.setLanguage("it"); s.edit("Mi instrucción"); s.flush()
        try assertIntact(url)
        let back = SettingsStore.load(from: url).settings
        XCTAssertFalse(back.cleanupEnabled); XCTAssertEqual(back.language, "it"); XCTAssertEqual(back.cleanupPrompt, "Mi instrucción")
    }

    func testDictionaryEditsKeepUnknownKeysAndTheRestOfTheEntries() throws {
        let url = try bigFile(); let controller = SettingsController(url: url)
        let d = DictionaryModel(settings: SettingsAccess(controller: controller))
        XCTAssertEqual(d.vocabulary.count, 61); XCTAssertEqual(d.replacements.count, 44)
        XCTAssertNil(d.addWord("Quintarolo")); XCTAssertNil(d.addReplacement(original: "tras mare", with: "Trasmare"))
        try assertIntact(url, vocab: 62, reps: 45)
        d.deleteReplacement(id: "id-3"); d.undo()
        try assertIntact(url, vocab: 62, reps: 45)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let reps = ((obj["dictionary"] as? [String: Any])?["replacements"] as? [[String: Any]]) ?? []
        XCTAssertEqual(reps.first { $0["id"] as? String == "id-7" }?["nota"] as? String, "clave desconocida 7", "una sustitución conserva sus claves propias")
    }

    /// Control −: el escritor antiguo (`SettingsStore.save`) pierde lo que no conoce; la prueba de arriba lo detectaría.
    func testNegativeControl_theOldWriterWouldLoseUnknownKeys() throws {
        let url = try bigFile()
        var s = SettingsStore.load(from: url).settings; s.hotkey = .rightOption
        try SettingsStore.save(s, to: url)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]); XCTAssertNil(obj["claveDeOtraFase"], "el escritor antiguo la pierde")
    }
}
