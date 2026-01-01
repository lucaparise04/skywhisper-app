import XCTest
@testable import SkyWhisperCore

/// Lo medible de la ventana (datos inventados). Cada prueba lleva su control negativo: lo que se midió que fallaba.
final class SearchAndFormatTests: XCTestCase {
    static let now = Date(timeIntervalSince1970: 1_797_433_200)        // 2026-12-16 15:00 UTC
    static var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    static var format: LibraryFormat { LibraryFormat(calendar: utc, now: { now }, region: Locale(identifier: "es_ES")) }

    private func store(_ n: Int, words: (Int) -> String) throws -> HistoryStore {
        let dir = try makeTempDir("v2")
        let h = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"), reserveBytes: testReserveBytes)
        let rows = (0..<n).map { i -> RawRecording in
            let raw = words(i)
            return RawRecording(id: String(format: "id-%05d", i), createdAt: HistoryStore.dateFormat.string(from: Self.now.addingTimeInterval(-3_600 - Double(i) * 3_300)),
                                durationMs: 4_000, route: "local", modelName: "m", language: "es", rawResult: raw, result: raw, wordCount: 6, source: "migrated")
        }
        XCTAssertEqual(try h.insertMigrated(rows).inserted, n)
        return h
    }

    // MARK: I4 · búsqueda por prefijo (y la exacta de la migración, aparte: O3)

    func testPrefixSearchFindsWordStartsAndExactStaysExact() throws {
        let h = try store(300) { i in i % 10 == 0 ? "Revisa la propuesta de Marta hoy \(i)" : "dictado normal número \(i) sin nada" }
        var exact = HistoryFilter.library; exact.text = "propu"
        var pre = HistoryFilter.library.withPrefix(); pre.text = "propu"
        XCTAssertEqual(try h.count(filter: exact), 0, "control −: la forma exacta de la migración no encuentra «propu» (como la búsqueda de referencia)")
        XCTAssertEqual(try h.count(filter: pre), 30, "«propu» encuentra «propuesta» en sus 30 dictados")
        var full = HistoryFilter.library; full.text = "propuesta"
        XCTAssertEqual(try h.count(filter: full), 30, "la palabra entera da lo mismo exacta que por prefijo")
        XCTAssertEqual(try h.count(filter: HistoryFilter.library.withPrefix().withText("Mar")), 30, "«Mar» encuentra «Marta»")
        XCTAssertEqual(try h.count(filter: HistoryFilter.library.withPrefix().withText("marta hoy")), 30, "varias palabras: cada una por prefijo, todas a la vez")
        XCTAssertEqual(try h.count(filter: HistoryFilter.library.withPrefix().withText("zzz")), 0)
        XCTAssertEqual(HistoryStore.sanitizedMatch("propu"), "\"propu\"")
        XCTAssertEqual(HistoryStore.sanitizedMatch("propu", prefix: true), "\"propu\"*")
    }

    func testWeirdQueriesNeverBreakPrefixSearch() throws {
        let h = try store(50) { "hola clinica \($0) c'est la vie 🚀" }
        for q in ["\"", "*", "AND", "OR clinica", "c'est", "🚀", "-", "((", "\u{0}x", String(repeating: "a", count: 500)] {
            XCTAssertNoThrow(try h.count(filter: HistoryFilter.library.withPrefix().withText(q)), "«\(q.prefix(10))» no debe romper la consulta")
            XCTAssertNoThrow(try h.page(limit: 5, filter: HistoryFilter.library.withPrefix().withText(q)))
        }
        XCTAssertEqual(try h.count(filter: HistoryFilter.library.withPrefix().withText("clinic")), 50)
    }

    func testLibraryModelSearchesByPrefix() throws {
        let h = try store(300) { i in i % 10 == 0 ? "Revisa la propuesta de Marta \(i)" : "dictado normal número \(i)" }
        let m = LibraryModel(history: h, format: Self.format, dispatch: .immediate); m.reload()
        m.setQuery("propu")
        XCTAssertEqual(m.matching, 30); XCTAssertEqual(m.subtitle, "30 de 300 dictados")
        XCTAssertEqual(m.rangeCounts[.any], 30, "el menú de fechas cuenta por prefijo también")
    }

    // MARK: M10 · «Ver en la Biblioteca» con una fila que no está en la primera página

