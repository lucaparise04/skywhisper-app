import XCTest
@testable import SkyWhisperCore

/// Los textos de (Inicio, el menú de la barra, el diálogo de salir, la bienvenida, Registros) en es, it y en.
/// Dentro de XCTest el idioma por omisión es español; aquí se pide cada idioma con `withLanguage`.
final class I18nPhase3aTests: XCTestCase {
    private let langs = ["es", "it", "en"]
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    /// ICU pone un espacio fino (U+202F) delante de «AM»/«PM»: se compara con un espacio normal.
    private func plain(_ s: String) -> String { s.replacingOccurrences(of: "\u{202F}", with: " ") }

    private func ok(_ s: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(s.trimmingCharacters(in: .whitespaces).isEmpty, "\(what): vacío", file: file, line: line)
        XCTAssertFalse(s.contains("⟦"), "\(what): falta la clave → \(s)", file: file, line: line)
    }

    // MARK: el menú de la barra

    private func menu(missing: [(code: String, title: String)] = [], tap: Bool = false, esc: Bool = false, recent: Int = 2, engine: EngineStatus = .ready) -> StatusMenuSpec {
        let state = StatusMenuSpec.idleStateText(engine: engine, hotkeyName: "⌘ derecho", missingPermission: !missing.isEmpty)
        return StatusMenuSpec.make(stateText: state, missing: missing, tapNotListening: tap, escUnavailable: esc,
                                   recent: (0..<recent).map { .init(id: "i\($0)", text: "texto \($0)") }, cleanupEnabled: true)
    }

    func testMenuTitlesInThreeLanguages() {
        XCTAssertEqual(menu().titles, ["Listo · ⌘ derecho", "Abrir SkyWhisper", "Copiar el último dictado", "Pegar el último dictado", "Corregir el último dictado…", "Últimos dictados",
                                       "Biblioteca…", "Diccionario…", "Estilo…", "Ajustes…", "Registros…", "Limpiar lo que dictas", "Abrir carpeta de datos", "Salir de SkyWhisper"],
                       "en español el menú sigue igual que hoy")
        XCTAssertEqual(L10n.withLanguage("it") { menu().titles },
                       ["Pronto · ⌘ derecho", "Apri SkyWhisper", "Copia l'ultima dettatura", "Incolla l'ultima dettatura", "Correggi l'ultima dettatura…", "Ultime dettature",
                        "Libreria…", "Dizionario…", "Stile…", "Impostazioni…", "Registri…", "Pulisci ciò che detti", "Apri la cartella dei dati", "Esci da SkyWhisper"])
        XCTAssertEqual(L10n.withLanguage("en") { menu().titles },
                       ["Ready · ⌘ derecho", "Open SkyWhisper", "Copy the last dictation", "Paste the last dictation", "Correct the last dictation…", "Recent dictations",
                        "Library…", "Dictionary…", "Style…", "Settings…", "Logs…", "Clean up what you dictate", "Open data folder", "Quit SkyWhisper"])
    }

    func testMenuWithMissingPermissionsAndNotesInThreeLanguages() {
        let missing = [(code: "accessibility", title: L10n.withLanguage("es") { L("platform.permission.accessibility") })]
        XCTAssertEqual(menu(missing: missing).titles[1], "Falta el permiso de Accesibilidad — abrir el panel")
        XCTAssertEqual(L10n.withLanguage("it") { menu(missing: [(code: "microphone", title: L("platform.permission.microphone"))]).titles[0...1].map { $0 } },
                       ["Manca un'autorizzazione", "Autorizzazione mancante: Microfono — apri il pannello"])
        XCTAssertEqual(L10n.withLanguage("en") { menu(missing: [(code: "microphone", title: L("platform.permission.microphone"))]).titles[0...1].map { $0 } },
                       ["A permission is missing", "Missing permission: Microphone — open the panel"])
        for l in langs { L10n.withLanguage(l) {
            let tap = menu(tap: true).titles, esc = menu(esc: true).titles
            XCTAssertTrue(tap.contains(L("menu.tapNotListening")), l); XCTAssertTrue(esc.contains(L("menu.escNote")), l)
            for t in tap + esc + menu(engine: .preparing).titles + menu(engine: .down(.missingModel)).titles { ok(t, "\(l) menú") }
        } }
        XCTAssertEqual(L10n.withLanguage("it") { menu(esc: true).titles.first { $0.hasPrefix("Esc") } }, "Esc non annulla la dettatura: manca Accessibilità — apri il pannello")
    }

