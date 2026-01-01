import XCTest
@testable import SkyWhisperCore

/// · qué guarda lo aprendido y cómo se quita.
final class LearnedWordsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func learn(_ s: inout Settings, _ from: String, _ to: String) -> [LearnedEntry] { s.learn([Lesson(from: from, to: to)], lexicon: learningLexicon, now: now) }

    func testSavesTheWordAndTheReplacementMarkedAsLearnedWithDate() {
        var s = Settings()
        let got = learn(&s, "Quintarola", "Quintarolo")
        XCTAssertEqual(s.vocabulary, ["Quintarolo"])
        XCTAssertEqual(s.replacements.map { [$0.original, $0.with] }, [["Quintarola", "Quintarolo"]])
        XCTAssertEqual(got.count, 1); XCTAssertTrue(got[0].addedWord); XCTAssertEqual(got[0].date, now)
        XCTAssertEqual(got[0].replacementId, s.replacements[0].id)
        XCTAssertTrue(s.isLearned(word: "quintarolo")); XCTAssertTrue(s.isLearned(replacementId: s.replacements[0].id))
    }

    func testNoReplacementWhenTheBadFormIsARealWord() {
        var s = Settings()
        _ = learn(&s, "tail scale", "Tailscale")
        XCTAssertEqual(s.vocabulary, ["Tailscale"]); XCTAssertEqual(s.replacements.count, 0, "«tail scale» son palabras reales: no se reemplazan nunca")
    }

    func testNeverOverwritesNorDuplicatesWhatLucaPutByHand() {
        var s = Settings(); s.vocabulary = ["Quintarolo"]; s.replacements = [Replacement(id: "mio", original: "quintarola", with: "Quintarola Rossi")]
        let got = learn(&s, "Quintarola", "Quintarolo")
        XCTAssertEqual(got, [], "la palabra y el reemplazo ya estaban: no se aprende nada")
        XCTAssertEqual(s.vocabulary, ["Quintarolo"]); XCTAssertEqual(s.replacements, [Replacement(id: "mio", original: "quintarola", with: "Quintarola Rossi")], "no se pisa su reemplazo")
        XCTAssertFalse(s.isLearned(word: "Quintarolo"), "una palabra suya no se marca como aprendida")
        var again = Settings(); _ = learn(&again, "Hetsner", "Hetzner"); _ = learn(&again, "Hetsner", "Hetzner")
        XCTAssertEqual(again.vocabulary, ["Hetzner"]); XCTAssertEqual(again.replacements.count, 1); XCTAssertEqual(again.learned.count, 1, "repetir no duplica")
    }

    func testAHandWordStillGetsItsNewReplacementButIsNotMarkedAsLearnedWord() {
        var s = Settings(); s.vocabulary = ["Hetzner"]
        let got = learn(&s, "Hetsner", "Hetzner")
        XCTAssertEqual(s.vocabulary, ["Hetzner"]); XCTAssertEqual(s.replacements.count, 1)
        XCTAssertFalse(got[0].addedWord); XCTAssertFalse(s.isLearned(word: "Hetzner")); XCTAssertTrue(s.isLearned(replacementId: s.replacements[0].id))
    }

    func testUnlearnRemovesWordReplacementAndMarkAndItIsNotLearnedAgain() {
        var s = Settings(); s.vocabulary = ["mía"]
        _ = learn(&s, "Quintarola", "Quintarolo")
        let undo = s.unlearn(word: "Quintarolo")
        XCTAssertNotNil(undo)
        XCTAssertEqual(s.vocabulary, ["mía"]); XCTAssertEqual(s.replacements, []); XCTAssertEqual(s.learned, [])
        XCTAssertEqual(learn(&s, "Quintarola", "Quintarolo"), [], "quitada una, no la vuelve a aprender sola")
        XCTAssertEqual(s.vocabulary, ["mía"])
        s.restore(undo!)
        XCTAssertEqual(s.vocabulary, ["Quintarolo", "mía"], "vuelve a su sitio"); XCTAssertEqual(s.replacements.count, 1)
        XCTAssertTrue(s.isLearned(word: "Quintarolo")); XCTAssertEqual(s.learnedBlocked, [], "deshacer también desbloquea")
        XCTAssertEqual(learn(&s, "Quintarola", "Quintarolo"), [], "ya está: nada nuevo")
    }

    func testUnlearningAReplacementOnAHandWordBlocksOnlyThatPair() {
        var s = Settings(); s.vocabulary = ["Hetzner"]
        _ = learn(&s, "Hetsner", "Hetzner")
        _ = s.unlearn(replacementId: s.replacements[0].id)
        XCTAssertEqual(s.replacements, []); XCTAssertEqual(s.vocabulary, ["Hetzner"], "la palabra era suya: se queda")
        XCTAssertEqual(learn(&s, "Hetsner", "Hetzner"), [], "esa pareja no vuelve")
        XCTAssertEqual(learn(&s, "Hetzer", "Hetzner").count, 1, "otra forma mala sí")
    }

    func testSwitchOffLearnsNothing() {
        var s = Settings(); s.learnFromCorrections = false
        XCTAssertEqual(learn(&s, "Quintarola", "Quintarolo"), []); XCTAssertEqual(s.vocabulary, [])
    }

    // MARK: persistencia

    func testItSurvivesTheRoundTripAndKeepsUnknownKeys() throws {
        let dir = try makeTempDir("learned"); let url = dir.appendingPathComponent("settings.json")
        try JSONSerialization.data(withJSONObject: ["version": 1, "futuro": ["a": 1], "names": ["exceptions": ["x"], "otra": "z"]]).write(to: url)
        let c = SettingsController(url: url)
        XCTAssertTrue(c.settings.learnFromCorrections, "encendido de fábrica")
        try c.update { _ = $0.learn([Lesson(from: "Quintarola", to: "Quintarolo")], lexicon: learningLexicon, now: self.now) }
        try c.update { $0.learnFromCorrections = false }
        let back = SettingsController(url: url).settings
        XCTAssertEqual(back.learned, c.settings.learned); XCTAssertFalse(back.learnFromCorrections)
        XCTAssertEqual(back.nameExceptions, ["x"])
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual((root["names"] as? [String: Any])?["otra"] as? String, "z"); XCTAssertEqual((root["futuro"] as? [String: Any])?["a"] as? Int, 1)
    }

    func testAnEntryWithoutAWordIsDroppedNotFatal() {
        let data = try! JSONSerialization.data(withJSONObject: ["names": ["learned": [["word": "Bien", "date": "2026-12-16T10:00:00Z"], ["nada": 1]], "blocked": ["x"]]])
        let r = SettingsStore.parse(data)
        XCTAssertEqual(r.settings.learned.map(\.word), ["Bien"]); XCTAssertEqual(r.settings.learnedBlocked, ["x"]); XCTAssertEqual(r.issues, [])
    }
}
