import Foundation
import XCTest
@testable import SkyWhisperCore
@testable import SkyWhisperInstall

/// La parte visible del importador: las fases de la pantalla, lo que se lee y cuándo, los textos en los tres idiomas. Sin ventanas ni teclas.
final class ImportModelTests: XCTestCase {
    let languages = ["es", "it", "en"]
    let all = ImportOptions(dictionary: true, cleanupPrompt: true, history: true, audios: true)

    func smallOrigin(rows: Int = 40) throws -> URL {
        var c = WhisperMaxFixture.Config(); c.rows = rows; c.audioRows = 8; c.emptyAudios = 1; c.orphanFolders = 2; c.checkpointed = true
        c.replacements = 5; c.vocabulary = 8; c.repeatedWords = 2
        let u = tempDir("modelo").appendingPathComponent("WhisperMax", isDirectory: true)
        _ = try WhisperMaxFixture.make(at: u, config: c)
        return u
    }
    func newDest() -> AppPaths { AppPaths(root: tempDir("destino").appendingPathComponent("SkyWhisper", isDirectory: true)) }
    /// Una instalación nueva (sin `settings.json`) arranca con 30 días de retención (S1 B-3) y solo entra el audio de ese plazo: las pruebas de
    /// audios escriben antes los ajustes con «siempre» (el caso de 30 días lo cubre `testFreshInstallOnlyTakesTheLastThirtyDaysOfAudio`).
    func keepAllAudio(_ p: AppPaths) -> AppPaths {
        try? FileManager.default.createDirectory(at: p.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? #"{"version":1,"audio":{"retention":"forever"}}"#.write(to: p.settings, atomically: true, encoding: .utf8)
        return p
    }
    func importer(_ origin: URL, _ dest: AppPaths, free: Int64 = .max / 4, settings: SettingsController? = nil, history: HistoryStore? = nil) -> WhisperMaxImporter {
        WhisperMaxImporter(origin: origin, destination: dest, freeSpace: FakeFree(bytes: free), settings: settings, history: history)
    }
    /// El modelo de la pantalla con el importador de verdad sobre una WhisperMax inventada.
    func realModel(_ origin: URL, _ dest: AppPaths, free: Int64 = .max / 4, open: Bool = false, sameKey: Bool = true,
                   settings: SettingsController? = nil, history: HistoryStore? = nil, after: @escaping () -> Void = {}) -> ImportModel {
        ImportModel(folderExists: { FileManager.default.fileExists(atPath: origin.path) },
                    inspect: { try self.importer(origin, dest, free: free, settings: settings, history: history).inspect() },
                    run: { try self.importer(origin, dest, free: free, settings: settings, history: history).run($0) },
                    isWhisperMaxRunning: { open }, sharesKey: { sameKey }, afterBringing: after)
    }
    func preview(_ m: ImportModel, file: StaticString = #filePath, line: UInt = #line) -> ImportPreview {
        guard case .preview(let p) = m.phase else { XCTFail("fase \(m.phase)", file: file, line: line); return ImportPreview() }
        return p
    }
    func report(_ m: ImportModel, file: StaticString = #filePath, line: UInt = #line) -> ImportReport {
        guard case .done(let r) = m.phase else { XCTFail("fase \(m.phase)", file: file, line: line); return ImportReport() }
        return r
    }

    // MARK: visibilidad y lecturas

    /// Antes de pulsar, la pantalla solo pregunta si la carpeta existe: ni mira ni trae nada.
    func testNothingIsReadBeforeThePress() {
        var exists = 0, inspects = 0, runs = 0
        let m = ImportModel(folderExists: { exists += 1; return true }, inspect: { inspects += 1; return ImportPreview() }, run: { _ in runs += 1; return ImportReport() })
        m.refreshAvailability(); m.refreshRunning(); m.dismiss()
        XCTAssertEqual(inspects, 0, "sin pulsar no se lee el contenido de la carpeta"); XCTAssertEqual(runs, 0)
        XCTAssertEqual(exists, 2, "solo se pregunta si existe: al crear el modelo y al refrescar")
        XCTAssertEqual(m.phase, .idle)
        m.begin()                                                // control positivo: al pulsar sí se mira, una vez
        XCTAssertEqual(inspects, 1); XCTAssertEqual(runs, 0)
    }

    func testTheCardFollowsTheFolder() {
        var there = false
        let m = ImportModel(folderExists: { there }, inspect: { ImportPreview() }, run: { _ in ImportReport() })
        XCTAssertFalse(m.isAvailable, "sin carpeta, ni tarjeta ni caja")
        there = true
        XCTAssertFalse(m.isAvailable, "no mira sola: hay que refrescar")
        m.refreshAvailability()
        XCTAssertTrue(m.isAvailable, "con carpeta, sí")
        there = false; m.refreshAvailability()
        XCTAssertFalse(m.isAvailable)
    }

    // MARK: las fases con el importador de verdad

    func testPreviewBringDoneAndAgainNothingNew() throws {
        let origin = try smallOrigin(), dest = newDest()
        let before = treeSignature(origin)
        let m = realModel(origin, dest)
        m.begin()
        let p = preview(m)
        XCTAssertEqual(p.historyRows, 40); XCTAssertEqual(p.historyNew, 40)
        XCTAssertTrue(m.bringDictionary); XCTAssertTrue(m.bringHistory); XCTAssertFalse(m.bringAudios, "los audios, de fábrica apagados")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.root.path), "mirar no escribe nada en el destino")
        XCTAssertEqual(treeSignature(origin), before)
        _ = keepAllAudio(dest)           // los ajustes que ya existen dicen «siempre»: así los audios, al terminar, sí caben en el plazo
        m.bring()
        let r = report(m)
        XCTAssertEqual(r.historyInserted, 40); XCTAssertEqual(r.audios, .skipped("not-requested"))
        XCTAssertEqual(treeSignature(origin), before, "WhisperMax queda idéntica")
        m.dismiss(); XCTAssertEqual(m.phase, .idle)
        m.begin()                                                // segunda pasada: nada nuevo, nada que marcar
        let again = preview(m)
        XCTAssertEqual(again.historyNew, 0)
        XCTAssertFalse(m.hasSelection, "con todo ya traído no hay nada que traer")
        m.bring(); if case .preview = m.phase {} else { XCTFail("sin selección no se trae") }
        XCTAssertEqual(ImportText.rows(again).filter(\.enabled).map(\.part), [.audios], "solo quedan los audios, que no se trajeron")
    }

    /// F2-F: con la app viva, el importador escribe por las instancias que la app ya tiene abiertas.
    func testLiveInstancesAreUsedAndTheOnesKeptStayFresh() throws {
        let origin = try smallOrigin(), dest = newDest()
        try dest.ensureDirectories()
        let settings = SettingsController(url: dest.settings), history = try HistoryStore(url: dest.history)
        var afterCalls = 0
        let m = realModel(origin, dest, settings: settings, history: history, after: { afterCalls += 1 })
        m.begin(); m.bring()
        XCTAssertEqual(report(m).historyInserted, 40)
        XCTAssertEqual(settings.settings.replacements.count, 5, "la instancia viva ve lo traído sin recargar")
        XCTAssertEqual(try history.count(), 40, "el historial entró por la instancia viva")
        XCTAssertEqual(afterCalls, 1, "al terminar, la app se entera")
        // Control negativo: sin instancias inyectadas, un controlador que ya estaba abierto NO ve nada hasta recargar (por eso la app inyecta y recarga).
        let dest2 = newDest(); try dest2.ensureDirectories()
        let stale = SettingsController(url: dest2.settings)
        _ = try importer(origin, dest2).run(ImportOptions(dictionary: true, cleanupPrompt: false, history: false, audios: false))
        XCTAssertEqual(stale.settings.replacements.count, 0)
        stale.reload()
        XCTAssertEqual(stale.settings.replacements.count, 5, "tras reload() sí")
    }

    func testAudiosOnlyWhenTheyFitOnDisk() throws {
        let origin = try smallOrigin(), dest = keepAllAudio(newDest())
        let m = realModel(origin, dest, free: 1_000)
        m.begin()
        let p = preview(m)
        XCTAssertGreaterThan(p.audiosToCopy, 0); XCTAssertFalse(p.diskEnough)
        let audioRow = ImportText.rows(p).first { $0.part == .audios }!
        XCTAssertFalse(audioRow.enabled); XCTAssertNotNil(audioRow.detail)
        m.bringAudios = true                                     // aunque se marque a la fuerza, sin disco no entra
        XCTAssertFalse(m.canBring(audios: true)); XCTAssertFalse(m.options.audios)
        let roomy = realModel(origin, keepAllAudio(newDest())); roomy.begin(); roomy.bringAudios = true
        XCTAssertTrue(roomy.options.audios, "control positivo: con disco, sí")
        roomy.bring()
        XCTAssertGreaterThan(report(roomy).audiosCopied, 0)
    }

    func testRejectedBecauseOfFormatAndNothing() throws {
        let origin = try smallOrigin(), dest = newDest()
        let u = origin.appendingPathComponent("settings.json")
        var d = try JSONSerialization.jsonObject(with: Data(contentsOf: u)) as! [String: Any]; d["version"] = 2
        try JSONSerialization.data(withJSONObject: d).write(to: u)
        let destBefore = treeSignature(dest.root)
        let m = realModel(origin, dest); m.begin()
        XCTAssertEqual(m.phase, .rejected(.format))
        XCTAssertEqual(treeSignature(dest.root), destBefore, "no se tocó nada")
        m.dismiss(); XCTAssertEqual(m.phase, .idle)
        let gone = realModel(origin.appendingPathComponent("no-existe"), dest); gone.begin()
        XCTAssertEqual(gone.phase, .rejected(.nothing))
        let boom = ImportModel(folderExists: { true }, inspect: { throw ImportError.unstable }, run: { _ in ImportReport() }); boom.begin()
        XCTAssertEqual(boom.phase, .rejected(.unstable))
        let other = ImportModel(folderExists: { true }, inspect: { throw ImportError.refused("work") }, run: { _ in ImportReport() }); other.begin()
        XCTAssertEqual(other.phase, .rejected(.other))
    }

    // MARK: los textos en los tres idiomas

    func testPluralsInTheThreeLanguages() {
        let expected: [String: [(Int, String)]] = [
            "es": [(1, "1 dictado"), (2, "2 dictados"), (1_200, "1.200 dictados")],
            "it": [(1, "1 dettatura"), (2, "2 dettature"), (1_200, "1.200 dettature")],
            "en": [(1, "1 dictation"), (2, "2 dictations"), (1_200, "1,200 dictations")],
        ]
        for (lang, cases) in expected { for (n, text) in cases { L10n.withLanguage(lang) { XCTAssertEqual(Lcount("import.count.dictations", n), text, lang) } } }
        L10n.withLanguage("es") { XCTAssertEqual(Lcount("import.count.replacements", 1), "1 reemplazo"); XCTAssertEqual(Lcount("import.count.words", 2), "2 palabras") }
        L10n.withLanguage("it") { XCTAssertEqual(Lcount("import.count.audios", 1), "1 audio"); XCTAssertEqual(L("import.done.conflicts", 1), "1 sostituzione esisteva già con un altro valore: è stato conservato il tuo") }
    }

    func testTheEndingNoteHasFourCombinationsInThreeLanguages() {
        let sameWords = ["es": "misma tecla", "it": "lo stesso tasto", "en": "same key"]
        let login = ["es": "Ítems de inicio", "it": "Elementi login", "en": "Login Items"]
        for lang in languages {
            L10n.withLanguage(lang) {
                let key = HotkeySetting.rightCommand.displayName
                let openSame = ImportText.whisperMaxNote(open: true, sameKey: true), openOther = ImportText.whisperMaxNote(open: true, sameKey: false)
                let closedSame = ImportText.whisperMaxNote(open: false, sameKey: true), closedOther = ImportText.whisperMaxNote(open: false, sameKey: false)
                for n in [openSame, openOther, closedSame, closedOther] { XCTAssertFalse(n.joined().contains("⟦"), lang) }
                XCTAssertEqual(openSame.count, 2, lang); XCTAssertEqual(openOther.count, 2, lang)
                XCTAssertTrue(openSame[0].contains(key) && openSame[0].contains("WhisperMax") && openSame[0].contains(sameWords[lang]!), "\(lang): abierta, misma tecla: \(openSame[0])")
                XCTAssertTrue(openOther[0].contains(key) && !openOther[0].contains(sameWords[lang]!), "\(lang): abierta, otra tecla")
                XCTAssertTrue(openSame[1].contains(login[lang]!), "\(lang): la nota de Ítems de inicio")
                XCTAssertTrue(openSame[0].contains("Salir de WhisperMax"), "\(lang): cómo cerrarla, con el nombre de su opción")
                XCTAssertEqual(closedSame.count, 1, lang); XCTAssertEqual(closedOther.count, 1, lang)
                XCTAssertLessThan(closedSame.joined().count, openSame.joined().count, "\(lang): cerrada = versión corta")
                XCTAssertLessThan(closedOther.joined().count, closedSame.joined().count, lang)
                XCTAssertEqual(Set([openSame, openOther, closedSame, closedOther].map { $0.joined() }).count, 4, "\(lang): cuatro textos distintos")
            }
        }
    }

    func testTheLeftOutLineIsAFigureAndOnlyWhenThereIsSomething() {
        var p = ImportPreview()
        XCTAssertNil(ImportText.leftOut(p), "sin nada fuera no se dice nada")
        p.unfinishedDictations = 17; p.audiosIncoherent = 19; p.audiosOutsideWindow = 4
        for lang in languages {
            L10n.withLanguage(lang) {
                let line = ImportText.leftOut(p)!
                XCTAssertTrue(line.contains("17") && line.contains("23"), "\(lang): \(line)")
                XCTAssertFalse(line.contains("⟦")); XCTAssertFalse(line.contains("\n"), "una sola línea")
            }
        }
        p.unfinishedDictations = 0; p.audiosIncoherent = 0; p.audiosOutsideWindow = 4
        XCTAssertNotNil(ImportText.leftOut(p), "solo audios fuera del plazo también se dice")
    }

    func testEveryTextOfTheScreenExistsInTheThreeLanguages() {
        let keys = ["import.card.title", "import.card.body", "import.button", "import.row.title", "import.row.subtitle", "import.looking", "import.preview.title",
                    "import.preview.note", "import.action.bring", "import.action.done", "import.action.close", "import.action.cancel", "import.bringing", "import.done.title",
                    "import.rejected.title", "import.rejected.format", "import.rejected.unstable", "import.rejected.nothing", "import.rejected.other"]
        for lang in languages { for k in keys { XCTAssertNotNil(L10n.raw(k, language: lang), "\(lang): \(k)") } }
        var p = ImportPreview(); p.replacements = 40; p.newReplacements = 40; p.newVocabulary = 50; p.cleanupPromptOffered = true; p.historyRows = 9_702; p.historyNew = 9_702
        p.audiosToCopy = 1_431; p.audiosToCopyBytes = 28_300_000_000; p.freeBytes = 24_000_000_000; p.unfinishedDictations = 17; p.audiosIncoherent = 19
        var r = ImportReport(); r.dictionary = .done; r.cleanupPrompt = .done; r.history = .done; r.audios = .done
        r.addedReplacements = 40; r.addedVocabulary = 50; r.replacementConflicts = 2; r.cleanupPromptSaved = true; r.historyInserted = 9_702; r.historyAlreadyThere = 3
        r.durationsCorrected = 1_431; r.durationsKept = 8_271; r.audiosCopied = 1_431; r.audiosBytes = 28_000_000_000; r.audiosOutsideWindow = 5
        var bad = ImportReport(); bad.dictionary = .failed("x"); bad.audios = .rejected("disk-short"); bad.audiosMissingBytes = 1_000_000
        for lang in languages {
            L10n.withLanguage(lang) {
                let texts = ImportText.rows(p).flatMap { [$0.value, $0.detail ?? ""] } + [ImportText.leftOut(p)!] + ImportText.doneLines(r) + ImportText.doneLines(bad)
                    + ImportText.doneLines(ImportReport()) + ImportText.Part.allCases.map(ImportText.partTitle)
                for t in texts { XCTAssertFalse(t.contains("⟦"), "\(lang): \(t)") }
                XCTAssertTrue(ImportText.doneLines(r).count >= 8, lang)
            }
        }
    }

    /// Ni una palabra dictada en lo que enseña la pantalla: el informe es solo cifras, y los textos salen de claves.
    func testTheScreenTextsNeverCarryDictatedWords() throws {
        var c = WhisperMaxFixture.Config(); c.rows = 40; c.audioRows = 4; c.emptyAudios = 0; c.orphanFolders = 1; c.checkpointed = true
        c.replacements = 3; c.vocabulary = 4; c.repeatedWords = 0; c.canary = "zorbulon"
        let origin = tempDir("canario").appendingPathComponent("WhisperMax", isDirectory: true)
        _ = try WhisperMaxFixture.make(at: origin, config: c)
        let dest = newDest()
        let m = realModel(origin, dest); m.begin()
        var shown = ImportText.rows(preview(m)).flatMap { [$0.value, $0.detail ?? ""] } + [ImportText.leftOut(preview(m)) ?? ""]
        m.bring()
        shown += ImportText.doneLines(report(m)) + ImportText.whisperMaxNote(open: true, sameKey: true) + [String(describing: report(m))]
        XCTAssertTrue(shown.joined(separator: "\n").count > 100)
        XCTAssertFalse(shown.joined(separator: "\n").lowercased().contains("zorbulon"), "ninguna palabra dictada llega a la pantalla")
        XCTAssertTrue(try historyDump(dest.history).lowercased().contains("zorbulon"), "control: la palabra sí está en la base destino")
    }

    // MARK: la WhisperMax sintética completa, por la pantalla

    /// Las cifras de la Fase 2 (1.200 → 1.200, reemplazos 40, palabras 55 → 50, segunda pasada 0) pasando por el modelo de la pantalla.
    func testFullSyntheticThroughTheScreenModel() throws {
        let origin = tempDir("completa").appendingPathComponent("WhisperMax", isDirectory: true)
        _ = try WhisperMaxFixture.make(at: origin)
        let before = treeSignature(origin), dest = newDest()
        let m = realModel(origin, dest); m.begin()
        let p = preview(m)
        XCTAssertEqual(p.historyRows, 1_200); XCTAssertEqual(p.replacements, 40); XCTAssertEqual(p.vocabulary, 50)
        XCTAssertEqual(p.unfinishedDictations, 10, "las carpetas de audio sin fila se cuentan y no se traen")
        m.bringAudios = true; m.bring()
        let r = report(m)
        XCTAssertEqual(r.historyInserted, 1_200); XCTAssertEqual(r.addedReplacements, 40); XCTAssertEqual(r.addedVocabulary, 50); XCTAssertEqual(r.skippedVocabulary, 5)
        XCTAssertEqual(try HistoryStore(url: dest.history, readOnly: true).count(), 1_200)
        XCTAssertEqual(treeSignature(origin), before, "WhisperMax intacta")
        m.dismiss(); m.begin()                                   // segunda pasada: 0 nuevas
        let again = preview(m)
        XCTAssertEqual(again.historyNew, 0); XCTAssertEqual(again.newReplacements, 0); XCTAssertEqual(again.newVocabulary, 0); XCTAssertEqual(again.audiosToCopy, 0)
        XCTAssertFalse(m.hasSelection)
        let settingsHash = sha(dest.settings), dump = try historyDump(dest.history)
        m.bringAudios = true; m.bring()                          // aunque se fuerce, sin selección no corre nada
        XCTAssertEqual(sha(dest.settings), settingsHash); XCTAssertEqual(try historyDump(dest.history), dump)
    }

    /// Solo para el e2e del taller: escribe una WhisperMax sintética completa donde diga `SW_WM_FIXTURE_OUT` (sin la variable, se salta).
    func testWriteSyntheticFixtureForTheE2E() throws {
        guard let out = ProcessInfo.processInfo.environment["SW_WM_FIXTURE_OUT"], !out.isEmpty else { throw XCTSkip("sin SW_WM_FIXTURE_OUT: solo lo usa scripts/e2e/importar-whispermax.sh") }
        _ = try WhisperMaxFixture.make(at: URL(fileURLWithPath: out))
    }
}