    /// El módulo de instalación escribe «Primeros pasos…» y «Buscar actualizaciones» en español; el menú los traduce por su acción.
    func testInstallEntriesFollowTheLanguage() {
        func withEntries() -> StatusMenuSpec {
            var s = menu(); let i = s.items.firstIndex { $0.action == .openDataFolder }!
            s.items.insert(contentsOf: [.init("Primeros pasos…", .openWelcome), .init("Buscar actualizaciones", .checkUpdates)], at: i + 1)
            return s.localizingInstallEntries()
        }
        func titles(_ s: StatusMenuSpec) -> [String] { s.items.filter { $0.action == .openWelcome || $0.action == .checkUpdates }.map(\.title) }
        XCTAssertEqual(titles(withEntries()), ["Primeros pasos…", "Buscar actualizaciones"])
        XCTAssertEqual(L10n.withLanguage("it") { titles(withEntries()) }, ["Per iniziare…", "Verifica aggiornamenti"])
        XCTAssertEqual(L10n.withLanguage("en") { titles(withEntries()) }, ["Getting Started…", "Check for Updates"])
        // Control −: sin esa llamada el italiano dejaría el español del módulo de instalación.
        var raw = menu(); raw.items.append(.init("Primeros pasos…", .openWelcome))
        XCTAssertEqual(L10n.withLanguage("it") { titles(raw) }, ["Primeros pasos…"])
    }

    func testQuitDialogAndMainMenuTextsExistInThreeLanguages() {
        for k in ["menu.quitDialog.title", "menu.quitDialog.text", "menu.quitDialog.keep", "menu.quitDialog.quit", "menu.main.edit", "menu.main.redo", "menu.main.cut",
                  "menu.main.paste", "menu.main.selectAll", "menu.main.window", "menu.main.closeWindow", "menu.main.minimize", "menu.open", "menu.quit"] {
            for l in langs { ok(L10n.withLanguage(l) { L(k) }, "\(l) \(k)") }
        }
        XCTAssertEqual(L("menu.quitDialog.title"), "¿Salir de SkyWhisper?")
        XCTAssertEqual(L10n.withLanguage("it") { [L("menu.quitDialog.title"), L("menu.quitDialog.keep"), L("menu.quitDialog.quit")] }, ["Vuoi uscire da SkyWhisper?", "Continua a dettare", "Esci"])
        XCTAssertEqual(L10n.withLanguage("en") { [L("menu.quitDialog.title"), L("menu.quitDialog.keep"), L("menu.quitDialog.quit")] }, ["Quit SkyWhisper?", "Keep dictating", "Quit"])
    }

    // MARK: Inicio

    private func home(ready: Bool = true, engine: EngineStatus? = nil, perms: [String: Bool] = [:], rows: [RecordingRow] = []) throws -> HomeModel {
        let kinds = [("microphone", "Micrófono"), ("accessibility", "Accesibilidad"), ("inputMonitoring", "Monitorización de entrada")]
        let dir = try makeTempDir("p3a-home"); let h = try HistoryStore(url: dir.appendingPathComponent("h.sqlite"), reserveBytes: testReserveBytes)
        for r in rows { try h.insert(r) }
        return HomeModel(history: h, hotkey: { HotkeyChoice.rightCommand.setting }, engineReady: { ready }, engineStatus: engine.map { e in { e } },
                         permissions: { kinds.map { PermissionRow(id: $0.0, title: $0.1, purpose: "x", granted: perms[$0.0] ?? true) } },
                         now: { self.date("2026-12-16T12:00:00Z") }, calendar: utc, region: Locale(identifier: "es_ES"))
    }