    func testRevealBringsARowFromBeyondTheFirstPage() throws {
        let h = try store(400) { "dictado número \($0)" }
        let m = LibraryModel(history: h, format: Self.format, dispatch: .immediate); m.reload()
        XCTAssertEqual(m.flatRows.count, 100)
        let deep = "id-00250"
        // Control −: elegirla a mano y recargar (lo que hacía `reveal`) la suelta.
        m.selectedId = deep; m.reload()
        XCTAssertNil(m.selectedId, "control −: antes la fila de fuera de la primera página se soltaba")
        m.reveal(id: deep)
        XCTAssertEqual(m.selectedId, deep); XCTAssertEqual(m.selected?.id, deep)
        XCTAssertEqual(m.flatRows.count, 251, "trae la lista hasta ella")
        XCTAssertTrue(m.hasMore); XCTAssertEqual(m.matching, 400)
        m.loadMore()
        XCTAssertEqual(m.flatRows.count, 351); XCTAssertEqual(Set(m.flatRows.map(\.id)).count, 351, "sin repetidos al seguir paginando")
        m.reload()
        XCTAssertEqual(m.flatRows.count, 100, "la lista vuelve a la primera página cuando ya no se pide esa fila")
    }

    // MARK: M2 · un solo formato de número · M3 · una sola hora

    func testOneNumberFormatEverywhere() {
        XCTAssertEqual(Spanish.group(8_992), "8.992"); XCTAssertEqual(Spanish.group(1_019), "1.019"); XCTAssertEqual(Spanish.group(10_248), "10.248")
        XCTAssertEqual(Spanish.group(999), "999"); XCTAssertEqual(Spanish.plural(1_208, "línea", "líneas"), "1.208 líneas")
        let f = Self.format
        XCTAssertEqual(f.count(1_019), "1.019", "la Biblioteca daba «1019» (es_ES no agrupa 4 cifras)")
        XCTAssertEqual(f.count(1_019), Spanish.group(1_019)); XCTAssertEqual(f.dictations(1_017), "1.017 dictados")
        // Control −: el formateador de antes sí daba «1019».
        let old = NumberFormatter(); old.locale = Locale(identifier: "es_ES"); old.numberStyle = .decimal; old.usesGroupingSeparator = true; old.groupingSize = 3
        XCTAssertEqual(old.string(from: 1_019), "1019")
    }

