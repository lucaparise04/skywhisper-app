import XCTest
@testable import SkyWhisperCore

/// Importación del diccionario de otra app de dictado: la unión de dos orígenes dentro de los ajustes. Todo con palabras inventadas.
final class DictionaryImportTests: XCTestCase {
    private func rep(_ o: String, _ w: String, id: String = UUID().uuidString) -> Replacement { Replacement(id: id, original: o, with: w) }

    private func settings(_ reps: [(String, String)], _ vocab: [String]) -> Settings {
        var s = Settings(); s.replacements = reps.map { rep($0.0, $0.1) }; s.vocabulary = vocab; return s
    }

    func testUnionKeepsBothSidesDedupesByKeyAndReportsConflicts() {
        let mini = settings([("Foo", "Bar"), ("solo mini", "M"), ("choque", "uno")], ["Alfa", "beta", "ALFA"])
        let air = settings([("foo ", "Bar"), ("solo air", "A"), ("CHOQUE", "dos")], ["beta", "gamma"])
        var base = Settings(); base.hotkey = HotkeySetting(keyCode: 54, deviceMask: 16)
        let (m, rpt) = DictionaryImport.merge(into: base, sources: [mini, air])
        XCTAssertEqual(m.replacements.count, 4); XCTAssertEqual(m.vocabulary, ["Alfa", "beta", "gamma"])
        XCTAssertEqual(rpt.addedReplacements, 4); XCTAssertEqual(rpt.skippedReplacements, 1); XCTAssertEqual(rpt.conflicts, 1)
        XCTAssertEqual(m.replacements.first { DictionaryImport.key($0.original) == "choque" }?.with, "uno", "gana la primera fuente, no se pisa")
        XCTAssertEqual(m.hotkey, base.hotkey, "la tecla del destino no se toca")
        XCTAssertTrue(DictionaryImport.diff(result: m, sources: [mini, air]).isEmpty)
    }

    func testImportIsRepeatableAndNeverOverwritesAnEdit() {
        let src = settings([("uno", "1"), ("dos", "2")], ["a", "b"])
        var (once, _) = DictionaryImport.merge(into: Settings(), sources: [src])
        once.replacements[0].with = "EDITADA"
        let (twice, rpt) = DictionaryImport.merge(into: once, sources: [src])
        XCTAssertEqual(twice, once, "la segunda corrida no añade ni pisa nada")
        XCTAssertEqual(rpt.addedReplacements + rpt.addedVocabulary, 0); XCTAssertEqual(rpt.conflicts, 1, "la editada se ve como conflicto, no se pisa")
    }

    func testDiffDetectsAMissingAndAnInventedEntry() {
        let src = settings([("uno", "1")], ["a", "b"])
        var (m, _) = DictionaryImport.merge(into: Settings(), sources: [src])
        m.vocabulary.removeLast(); m.replacements.append(rep("inventada", "x"))
        let d = DictionaryImport.diff(result: m, sources: [src])
        XCTAssertEqual(d.missingVocabulary, 1); XCTAssertEqual(d.extraReplacements, 1); XCTAssertFalse(d.isEmpty)
    }

    func testImportedFileRoundTripsWithIdsAndKeepsTheHotkey() throws {
        let dir = try makeTempDir("dict"); let url = dir.appendingPathComponent("settings.json")
        try Data(#"{"hotkey":{"keyCode":54,"deviceMask":16}}"#.utf8).write(to: url)
        let before = SettingsStore.load(from: url).settings
        let (m, _) = DictionaryImport.merge(into: before, sources: [settings([("x", "y")], ["t"])])
        try SettingsStore.save(m, to: url)
        let back = SettingsStore.load(from: url)
        XCTAssertEqual(back.settings.hotkey, HotkeySetting(keyCode: 54, deviceMask: 16)); XCTAssertEqual(back.settings.replacements.count, 1)
        XCTAssertTrue(back.issues.isEmpty); XCTAssertFalse(back.settings.replacements[0].id.isEmpty)
    }
}