    func testHomeHeadingsTaglinesAndSidebarInThreeLanguages() throws {
        let ready = try home(), prep = try home(ready: false), mic = try home(perms: ["microphone": false]), acc = try home(perms: ["accessibility": false])
        let inp = try home(perms: ["inputMonitoring": false]), down = try home(engine: .down(.died))
        XCTAssertEqual(ready.heading, "Listo para dictar")
        XCTAssertEqual(L10n.withLanguage("it") { [ready.heading, prep.heading, mic.heading, down.heading] }, ["Pronto per dettare", "Preparazione del motore…", "Manca un'autorizzazione", "Il motore non è pronto"])
        XCTAssertEqual(L10n.withLanguage("en") { [ready.heading, prep.heading, mic.heading, down.heading] }, ["Ready to dictate", "Getting the engine ready…", "A permission is missing", "The engine isn't ready"])
        XCTAssertEqual(L10n.withLanguage("it") { [ready.sidebarStatus, prep.sidebarStatus, mic.sidebarStatus] }, ["Pronto: ⌘ derecho", "Preparazione…", "Manca un'autorizzazione"])
        for l in langs { L10n.withLanguage(l) {
            let all = [ready, prep, mic, acc, inp, down]
            for m in all { ok(m.heading, "\(l) heading"); ok(m.tagline, "\(l) tagline"); ok(m.sidebarStatus, "\(l) sidebar") }
            XCTAssertEqual(Set(all.map(\.tagline)).count, 6, "\(l): seis frases distintas")
        } }
        XCTAssertTrue(L10n.withLanguage("it") { acc.tagline }.contains("Accessibilità"))
        XCTAssertTrue(L10n.withLanguage("en") { inp.tagline }.contains("Input Monitoring"))
        XCTAssertTrue(L10n.withLanguage("it") { down.tagline }.contains("Libreria"), "el motor caído manda a la Libreria, no a la Biblioteca")
    }

    func testHomeUsageSentencesAndPluralsInThreeLanguages() throws {
        func row(_ at: String, _ words: Int, _ ms: Int) -> RecordingRow { RecordingRow(createdAt: date(at), durationMs: ms, modelName: "m", rawResult: "t", llmResult: nil, wordCount: words, source: "dictation") }
        let m = try home(rows: [row("2026-12-16T08:00:00Z", 1, 60_000), row("2026-12-16T09:00:00Z", 1, 60_000)])
        let one = try home(rows: [row("2026-12-16T08:00:00Z", 1, 60_000)])
        XCTAssertEqual(m.todaySentence.dictations, "2\u{00A0}dictados"); XCTAssertEqual(one.todaySentence.dictations, "1\u{00A0}dictado")
        XCTAssertEqual(L10n.withLanguage("it") { [m.todaySentence.dictations, one.todaySentence.dictations, one.todaySentence.words, m.todaySentence.minutes] },
                       ["2\u{00A0}dettature", "1\u{00A0}dettatura", "1\u{00A0}parola", "2\u{00A0}minuti"])
        XCTAssertEqual(L10n.withLanguage("en") { [m.todaySentence.dictations, one.todaySentence.dictations, one.todaySentence.words, m.todaySentence.minutes] },
                       ["2\u{00A0}dictations", "1\u{00A0}dictation", "1\u{00A0}word", "2\u{00A0}minutes"])
        XCTAssertEqual(m.weekFootnote, "En los últimos 7 días, 2\u{00A0}dictados y 2\u{00A0}palabras.")
        XCTAssertEqual(L10n.withLanguage("it") { m.weekFootnote }, "Negli ultimi 7 giorni: 2\u{00A0}dettature e 2\u{00A0}parole.")
        XCTAssertEqual(L10n.withLanguage("en") { m.weekFootnote }, "In the last 7 days: 2\u{00A0}dictations and 2\u{00A0}words.")
        // El número agrupado del idioma: 1.038 / 1.038 / 1,038
        XCTAssertEqual(Lcount("home.nb.words", 1038), "1.038\u{00A0}palabras")
        XCTAssertEqual(L10n.withLanguage("it") { Lcount("home.nb.words", 1038) }, "1.038\u{00A0}parole")
        XCTAssertEqual(L10n.withLanguage("en") { Lcount("home.nb.words", 1038) }, "1,038\u{00A0}words")
    }

