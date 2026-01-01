import XCTest
import SkyWhisperCore
@testable import SkyWhisperInstall

final class UninstallModelTests: XCTestCase {
    private func model(_ h: House, env: UninstallEnvironment? = nil, reset: @escaping (Bool) -> PermissionReset = { $0 ? .simulate : .skip }) -> UninstallModel {
        UninstallModel(makeUninstaller: { Uninstaller(env: env ?? h.env(), loginItem: nil, clearDefaults: { _ in }) }, permissionMode: reset, work: nil)
    }

    func testTheDialogShowsThePlanBeforeRemovingAnythingAndKeepsDictationsByDefault() throws {
        let h = try House(); defer { h.cleanup() }
        let before = h.list()
        let m = model(h)
        XCTAssertTrue(m.keepDictations, "«conservar mis dictados» viene marcada")
        m.begin()
        XCTAssertEqual(m.phase, .reviewing)
        XCTAssertEqual(m.plan?.item(.models)?.bytes, 7 * 4096)
        XCTAssertEqual(m.plan?.item(.dictations)?.present, false)
        m.keepDictations = false
        XCTAssertEqual(m.plan?.item(.dictations)?.present, true, "al desmarcar, los dictados entran en la lista")
        XCTAssertEqual(h.list(), before, "enseñar la lista no quita nada")
        m.cancel(); XCTAssertEqual(h.list(), before); XCTAssertEqual(m.phase, .idle)
    }

    func testRemoveEverythingRunsOnceAndFinishes() throws {
        let h = try House(); defer { h.cleanup() }
        let m = model(h); var closed = 0; m.onFinished = { closed += 1 }
        m.begin(); m.removeEverything()
        XCTAssertEqual(m.phase, .finished(modelsOnly: false, trashFailed: false, failedCount: 0)); XCTAssertEqual(closed, 1)
        m.removeEverything(); XCTAssertEqual(closed, 1, "no se repite")
    }

    func testRemoveOnlyTheModelsKeepsTheRest() throws {
        let h = try House(); defer { h.cleanup() }
        let m = model(h); m.begin(); m.removeModelsOnly()
        XCTAssertEqual(m.phase, .finished(modelsOnly: true, trashFailed: false, failedCount: 0))
        XCTAssertTrue(h.list().contains("Library/Application Support/SkyWhisper/settings.json"))
        XCTAssertFalse(h.list().contains { $0.contains("/Models/") })
    }

    func testARefusalIsShownAndNothingIsRemoved() throws {
        let h = try House(); defer { h.cleanup() }
        var env = h.env(); env.house = nil
        let before = h.list()
        let m = model(h, env: env); m.begin(); m.removeEverything()
        XCTAssertEqual(m.phase, .refused("sin_casa")); XCTAssertEqual(h.list(), before)
    }

    func testTheModelsRowSaysWhatIsDownloadedAndHowMuch() throws {
        let h = try House(); defer { h.cleanup() }
        let models = h.data.appendingPathComponent("Models")
        L10n.withLanguage("es") {
            let row = ModelsRowModel(modelsRoot: models, probe: { (voice: true, cleanup: true) }); row.refresh()
            XCTAssertEqual(row.state, .both); XCTAssertEqual(row.bytes, 7 * 4096); XCTAssertTrue(row.summary.hasPrefix("Voz y limpieza listas"), row.summary)
            let v = ModelsRowModel(modelsRoot: models, probe: { (voice: true, cleanup: false) }); v.refresh(); XCTAssertEqual(v.state, .voiceOnly)
            let p = ModelsRowModel(modelsRoot: models, probe: { (voice: false, cleanup: false) }); p.refresh(); XCTAssertEqual(p.state, .partial)
            let n = ModelsRowModel(modelsRoot: h.root.appendingPathComponent("nada"), probe: { nil }); n.refresh(); XCTAssertEqual(n.state, .none)
            XCTAssertEqual(n.summary, "Sin modelos bajados")
        }
    }

    func testSizesAreWrittenInTheLanguageOfTheInterface() {
        L10n.withLanguage("es") { XCTAssertEqual(UninstallFormat.size(3_890_000_000), "3,9 GB"); XCTAssertEqual(UninstallFormat.size(45_000_000), "45 MB") }
        L10n.withLanguage("en") { XCTAssertEqual(UninstallFormat.size(3_890_000_000), "3.9 GB") }
        L10n.withLanguage("it") { XCTAssertEqual(UninstallFormat.size(3_890_000_000), "3,9 GB") }
    }

    func testEveryTextOfTheDialogExistsInSpanishItalianAndEnglish() {
        let keys = ["uninstall.models.title", "uninstall.models.subtitle", "uninstall.models.both", "uninstall.models.voiceOnly", "uninstall.models.partial", "uninstall.models.none",
                    "uninstall.row.title", "uninstall.row.subtitle", "uninstall.button", "uninstall.dialog.title", "uninstall.dialog.intro",
                    "uninstall.keep.title", "uninstall.keep.help", "uninstall.permissions.note", "uninstall.permissions.reset", "uninstall.action.models", "uninstall.action.all",
                    "uninstall.working", "uninstall.done.all", "uninstall.done.models", "uninstall.done.trashFailed", "uninstall.done.failed", "uninstall.refused", "uninstall.close"]
            + UninstallKind.allCases.map { "uninstall.item.\($0.rawValue)" }
        for lang in ["es", "it", "en"] { L10n.withLanguage(lang) { for k in keys { XCTAssertFalse(L(k).hasPrefix("⟦"), "\(lang): falta \(k)") } } }
    }
}
