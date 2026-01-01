import XCTest
@testable import SkyWhisperCore

/// W2 · HomeModel y LogModel. Datos inventados.
final class HomeAndLogModelTests: XCTestCase {
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; c.locale = Locale(identifier: "es_ES"); return c }
    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    private func home(_ h: HistoryStore?, ready: Bool = true, perms: [PermissionRow]? = nil, hotkey: HotkeySetting = HotkeyChoice.rightCommand.setting) -> HomeModel {
        let ok = [PermissionRow(id: "microphone", title: "Micrófono", purpose: "Para oírte", granted: true),
                  PermissionRow(id: "accessibility", title: "Accesibilidad", purpose: "Para pegar en otras apps", granted: true),
                  PermissionRow(id: "inputMonitoring", title: "Monitorización de entrada", purpose: "Para notar la tecla", granted: true)]
        return HomeModel(history: h, hotkey: { hotkey }, engineReady: { ready }, permissions: { perms ?? ok },
                         now: { self.date("2026-12-16T12:00:00Z") }, calendar: utc, region: Locale(identifier: "es_ES"))
    }

    private func store(_ rows: [RecordingRow]) throws -> HistoryStore {
        let dir = try makeTempDir("home"); let h = try HistoryStore(url: dir.appendingPathComponent("h.sqlite"), reserveBytes: testReserveBytes)
        for r in rows { try h.insert(r) }
        return h
    }
    private func row(_ at: String, words: Int = 10, ms: Int = 6000, source: String = "dictation", text: String = "texto inventado", llm: String? = nil) -> RecordingRow {
        RecordingRow(createdAt: date(at), durationMs: ms, modelName: "m", rawResult: text, llmResult: llm, wordCount: words, source: source)
    }

    func testTodayAndWeekFigures_benchRowsDoNotCount() throws {
        let h = try store([row("2026-12-16T08:00:00Z", words: 20, ms: 60_000), row("2026-12-16T09:00:00Z", words: 30, ms: 90_000),
                           row("2026-12-14T09:00:00Z", words: 5), row("2026-12-09T09:00:00Z", words: 99),          // fuera de los 7 días
                           row("2026-12-16T10:00:00Z", words: 1000, ms: 600_000, source: "bench")])
        let m = home(h)
        XCTAssertEqual(m.todayDictations, 2); XCTAssertEqual(m.todayWords, 50); XCTAssertEqual(m.todayMinutes, 3, "150 s → 3 min redondeado")
        XCTAssertEqual(m.weekDictations, 3); XCTAssertEqual(m.weekWords, 55)
        XCTAssertEqual(m.week.count, 7); XCTAssertEqual(m.week.map(\.dictations), [0, 0, 0, 0, 1, 0, 2])
        XCTAssertEqual(m.week.filter(\.isToday).count, 1); XCTAssertTrue(m.week.last!.isToday)
        XCTAssertEqual(m.week.filter(\.isMax).map(\.dictations), [2], "solo el día con más dictados lleva cifra de máximo")
        XCTAssertEqual(m.todaySentence.dictations, "2\u{00A0}dictados"); XCTAssertEqual(m.weekFootnote, "En los últimos 7 días, 3\u{00A0}dictados y 55\u{00A0}palabras.", "la cifra no se separa de su unidad")
    }

    func testEmptyHistoryGivesZerosNeverAGap() throws {
        for m in [home(try store([])), home(nil)] {
            XCTAssertEqual(m.todayDictations, 0); XCTAssertEqual(m.week.map(\.dictations), [0, 0, 0, 0, 0, 0, 0]); XCTAssertNil(m.last)
            XCTAssertTrue(m.week.allSatisfy { !$0.isMax })
            XCTAssertEqual(m.todaySentence.minutes, "0\u{00A0}minutos")
        }
    }

    func testLastDictationPrefersCleanedTextAndSkipsBench() throws {
        let h = try store([row("2026-12-16T11:00:00Z", text: "crudo", llm: "Limpio."), row("2026-12-16T11:30:00Z", source: "bench", text: "no")])
        let m = home(h)
        XCTAssertEqual(m.last?.text, "Limpio."); XCTAssertEqual(m.lastMeta(m.last!), "Hoy a las 11:00 · 6,0 s · 10\u{00A0}palabras")
        let m2 = home(try store([row("2026-12-15T09:05:00Z", text: "solo crudo", llm: "  ")]))
        XCTAssertEqual(m2.last?.text, "solo crudo", "una limpieza vacía no gana")
        XCTAssertTrue(m2.lastMeta(m2.last!).hasPrefix("Ayer a las 9:05"))
    }

    func testPhasesAndTexts() throws {
        XCTAssertEqual(home(nil, ready: true).phase, .ready); XCTAssertEqual(home(nil, ready: true).sidebarStatus, "Listo: ⌘ derecho")
        XCTAssertEqual(home(nil, ready: false).phase, .preparing); XCTAssertEqual(home(nil, ready: false).sidebarStatus, "Preparando…")
        XCTAssertFalse(home(nil, ready: false).showsKey)
        let bad = [PermissionRow(id: "accessibility", title: "Accesibilidad", purpose: "x", granted: false)]
        let m = home(nil, perms: bad)
        XCTAssertEqual(m.phase, .missingPermission, "con un permiso que falta manda eso aunque el motor no esté listo"); XCTAssertEqual(m.sidebarStatus, "Falta un permiso")
        XCTAssertEqual(m.missingPermissions.count, 1); XCTAssertTrue(m.tagline.contains("Accesibilidad"))
        XCTAssertEqual(home(nil, hotkey: HotkeyChoice.rightOption.setting).hotkeyTitle, "⌥ derecho")
    }

    // MARK: Registros

    private func logDir(_ lines: [String]) throws -> URL {
        let dir = try makeTempDir("log")
        try (lines.joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent("skywhisper.log"), atomically: true, encoding: .utf8)
        return dir
    }
    private let L1 = "2026-12-15T12:41:51.960Z info pipeline capture_discarded why=tap_too_short"
    private let L2 = "2026-12-15T12:42:00.100Z error pipeline engine_failed error=timeout"
    private let L3 = "2026-12-15T12:42:05.000Z info asr engine_started pid=4312"
    private let L4 = "2026-12-15T12:42:06.000Z info audio cosa_nueva_sin_frase x=1"

    func testParsesPhrasesPartsAndUnknownCodesVerbatim() throws {
        let m = LogModel(directory: try logDir([L1, L2, L3, L4]), timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(m.entries.count, 4)
        XCTAssertEqual(m.entries[0].message, "Toque corto: no se transcribe"); XCTAssertEqual(m.entries[0].part, "Dictado")
        XCTAssertEqual(m.entries[1].message, "Falló el motor (audio guardado)"); XCTAssertTrue(m.entries[1].isError)
        XCTAssertEqual(m.entries[2].part, "Motor"); XCTAssertEqual(m.entries[3].message, "cosa_nueva_sin_frase", "un código que no está se enseña tal cual")
        XCTAssertEqual(m.timeText(m.entries[0]), "12:41:51.960"); XCTAssertEqual(m.entries[0].fields, "why=tap_too_short")
        XCTAssertEqual(LogCatalog.message(event: "capture_discarded", fields: "why=cancel"), "Cancelado con Esc")
    }

    func testFiltersCountsAndCopyVisible() throws {
        let m = LogModel(directory: try logDir([L1, L2, L3, L4]))
        XCTAssertEqual(m.countText, "4 líneas")
        m.selectedPart = "pipeline"; XCTAssertEqual(m.countText, "2 líneas")
        m.onlyErrors = true; XCTAssertEqual(m.countText, "1 línea"); XCTAssertEqual(m.visibleText, L2, "copia la línea tal cual está en el archivo")
        m.selectedPart = nil; m.onlyErrors = false; m.search = "MOTOR"
        XCTAssertEqual(Set(m.visible.map(\.event)), ["engine_failed", "engine_started"], "busca en la frase y en la parte, sin distinguir mayúsculas")
        XCTAssertEqual(m.partCounts.map(\.title), ["Dictado", "Micrófono", "Motor"].sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        XCTAssertEqual(m.partCounts.first { $0.category == "pipeline" }?.count, 2)
    }

    func testEmptyStates() throws {
        let empty = LogModel(directory: try makeTempDir("logvacio")); XCTAssertEqual(empty.emptyState, .noLogs)
        let m = LogModel(directory: try logDir([L1, L3]))
        XCTAssertNil(m.emptyState)
        m.onlyErrors = true; XCTAssertEqual(m.emptyState, .noErrors, "solo errores y ninguno")
        m.onlyErrors = false; m.search = "zzzz"; XCTAssertEqual(m.emptyState, .noMatches)
    }

    func testPollReadsOnlyNewLinesAndWaitsForACompleteLine() throws {
        let dir = try logDir([L1]); let file = dir.appendingPathComponent("skywhisper.log")
        let m = LogModel(directory: dir)
        XCTAssertEqual(m.poll(), 0)
        let h = try FileHandle(forWritingTo: file); try h.seekToEnd()
        try h.write(contentsOf: Data((L2 + "\n" + String(L3.prefix(30))).utf8))     // una línea completa y media
        XCTAssertEqual(m.poll(), 1); XCTAssertEqual(m.entries.count, 2)
        try h.write(contentsOf: Data((String(L3.dropFirst(30)) + "\n").utf8)); try h.close()
        XCTAssertEqual(m.poll(), 1); XCTAssertEqual(m.entries.last?.event, "engine_started", "la línea partida se completa en la lectura siguiente")
        XCTAssertEqual(m.entries.map(\.id), [0, 1, 2], "los ids no se repiten")
    }

    func testRotationRestartsAndOpenReadsRotatedFiles() throws {
        let dir = try makeTempDir("logrot")
        try (L1 + "\n").write(to: dir.appendingPathComponent("skywhisper.log.1"), atomically: true, encoding: .utf8)
        try (L2 + "\n" + L3 + "\n").write(to: dir.appendingPathComponent("skywhisper.log"), atomically: true, encoding: .utf8)
        let m = LogModel(directory: dir)
        XCTAssertEqual(m.entries.map(\.event), ["capture_discarded", "engine_failed", "engine_started"], "los rotados van antes, en orden")
        try (L4 + "\n").write(to: dir.appendingPathComponent("skywhisper.log"), atomically: true, encoding: .utf8)    // rotó: el archivo es más corto
        m.poll()
        XCTAssertEqual(m.entries.last?.event, "cosa_nueva_sin_frase")
    }

    func testVisibleIsCappedAtFiveHundredNewest() throws {
        let lines = (0..<700).map { "2026-12-15T12:00:00.\(String(format: "%03d", $0 % 1000))Z info app launch n=\($0)" }
        let m = LogModel(directory: try logDir(lines))
        XCTAssertEqual(m.visible.count, 500); XCTAssertEqual(m.countText, "Últimas 500 de 700 líneas"); XCTAssertTrue(m.visible.last!.raw.hasSuffix("n=699"))
    }

    func testRealLogWriterOutputIsParsedAndRedactsFreeText() throws {
        let dir = try makeTempDir("logreal")
        let log = Log(category: .pipeline, directory: dir)
        log.info("capture_discarded", ["why": .code("tap_too_short")])
        log.error("engine_failed", ["error": .code("una frase dictada con espacios")])      // se redacta en el origen
        let m = LogModel(directory: dir)
        XCTAssertEqual(m.entries.count, 2); XCTAssertEqual(m.entries[0].message, "Toque corto: no se transcribe")
        XCTAssertTrue(m.entries[1].isError); XCTAssertEqual(m.entries[1].fields, "error=<redactado>")
        XCTAssertNotNil(m.entries[0].date, "el formato del escritor real se lee bien")
    }
}
