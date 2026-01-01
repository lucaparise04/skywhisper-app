import XCTest
@testable import SkyWhisperCore

final class SettingsTests: XCTestCase {
    private func parse(_ json: String) -> SettingsLoad { SettingsStore.parse(Data(json.utf8)) }

    func testToleratesOneBrokenReplacementAndKeepsTheRest() {
        // Una sustitución sin `id` no debe tirar todo el archivo. Aquí solo cae ella.
        let r = parse("""
        {"version":1,"mode":{"language":"es","cleanupEnabled":false},
         "dictionary":{"vocabulary":["alfa","beta"],
           "replacements":[
             {"id":"11111111-1111-1111-1111-111111111111","original":"uno","with":"1"},
             {"original":"sin id","with":"x"},
             {"id":"22222222-2222-2222-2222-222222222222","original":"dos","with":"2"}]}}
        """)
        XCTAssertEqual(r.settings.replacements.map(\.original), ["uno", "dos"])
        XCTAssertEqual(r.settings.language, "es")
        XCTAssertFalse(r.settings.cleanupEnabled)
        XCTAssertEqual(r.settings.vocabulary, ["alfa", "beta"])
        XCTAssertEqual(r.issues, [.replacementDropped(index: 1, reason: "missing_id")])
    }

    func testUnreadableFileFallsBackToDefaultsAndSaysSo() {
        let r = parse("{esto no es json")
        XCTAssertEqual(r.settings, Settings())
        XCTAssertEqual(r.issues, [.unreadable])
    }

    func testMissingFileGivesDefaults() throws {
        let r = SettingsStore.load(from: URL(fileURLWithPath: "/nonexistent/settings.json"))
        var factory = Settings(); factory.audioRetention = .days30        // instalación nueva (S1 B-3): lo único que difiere de `Settings()`
        XCTAssertEqual(r.settings, factory); XCTAssertEqual(r.issues, [.missingFile])
    }

    func testWrongTypesDropOnlyThatField() {
        let r = parse(#"{"version":1,"mode":{"language":5,"cleanupEnabled":true},"hotkey":"x"}"#)
        XCTAssertEqual(r.settings.language, "auto")             // por defecto
        XCTAssertTrue(r.settings.cleanupEnabled)
        XCTAssertTrue(r.issues.contains(.invalidField("mode.language")))
        XCTAssertTrue(r.issues.contains(.invalidField("hotkey")))
    }

    func testNewerVersionIsFlaggedButStillLoads() {
        let r = parse(#"{"version":9,"mode":{"language":"it"}}"#)
        XCTAssertEqual(r.settings.language, "it")
        XCTAssertEqual(r.issues, [.newerVersion(9)])
    }

    func testVocabularyNonStringIsDropped() {
        let r = parse(#"{"dictionary":{"vocabulary":["a",3,"b"]}}"#)
        XCTAssertEqual(r.settings.vocabulary, ["a", "b"])
        XCTAssertEqual(r.issues, [.vocabularyEntryDropped(index: 1)])
    }

    func testSaveNeverWritesReplacementWithoutId() throws {
        let dir = try makeTempDir("settings"); defer { try? FileManager.default.removeItem(at: dir) }
        var s = Settings()
        s.replacements = [Replacement(id: "", original: "hola", with: "adiós")]
        let url = dir.appendingPathComponent("settings.json")
        try SettingsStore.save(s, to: url)
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        let reps = (obj["dictionary"] as! [String: Any])["replacements"] as! [[String: Any]]
        XCTAssertEqual(reps.count, 1)
        XCTAssertFalse((reps[0]["id"] as! String).isEmpty)
        XCTAssertEqual(SettingsStore.load(from: url).issues, [])
    }

    func testRoundTripAndFileMode600() throws {
        let dir = try makeTempDir("settings2"); defer { try? FileManager.default.removeItem(at: dir) }
        var s = Settings()
        s.language = "es"; s.cleanupEnabled = false; s.vocabulary = ["Scalas"]
        s.replacements = [Replacement(original: "a", with: "b")]
        s.hotkey = HotkeySetting(keyCode: 54, deviceMask: 0x10)
        let url = dir.appendingPathComponent("settings.json")
        try SettingsStore.save(s, to: url)
        XCTAssertEqual(SettingsStore.load(from: url).settings, s)
        let mode = (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber).intValue
        XCTAssertEqual(mode & 0o777, 0o600)
    }

    func testDefaultHotkeyIsRightOption() {
        XCTAssertEqual(Settings().hotkey, HotkeySetting(keyCode: 61, deviceMask: 0x40))
    }
}