    /// «Hoy a las 11:00 · 6,0 s · 10 palabras» en español; la fecha de otro día con el nombre del mes del idioma; la hora la fija la plantilla del idioma.
    func testHomeLastMetaFollowsTheLanguage() throws {
        let card = { (at: String) in LastDictationCard(id: "a", text: "t", createdAt: self.date(at), durationMs: 6_000, wordCount: 10) }
        let m = try home()
        XCTAssertEqual(m.lastMeta(card("2026-12-16T11:00:00Z")), "Hoy a las 11:00 · 6,0 s · 10\u{00A0}palabras")
        XCTAssertEqual(L10n.withLanguage("it") { m.lastMeta(card("2026-12-16T11:00:00Z")) }, "Oggi, 11:00 · 6,0 s · 10\u{00A0}parole")
        XCTAssertEqual(plain(L10n.withLanguage("en") { m.lastMeta(card("2026-12-16T11:00:00Z")) }), "Today at 11:00 · 6.0 s · 10\u{00A0}words", "la hora sigue a la región (es_ES: 24 h), no al idioma")
        XCTAssertTrue(m.lastMeta(card("2026-12-15T09:05:00Z")).hasPrefix("Ayer a las 9:05"))
        XCTAssertTrue(L10n.withLanguage("it") { m.lastMeta(card("2026-12-15T09:05:00Z")) }.hasPrefix("Ieri, 09:05"))
        XCTAssertTrue(plain(L10n.withLanguage("en") { m.lastMeta(card("2026-12-15T09:05:00Z")) }).hasPrefix("Yesterday at 09:05"))
        XCTAssertTrue(m.lastMeta(card("2026-12-11T09:05:00Z")).hasPrefix("11 de diciembre a las 9:05"))
        XCTAssertTrue(L10n.withLanguage("it") { m.lastMeta(card("2026-12-11T09:05:00Z")) }.hasPrefix("11 dicembre, 09:05"))
        XCTAssertTrue(plain(L10n.withLanguage("en") { m.lastMeta(card("2026-12-11T09:05:00Z")) }).hasPrefix("December 11 at 09:05"))
    }

    // MARK: Registros (LogCatalog)

    func testLogCatalogPartsAndPhrasesInThreeLanguages() {
        XCTAssertEqual([LogCatalog.part("pipeline"), LogCatalog.part("asr")], ["Dictado", "Motor"])
        XCTAssertEqual(L10n.withLanguage("it") { [LogCatalog.part("pipeline"), LogCatalog.part("asr"), LogCatalog.part("permissions"), LogCatalog.part("storage")] }, ["Dettatura", "Motore", "Autorizzazioni", "Dati"])
        XCTAssertEqual(L10n.withLanguage("en") { [LogCatalog.part("pipeline"), LogCatalog.part("asr"), LogCatalog.part("permissions"), LogCatalog.part("storage")] }, ["Dictation", "Engine", "Permissions", "Data"])
        XCTAssertEqual(LogCatalog.part("categoria_nueva"), "categoria_nueva", "una parte desconocida se enseña tal cual")
        XCTAssertEqual(LogCatalog.message(event: "capture_discarded", fields: "why=tap_too_short"), "Toque corto: no se transcribe")
        XCTAssertEqual(L10n.withLanguage("it") { LogCatalog.message(event: "capture_discarded", fields: "why=cancel") }, "Annullato con Esc")
        XCTAssertEqual(L10n.withLanguage("en") { LogCatalog.message(event: "capture_discarded", fields: "why=other_key") }, "Another key: not transcribed")
        XCTAssertEqual(L10n.withLanguage("it") { LogCatalog.message(event: "capture_discarded", fields: "") }, "Dettatura scartata")
        XCTAssertEqual(L10n.withLanguage("it") { LogCatalog.message(event: "dictation_done", fields: "words=24") }, "Dettatura incollata")
        XCTAssertEqual(L10n.withLanguage("en") { LogCatalog.message(event: "bias_truncated", fields: "") }, "Dictionary trimmed: it doesn't fit whole in the engine")
        for l in langs { XCTAssertEqual(L10n.withLanguage(l) { LogCatalog.message(event: "un_evento_que_no_existe", fields: "") }, "un_evento_que_no_existe", "control −: el código sin frase sale tal cual en \(l)") }
    }

