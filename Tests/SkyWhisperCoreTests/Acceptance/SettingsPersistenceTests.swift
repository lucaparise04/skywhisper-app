import XCTest
@testable import SkyWhisperCore

/// Ajustes: lo que el usuario cambia en pantalla tiene que seguir ahí tras cerrar y abrir la app (controlador real → archivo → controlador nuevo).
final class SettingsPersistenceTests: XCTestCase {
    /// Archivo inventado con la forma del del usuario de hoy (sin los campos de F3a/F3b): 44 reemplazos, 61 palabras, tecla, instrucción.
    private func todayFile() throws -> URL {
        let url = try makeTempDir("accepts").appendingPathComponent("settings.json")
        let reps: [[String: Any]] = (1...44).map { ["id": "id-\($0)", "original": "dice \($0)", "with": "escribe \($0)"] }
        let root: [String: Any] = [
            "version": 1,
            "mode": ["key": "default", "name": "Default", "route": "local", "language": "auto", "cleanupEnabled": true, "cleanupPrompt": "Instrucción inventada de limpieza", "autocapitalize": false],
            "dictionary": ["vocabulary": (1...61).map { "palabra\($0)" }, "replacements": reps],
            "hotkey": ["keyCode": 54, "deviceMask": 16],
            "migration": ["importedCleanupPrompt": "Instrucción inventada importada"],
        ]
        try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]).write(to: url)
        return url
    }

    func testTodayFileLoadsWithoutLosingAnything() throws {
        let url = try todayFile()
        let c = SettingsController(url: url)
        XCTAssertEqual(c.settings.replacements.count, 44); XCTAssertEqual(c.settings.vocabulary.count, 61)
        XCTAssertEqual(c.settings.hotkey, HotkeySetting(keyCode: 54, deviceMask: 16))
        XCTAssertEqual(c.settings.cleanupPrompt, "Instrucción inventada de limpieza")
        XCTAssertFalse(c.settings.privateMode); XCTAssertTrue(c.settings.readAppContext); XCTAssertTrue(c.settings.voiceShortcuts.isEmpty)
        XCTAssertTrue(c.issues.isEmpty, "\(c.issues)")
        try c.update { $0.sounds.enabled = true }
        let back = SettingsController(url: url)
        XCTAssertEqual(back.settings.replacements.count, 44); XCTAssertEqual(back.settings.vocabulary.count, 61)
        XCTAssertEqual(back.settings.cleanupPrompt, "Instrucción inventada de limpieza"); XCTAssertEqual(back.settings.hotkey.keyCode, 54)
    }

    /// El modo privado que el usuario enciende tiene que seguir encendido al volver a abrir la app.
    func testPrivateModeSurvivesRestart() throws {
        let url = try todayFile()
        let c = SettingsController(url: url)
        try c.update { $0.privateMode = true }
        XCTAssertTrue(c.settings.privateMode, "en memoria")
        let back = SettingsController(url: url)
        XCTAssertTrue(back.settings.privateMode, "tras reiniciar (leído del archivo)")
        // control +: un ajuste que sí se escribe sí vuelve
        try c.update { $0.sounds.enabled = true }
        XCTAssertTrue(SettingsController(url: url).settings.sounds.enabled, "control +")
    }

    func testReadContextOffSurvivesRestart() throws {
        let url = try todayFile(); let c = SettingsController(url: url)
        try c.update { $0.readAppContext = false }
        XCTAssertFalse(SettingsController(url: url).settings.readAppContext)
    }

    func testCategoryStylesSurviveRestart() throws {
        let url = try todayFile(); let c = SettingsController(url: url)
        try c.update { $0.categoryPrompts = ["email": "Saluda."]; $0.categoryEndings = ["email": StyleEnding.allCases.first(where: { _ in true })!.rawValue] }
        let b = SettingsController(url: url).settings
        XCTAssertEqual(b.categoryPrompts, ["email": "Saluda."], "instrucciones por app")
        XCTAssertFalse(b.categoryEndings.isEmpty, "finales por app")
    }

    func testVoiceShortcutsAndPasteLastSurviveRestart() throws {
        let url = try todayFile(); let c = SettingsController(url: url)
        try c.update { $0.voiceShortcuts = [VoiceShortcut(id: "a", trigger: "mi firma", expansion: "Un saludo,\nAna")]; $0.pasteLast = PasteLastSetting(enabled: false, key: ShortcutKey(keyCode: 0, mods: [.control, .option])) }
        let b = SettingsController(url: url).settings
        XCTAssertEqual(b.voiceShortcuts.map(\.expansion), ["Un saludo,\nAna"]); XCTAssertFalse(b.pasteLast.enabled)
        XCTAssertEqual(b.pasteLast.key, ShortcutKey(keyCode: 0, mods: [.control, .option]))
    }

    /// Un número enorme en el archivo no debe tumbar la app al arrancar.
    func testHugeNumberDoesNotCrash() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ACCEPT_CRASH"] == "1", "mata el proceso de pruebas entero: solo con ACCEPT_CRASH=1")
        let url = try makeTempDir("accepthuge").appendingPathComponent("settings.json")
        try Data(#"{"version":1,"hotkey":{"keyCode":1e30,"deviceMask":64},"engine":{"restartMax":1e300}}"#.utf8).write(to: url)
        let c = SettingsController(url: url)      // si Int(1e30) revienta, la prueba entera muere aquí
        XCTAssertEqual(c.settings.hotkey.deviceMask, 64)
    }
}