    func testOneHourFormat() {
        let t = Self.utc.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 2, minute: 59))!
        let f = LibraryFormat(calendar: Self.utc, now: { t.addingTimeInterval(60) }, region: Locale(identifier: "es_ES"))
        XCTAssertEqual(f.time(t), "2:59"); XCTAssertEqual(f.when(t), "Hoy a las 2:59")
        XCTAssertEqual(f.time(t.addingTimeInterval(10 * 3600 + 42 * 60)), "13:41")
    }

    // MARK: M1 · Registros dice lo que pasó

    func testEngineFailuresLogTheirCodeNotRedacted() throws {
        let all: [EngineError] = [.launchFailed("no está en /Users/x/ruta"), .notRunning, .timeout(op: "transcribe"), .died, .tooManyRestarts, .remote(code: "filenotfounderror"), .badResponse]
        XCTAssertEqual(all.map(\.code), ["launch_failed", "not_running", "timeout", "died", "too_many_restarts", "remote", "bad_response"])
        let dir = try makeTempDir("m1"); defer { try? FileManager.default.removeItem(at: dir) }
        let log = Log(category: .pipeline, directory: dir)
        for e in all { log.error("engine_failed", ["error": .code(String(describing: e).prefix(40).description)]) }     // como lo escribe el controlador
        log.error("engine_failed", ["error": .code("una frase que no es de ningún fallo del motor")])
        let lines = try String(contentsOf: dir.appendingPathComponent("skywhisper.log")).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 8)
        for (line, e) in zip(lines, all) { XCTAssertTrue(line.hasSuffix("engine_failed error=\(e.code)"), line) }
        XCTAssertTrue(lines[7].hasSuffix("error=<redactado>"), "control −: lo que no es un fallo conocido sigue redactado")
        XCTAssertFalse(lines.joined().contains("/Users"), "lo que traiga la frase detrás (una ruta) no se registra")
    }

    func testCatalogAndCounts() {
        XCTAssertEqual(LogCatalog.message(event: "bias_ready", fields: "dropped=0 kept=58"), "Diccionario cargado en el motor")
        XCTAssertEqual(LogCatalog.message(event: "bias_truncated", fields: "dropped=3"), "Diccionario recortado: no cabe entero en el motor")
        XCTAssertEqual(LogCatalog.message(event: "dictation_done", fields: "words=24"), "Dictado pegado")
        XCTAssertEqual(LogCatalog.message(event: "evento_sin_traducir", fields: ""), "evento_sin_traducir", "uno desconocido, tal cual")
    }

    func testCountTextSaysWhenTheListIsCut() throws {
        let dir = try makeTempDir("m1c"); defer { try? FileManager.default.removeItem(at: dir) }
        func write(_ n: Int) throws {
            let lines = (0..<n).map { "2026-12-16T12:00:\(String(format: "%02d", $0 % 60)).000Z info app launch i=\($0)" }.joined(separator: "\n") + "\n"
            try lines.write(to: dir.appendingPathComponent("skywhisper.log"), atomically: true, encoding: .utf8)
        }
        try write(38)
        XCTAssertEqual(LogModel(directory: dir).countText, "38 líneas")
        try write(1_208)
        let m = LogModel(directory: dir)
        XCTAssertEqual(m.visible.count, 500)
        XCTAssertEqual(m.countText, "Últimas 500 de 1.208 líneas", "antes: «1.208 líneas» con 500 en la lista")
        try write(6_000)
        XCTAssertEqual(LogModel(directory: dir).countText, "Últimas 500 de 5.000 líneas")
    }

    func testDictationDoneLineHasTimesAndNoText() throws {
        let t = Timings(releaseToText: 1374, micStart: 90, engine: 691, clean: 559, paste: 53, total: 1700, load: 2.0)
        let row = RecordingRow(createdAt: Self.now, durationMs: 6000, modelName: "m", language: "es", rawResult: "texto secreto del dictado", wordCount: 24,
                               source: "dictation", timingsJson: t.json())
        let dir = try makeTempDir("o5"); defer { try? FileManager.default.removeItem(at: dir) }
        Log(category: .pipeline, directory: dir).info("dictation_done", DictationLog.fields(for: row))
        let text = try String(contentsOf: dir.appendingPathComponent("skywhisper.log"))
        XCTAssertTrue(text.contains("info pipeline dictation_done clean_ms=559 engine_ms=691 lang=es paste_ms=53 release_to_text_ms=1374 words=24"), text)
        XCTAssertFalse(text.contains("secreto"))
        let bare = RecordingRow(createdAt: Self.now, durationMs: 1, modelName: "m", rawResult: "x", wordCount: 1, source: "dictation")
        XCTAssertEqual(DictationLog.fields(for: bare), ["words": .int(1)], "lo que no se midió no sale")
    }

    // MARK: P2 · tachados

    func testRemovedRunsJoinAndSpacesStayOutsideTheStrike() {
        let raw = "Eh, revisa la propuesta, o sea, quita la parte, eh, de soporte"
        let diff = LibraryDiff.compare(raw: raw, final: "Revisa la propuesta, quita la parte, de soporte")
        let runs = LibraryDiff.runs(diff.tokens)
        XCTAssertEqual(runs.filter(\.removed).map(\.text), ["Eh,", "o sea,", "eh,"], "«o sea,» es UN tramo, no «o» y «sea,» con cajas sueltas")
        for r in runs where r.removed { XCTAssertEqual(r.text, r.text.trimmingCharacters(in: .whitespaces), "el espacio no va dentro de lo tachado") }
        XCTAssertEqual(runs.map(\.text).joined(), raw, "juntos devuelven el texto tal cual")
        XCTAssertEqual(diff.tokens.filter(\.removed).count, 4, "control −: antes cada palabra quitada era su propia caja (4)")
        let ex = StyleModel.exampleSaid
        for s in ex where s.removed { XCTAssertEqual(s.text, s.text.trimmingCharacters(in: .whitespaces), "«\(s.text)»: sin espacio dentro de la raya") }
        XCTAssertEqual(ex.map(\.text).joined(), "eh, bueno, dile a Marta que, que la reunión pasa al jueves, o sea, a las diez")
    }

    // MARK: M9 · el interruptor de limpieza sin el modelo instalado

    func testCleanupSwitchIsOffWhenTheModelIsMissing() {
        let (access, _) = SettingsAccess.inMemory(Settings())
        let with = StyleModel(settings: access, cleanerAvailable: { true })
        XCTAssertTrue(with.cleanupEnabled); XCTAssertTrue(with.cleanupActive); XCTAssertTrue(with.editorEnabled)
        XCTAssertEqual(with.examplePasteResult, StyleModel.examplePasted)
        let without = StyleModel(settings: access, cleanerAvailable: { false })
        XCTAssertTrue(without.cleanupEnabled, "el ajuste del usuario no se toca")
        XCTAssertFalse(without.cleanerInstalled); XCTAssertFalse(without.cleanupActive); XCTAssertFalse(without.editorEnabled)
        XCTAssertFalse(without.canResetToFactory); XCTAssertEqual(without.examplePasteResult, without.exampleSaidPlain, "sin modelo se pega tal cual")
    }

    // MARK: M8 · «donde estabas»

    func testAppsSkyWhisperOpenedAreNotWhereYouWere() {
        var t = FrontAppTracker(); let t0 = Self.now
        let notes = FrontAppTracker.App(pid: 10, name: "Notas"), finder = FrontAppTracker.App(pid: 20, name: "Finder")
        XCTAssertTrue(t.activated(notes, ownPid: 99, now: t0)); XCTAssertEqual(t.previous, notes)
        XCTAssertFalse(t.activated(.init(pid: 99, name: "SkyWhisper"), ownPid: 99, now: t0), "ella misma no cuenta")
        // Control −: sin aviso, el Finder que abrió SkyWhisper pasa a ser «donde estabas».
        var sin = t; XCTAssertTrue(sin.activated(finder, ownPid: 99, now: t0.addingTimeInterval(1))); XCTAssertEqual(sin.previous, finder)
        // Con aviso (pulsó «Mostrar en el Finder»), no.
        t.willOpenOtherApp(now: t0.addingTimeInterval(1))
        XCTAssertFalse(t.activated(finder, ownPid: 99, now: t0.addingTimeInterval(2))); XCTAssertEqual(t.previous, notes)
        // Pasada la ventana, una app que el usuario activa a mano sí cuenta.
        XCTAssertTrue(t.activated(finder, ownPid: 99, now: t0.addingTimeInterval(10))); XCTAssertEqual(t.previous, finder)
        t.forget(); XCTAssertNil(t.previous)
    }

    // MARK: M4 · P8 · el menú

    func testMenuStateLineNeverSaysReadyWhileAPermissionIsMissing() {
        func text(_ e: EngineStatus, _ missing: Bool) -> String { StatusMenuSpec.idleStateText(engine: e, hotkeyName: "⌘ derecho", missingPermission: missing) }
        XCTAssertEqual(text(.ready, false), "Listo · ⌘ derecho")
        XCTAssertEqual(text(.ready, true), "Falta un permiso", "antes decía «Listo» encima de «Falta el permiso de Micrófono»")
        XCTAssertEqual(text(.preparing, false), "Preparando…")
        XCTAssertEqual(text(.down(.died), false), EngineStatus.down(.died).message)
        XCTAssertEqual(text(.down(.missingModel), true), "Falta un permiso", "un permiso manda sobre el motor, como en Inicio y en la barra")
    }

    func testMenuAndStyleUseTheSameWords() {
        let spec = StatusMenuSpec.make(stateText: "Listo", missing: [], recent: [], cleanupEnabled: true)
        XCTAssertTrue(spec.titles.contains("Limpiar lo que dictas")); XCTAssertFalse(spec.titles.contains("Limpiar lo que dicto"))
    }
}