    /// Cada frase de Registros del español existe en italiano e inglés, distinta de la del español (el catálogo ya comprueba claves y marcadores; aquí, que el código la pide).
    func testEveryLogPhraseIsTranslated() throws {
        let src = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/SkyWhisperCore/Resources/es.lproj/Logs.strings"), encoding: .utf8)
        let re = try NSRegularExpression(pattern: #"^"(logs\.(?:msg|discard)\.[A-Za-z_0-9]+)" = "#, options: .anchorsMatchLines)
        let keys = re.matches(in: src, range: NSRange(src.startIndex..., in: src)).map { String(src[Range($0.range(at: 1), in: src)!]) }
        XCTAssertGreaterThan(keys.count, 55, "el escaneo encuentra las frases")
        for k in keys { for l in ["it", "en"] {
            let t = try XCTUnwrap(L10n.raw(k, language: l), "\(k) en \(l)")
            XCTAssertNotEqual(t, L10n.raw(k, language: "es"), "\(k): \(l) igual al español")
        } }
    }

    func testLogCountTextFollowsTheLanguage() throws {
        let dir = try makeTempDir("p3a-log")
        let lines = (0..<700).map { "2026-12-15T12:41:\(String(format: "%02d", $0 % 60)).000Z info asr engine_started n=\($0)" }
        try (lines.joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent("skywhisper.log"), atomically: true, encoding: .utf8)
        let m = LogModel(directory: dir)
        XCTAssertEqual(m.countText, "Últimas 500 de 700 líneas")
        XCTAssertEqual(L10n.withLanguage("it") { m.countText }, "Ultime 500 di 700 righe")
        XCTAssertEqual(L10n.withLanguage("en") { m.countText }, "Last 500 of 700 lines")
        m.search = "n=69"
        XCTAssertEqual(L10n.withLanguage("it") { m.countText }, "11 righe"); XCTAssertEqual(L10n.withLanguage("en") { m.countText }, "11 lines")
        m.search = "n=699"; XCTAssertEqual(L10n.withLanguage("it") { m.countText }, "1 riga"); XCTAssertEqual(m.countText, "1 línea")
    }

    // MARK: la bienvenida (sus claves; el arnés de capturas comprueba lo pintado)

    func testWelcomeTextsWithArguments() {
        XCTAssertEqual(L("welcome.step", 2, 6), "Paso 2 de 6")
        XCTAssertEqual(L10n.withLanguage("it") { L("welcome.step", 2, 6) }, "Passo 2 di 6")
        XCTAssertEqual(L10n.withLanguage("en") { L("welcome.step", 2, 6) }, "Step 2 of 6")
        XCTAssertEqual(L("welcome.ribbon", 42), "Descargando la limpieza 42 %. Ya puedes dictar.")
        XCTAssertEqual(L10n.withLanguage("en") { L("welcome.ribbon", 42) }, "Downloading cleanup, 42%. You can dictate now.")
        XCTAssertEqual(L10n.withLanguage("it") { L("welcome.ribbon", 42) }, "Download della pulizia in corso: 42%. Puoi già dettare.")
        XCTAssertEqual(L10n.withLanguage("it") { L("welcome.progress", "0,6 GB", "1,6 GB") }, "0,6 GB di 1,6 GB")
        XCTAssertEqual(L10n.withLanguage("en") { L("welcome.etaMinutes", 5) }, "about 5 min")
        XCTAssertEqual(L10n.withLanguage("it") { L("welcome.failure.server", 503) }, "Il server non l'ha consegnato (codice 503). Premi «Riprova» tra qualche minuto.")
        XCTAssertEqual(L10n.withLanguage("it") { L("welcome.notReadyLead", "la voce, Microfono") }, "Manca ancora: la voce, Microfono. Puoi tornare ai passaggi precedenti.")
    }
}
