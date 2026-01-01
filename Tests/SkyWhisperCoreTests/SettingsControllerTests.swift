import XCTest
@testable import SkyWhisperCore

final class SettingsControllerTests: XCTestCase {
    private func file(_ obj: [String: Any]) throws -> URL {
        let dir = try makeTempDir("settings")
        let url = dir.appendingPathComponent("settings.json")
        try JSONSerialization.data(withJSONObject: obj).write(to: url)
        return url
    }

    /// Un archivo del tamaño del de un usuario (44 reemplazos, 61 palabras) con claves que este código no conoce, a tres niveles.
    private func bigFile() throws -> URL {
        let reps: [[String: Any]] = (0..<44).map { ["id": "00000000-0000-0000-0000-\(String(format: "%012d", $0))", "original": "o\($0)", "with": "w\($0)", "extra": "x\($0)"] }
        return try file([
            "version": 1, "futuro": ["a": 1],
            "mode": ["language": "es", "cleanupEnabled": true, "cleanupPrompt": "", "marca": "m"],
            "dictionary": ["vocabulary": (0..<61).map { "palabra\($0)" }, "replacements": reps, "nota": "n"],
            "hotkey": ["keyCode": 54, "deviceMask": 16],
            "migration": ["importedCleanupPrompt": "la importada", "origen": "wm"],
        ])
    }

    func testWritingKeepsRepsWordsAndUnknownKeys() throws {
        let url = try bigFile()
        let c = SettingsController(url: url)
        XCTAssertEqual(c.settings.replacements.count, 44); XCTAssertEqual(c.settings.vocabulary.count, 61)
        try c.update { $0.cleanupEnabled = false }
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let dict = try XCTUnwrap(root["dictionary"] as? [String: Any])
        let reps = try XCTUnwrap(dict["replacements"] as? [[String: Any]])
        XCTAssertEqual(reps.count, 44); XCTAssertEqual((dict["vocabulary"] as? [String])?.count, 61)
        XCTAssertEqual(reps[3]["extra"] as? String, "x3", "las claves desconocidas de una sustitución sobreviven")
        XCTAssertEqual(dict["nota"] as? String, "n")
        XCTAssertEqual((root["futuro"] as? [String: Any])?["a"] as? Int, 1)
        XCTAssertEqual((root["mode"] as? [String: Any])?["marca"] as? String, "m")
        XCTAssertEqual((root["mode"] as? [String: Any])?["cleanupEnabled"] as? Bool, false)
        XCTAssertEqual((root["migration"] as? [String: Any])?["origen"] as? String, "wm")
        XCTAssertEqual((root["hotkey"] as? [String: Any])?["keyCode"] as? Int, 54, "la tecla del usuario no se pierde")
        XCTAssertEqual(c.settings.importedCleanupPrompt, "la importada")
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    /// Control −: el guardado antiguo (`save`, que reconstruye todo desde la estructura) SÍ pierde lo desconocido: la prueba lo detecta.
    func testControlNegative_plainSaveLosesUnknownKeys() throws {
        let url = try bigFile()
        let s = SettingsStore.load(from: url).settings
        try SettingsStore.save(s, to: url)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertNil(root["futuro"])
    }

    func testReplacementWithoutIdGetsOne() throws {
        let c = SettingsController(url: try makeTempDir("s2").appendingPathComponent("settings.json"))
        try c.update { $0.replacements.append(Replacement(id: "", original: "a", with: "b")) }
        XCTAssertFalse(c.settings.replacements[0].id.isEmpty)
        let again = SettingsStore.load(from: c.url)
        XCTAssertEqual(again.issues, []); XCTAssertEqual(again.settings.replacements.count, 1)
    }

    func testSubscribersAreToldAndCanCancel() throws {
        let c = SettingsController(url: try makeTempDir("s3").appendingPathComponent("settings.json"))
        var seen: [String] = []
        let sub = c.subscribe { seen.append($0.language) }
        try c.update { $0.language = "es" }
        try c.update { $0.language = "es" }          // sin cambio: no avisa ni escribe
        try c.update { $0.language = "it" }
        sub.cancel()
        try c.update { $0.language = "en" }
        XCTAssertEqual(seen, ["es", "it"])
    }

    func testFailedWriteLeavesLiveSettingsAlone() throws {
        let c = SettingsController(url: URL(fileURLWithPath: "/proc-no-existe/x/settings.json"))
        var told = false; _ = c.subscribe { _ in told = true }
        XCTAssertThrowsError(try c.update { $0.language = "es" })
        XCTAssertEqual(c.settings.language, "auto"); XCTAssertFalse(told)
    }

    func testUnreadableFileIsSetAsideNotLost() throws {
        let dir = try makeTempDir("s4"); let url = dir.appendingPathComponent("settings.json")
        try Data("{esto no es json".utf8).write(to: url)
        let c = SettingsController(url: url)
        XCTAssertEqual(c.issues, [.unreadable])
        try c.update { $0.language = "es" }
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("settings.json.ilegible")), "{esto no es json")
    }

    /// El siguiente dictado usa lo nuevo sin reiniciar: añadir un reemplazo cambia el texto pegado y borrarlo lo devuelve.
    func testNextDictationUsesNewReplacementWithoutRestart() throws {
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["hola brisal", "hola brisal", "hola brisal"]))
        let c = SettingsController(url: rig.paths.settings)
        let sub = c.subscribe { SettingsApplier.apply($0, to: rig.controller, cleaner: nil, cleanerAvailable: false) }
        defer { sub.cancel() }
        func dictate() { rig.down(); rig.wait(0.5); rig.up(); rig.settle() }
        dictate()
        let r = Replacement(original: "brisal", with: "Brisal Studio")
        try c.update { $0.replacements.append(r) }
        dictate()
        try c.update { $0.replacements.removeAll { $0.id == r.id } }
        dictate()
        XCTAssertEqual(rig.sink.inserted, ["hola brisal", "hola Brisal Studio", "hola brisal"])
    }

    /// Control −: sin suscribir el aplicador (sin la recarga de ajustes) el dictado no cambia.
    func testControlNegative_withoutApplierNothingChanges() throws {
        let rig = try GestureRig(transcriber: FakeTranscriber(texts: ["hola brisal"]))
        let c = SettingsController(url: rig.paths.settings)
        try c.update { $0.replacements.append(Replacement(original: "brisal", with: "Brisal Studio")) }
        rig.down(); rig.wait(0.5); rig.up(); rig.settle()
        XCTAssertEqual(rig.sink.inserted, ["hola brisal"])
    }

    func testEffectiveInstructionFallsBackToFactory() {
        var s = Settings(); s.cleanupPrompt = "  \n"
        XCTAssertEqual(SettingsApplier.effectiveInstruction(s), CleanupInstruction.default)
        s.cleanupPrompt = "la mía"
        XCTAssertEqual(SettingsApplier.effectiveInstruction(s), "la mía")
    }
}