extension SearchAndFormatTests {
    // MARK: P8 · la nota del audio que falta

    func testMissingAudioNoteOnlyBlamesTheOtherAppBeforeTheCutoff() {
        let f = Self.format
        func day(_ m: Int, _ d: Int) -> Date { Self.utc.date(from: DateComponents(year: 2026, month: m, day: d, hour: 12))! }
        XCTAssertTrue(f.missingAudioNote(source: "migrated", createdAt: day(11, 20)).hasPrefix("La app de origen no guardaba el audio antes del 26 de noviembre"))
        XCTAssertEqual(f.missingAudioNote(source: "migrated", createdAt: day(12, 9)), "De este dictado no queda el audio: solo el texto.",
                       "control −: antes salía la nota de la app de origen en una importada de diciembre")
        XCTAssertEqual(f.missingAudioNote(source: "migrated", createdAt: day(11, 26)), "De este dictado no queda el audio: solo el texto.")
        XCTAssertEqual(f.missingAudioNote(source: "dictation", createdAt: day(11, 1)), "De este dictado no queda el audio: solo el texto.")
    }
}

extension SearchAndFormatTests {
    /// Cada código que la app escribe en el registro tiene su frase en castellano : ninguno sale en crudo en Registros.
    func testEveryLoggedEventHasAPhrase() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let re = try NSRegularExpression(pattern: #"\.(?:info|error)\("([a-z_0-9]+)""#)
        var events = Set<String>()
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 50)
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) { events.insert(String(text[Range(m.range(at: 1), in: text)!])) }
        }
        XCTAssertGreaterThan(events.count, 30, "el escaneo encuentra los eventos")
        let raw = events.sorted().filter { LogCatalog.message(event: $0, fields: "") == $0 }
        XCTAssertEqual(raw, [], "eventos que salen en crudo en Registros")
        XCTAssertEqual(LogCatalog.message(event: "un_evento_que_no_existe", fields: ""), "un_evento_que_no_existe", "control −: uno desconocido sale tal cual")
    }
}
