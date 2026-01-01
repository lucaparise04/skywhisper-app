import Foundation
import XCTest
@testable import SkyWhisperCore

/// F2 · Idiomas: «Mis idiomas» (ajustes, modelo de Estilo, petición al motor), la etiqueta de la Biblioteca y el arreglo del SIGPIPE.
final class LanguagesTests: XCTestCase {
    private func launch(_ mode: String, state: URL) -> EngineLaunch {
        EngineLaunch(executable: URL(fileURLWithPath: "/usr/bin/python3"),
                     arguments: [DeadlineHarness.root.appendingPathComponent("Tests/Fixtures/languages_engine.py").path, "--mode", mode], environment: ["F2_STATE": state.path])
    }
    private func requests(_ state: URL) -> [[String: Any]] {
        ((try? String(contentsOf: state.appendingPathComponent("req.log"), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
    private func wav() throws -> URL { let u = try makeTempDir("f2wav").appendingPathComponent("a.wav"); try writeTestWAV(u, seconds: 0.5); return u }

    // MARK: SIGPIPE

    /// Escribir a un ayudante que ya cerró su entrada es un error normal (`died`), no la señal 13 que mata la app. *Control −:* sin el arreglo
    /// (`F_SETNOSIGPIPE` en la tubería), este mismo proceso de pruebas muere con la señal 13 y `swift test` no llega a terminar.
    func testSigpipe_writingToADeadHelperDoesNotKillTheApp() throws {
        let st = try makeTempDir("f2sig"), w = try wav()
        let c = EngineClient(launch: launch("close-stdin", state: st)); defer { c.shutdown() }
        try c.ensureRunning()
        Thread.sleep(forTimeInterval: 0.6)                       // el ayudante ya cerró su entrada
        XCTAssertThrowsError(try c.transcribe(wav: w, language: nil, bias: nil, timeout: 2)) { XCTAssertEqual($0 as? EngineError, .died) }
        // Y la app sigue viva y puede volver a intentarlo.
        XCTAssertThrowsError(try c.transcribe(wav: w, language: nil, bias: nil, timeout: 2))
    }

    // MARK: Mis idiomas → motor

    func testLanguagesTravelToTheEngineAndAMixedLanguageIsNeverImposed() throws {
        let st = try makeTempDir("f2lang"), w = try wav()
        let c = EngineClient(launch: launch("ok", state: st)); defer { c.shutdown() }
        _ = try c.hello(timeout: 5)
        _ = try c.transcribe(wav: w, language: nil, bias: nil, timeout: 5)
        XCTAssertNil(requests(st).last?["languages"], "sin ajuste, el motor usa los suyos")
        c.languages = ["es", "en"]
        let r = try c.transcribe(wav: w, language: nil, bias: nil, timeout: 5)
        XCTAssertEqual(requests(st).last?["languages"] as? [String], ["es", "en"])
        XCTAssertEqual(r.language, "es+en")                      // el motor informa la mezcla tal cual
        // La segunda escucha reenvía lo informado («es+it»): no se impone como idioma. *Control −:* uno solo sí se impone.
        _ = try c.transcribe(wav: w, language: "es+it", bias: nil, timeout: 5)
        XCTAssertNil(requests(st).last?["language"])
        _ = try c.transcribe(wav: w, language: "it", bias: nil, timeout: 5)
        XCTAssertEqual(requests(st).last?["language"] as? String, "it")
        c.languages = []                                         // vacío = los del motor
        XCTAssertNil(c.languages)
    }

    // MARK: ajustes y modelo de Estilo

    func testSettingsDefaultRoundTripAndBadList() throws {
        XCTAssertEqual(Settings().languages, ["es", "it", "en"])
        let dir = try makeTempDir("f2set"), url = dir.appendingPathComponent("settings.json")
        var s = Settings(); s.languages = ["es", "fr"]
        try SettingsStore.save(s, to: url)
        XCTAssertEqual(SettingsStore.load(from: url).settings.languages, ["es", "fr"])
        let bad = Data(#"{"version":1,"languages":[]}"#.utf8)
        let r = SettingsStore.parse(bad)
        XCTAssertEqual(r.settings.languages, ["es", "it", "en"]); XCTAssertTrue(r.issues.contains(.invalidField("languages")))
        XCTAssertEqual(SettingsStore.parse(Data(#"{"version":1}"#.utf8)).settings.languages, ["es", "it", "en"], "quien no toca nada no ve cambios")
    }

    func testStyleModelAddsRemovesAndKeepsAtLeastOne() {
        let (access, box) = SettingsAccess.inMemory(Settings())
        let m = StyleModel(settings: access)
        XCTAssertEqual(m.myLanguages, ["es", "it", "en"])
        m.removeLanguage("it")
        XCTAssertEqual(box.settings.languages, ["es", "en"]); XCTAssertEqual(m.myLanguages, ["es", "en"])
        m.addLanguage("fr")
        XCTAssertEqual(box.settings.languages, ["es", "en", "fr"])
        m.addLanguage("fr"); m.addLanguage("xx")                  // repetido o fuera de la lista: nada
        XCTAssertEqual(box.settings.languages, ["es", "en", "fr"])
        m.removeLanguage("en"); m.removeLanguage("fr"); m.removeLanguage("es")      // el último no se quita
        XCTAssertEqual(box.settings.languages, ["es"])
        XCTAssertFalse(m.addableLanguages.contains("es")); XCTAssertTrue(m.addableLanguages.contains("it"))
    }

    func testChoosingLanguagesLeavesTheOldFixedSelectorOnAutomatic() {
        var s = Settings(); s.language = "es"
        let (access, box) = SettingsAccess.inMemory(s)
        let m = StyleModel(settings: access)
        m.removeLanguage("en")
        XCTAssertEqual(box.settings.language, "auto")
    }

    // MARK: Biblioteca

    func testLibraryTagShowsCodesAndNeverInventsOne() {
        XCTAssertEqual(LibraryFormat.languageTag("es"), "es")
        XCTAssertEqual(LibraryFormat.languageTag("it"), "it")
        XCTAssertEqual(LibraryFormat.languageTag("es+it"), "es + it")
        XCTAssertEqual(LibraryFormat.languageTag("it-IT"), "it")
        L10n.withLanguage("es") {
            XCTAssertEqual(LibraryFormat.languageTag(nil), "Desconocido")
            XCTAssertEqual(LibraryFormat.languageTag(""), "Desconocido")
        }
        L10n.withLanguage("en") { XCTAssertEqual(LibraryFormat.languageTag(nil), "Unknown") }
    }

    // MARK: limpieza de un dictado mezclado

    func testCleanupGuardAcceptsEitherLanguageOfAMixedDictationAndNoOther() {
        let g = CleanupGuard()
        let input = "mañana revisamos el presupuesto domani mattina porto la macchina dal meccanico per il tagliando della revisione annuale"
        let out = "Mañana revisamos el presupuesto. Domani mattina porto la macchina dal meccanico per il tagliando della revisione annuale."
        XCTAssertTrue(g.check(input: input, output: out, expectedLanguage: "es+it").isAccept)
        // Control −: con un solo idioma esperado, el mismo texto limpio (dominado por el italiano) se rechaza por cambio de idioma.
        XCTAssertEqual(g.check(input: input, output: out, expectedLanguage: "es"), .reject(.languageChanged))
    }
}
