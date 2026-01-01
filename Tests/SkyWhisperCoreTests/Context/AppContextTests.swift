import XCTest
@testable import SkyWhisperCore

/// F3b · 5.5 contexto de la app y modo privado. Todo con un «app delantera» falsa, un pegado falso y Accesibilidad falsa: sin teclas ni ventanas.
final class AppContextTests: XCTestCase {
    /// 20 muestras: (identificador de paquete, lo que debe salir). Los ocho conocidos con sus identificadores reales (medidos en esta Mac), variantes y desconocidos.
    private let samples: [(String?, AppKind)] = [
        ("com.microsoft.VSCode", .vscode), ("com.microsoft.VSCodeInsiders", .vscode), ("com.todesktop.230313mzl4w4u92", .vscode),
        ("com.apple.Terminal", .terminal), ("com.googlecode.iterm2", .terminal),
        ("com.anthropic.claudefordesktop", .claude),
        ("com.apple.Safari", .safari), ("com.apple.SafariTechnologyPreview", .safari),
        ("com.apple.Notes", .notes),
        ("com.apple.MobileSMS", .messages), ("net.whatsapp.WhatsApp", .messages), ("com.tinyspeck.slackmacgap", .messages),
        ("com.apple.finder", .finder),
        ("com.apple.systempreferences", .systemSettings),
        ("com.apple.mail", .mail), ("com.microsoft.Outlook", .mail),
        ("com.example.desconocida", .other), ("com.apple.calculator", .other), (nil, .other), ("", .other),
    ]

    private func hits(_ ctx: AppContext) -> Int { samples.filter { ctx.profile(forBundleID: $0.0).kind == $0.1 }.count }

    func testIdentifiesTheActiveAppAtLeast19Of20() {
        XCTAssertEqual(samples.count, 20)
        XCTAssertGreaterThanOrEqual(hits(.factory), 19, "la tabla de fábrica reconoce ≥ 19 de 20")
        XCTAssertEqual(hits(.factory), 20)
    }

    /// Control −: una tabla que marca todas las apps como la misma no llega al listón.
    func testControlNegativeAllAppsTheSameFails() {
        let same = AppContext(entries: [(samples.compactMap(\.0).filter { !$0.isEmpty }, AppProfile(kind: .notes))])
        XCTAssertLessThan(hits(same), 19)
        let none = AppContext(entries: [])
        XCTAssertLessThan(hits(none), 19)
    }

    func testCategoriesOfFactoryTable() {
        let c = AppContext.factory
        XCTAssertEqual(c.profile(forBundleID: "com.apple.mail").category, .email)
        XCTAssertEqual(c.profile(forBundleID: "com.apple.MobileSMS").category, .messaging)
        XCTAssertEqual(c.profile(forBundleID: "com.microsoft.VSCode").category, .code)
        XCTAssertEqual(c.profile(forBundleID: "com.apple.Terminal").category, .code)
        XCTAssertNil(c.profile(forBundleID: "com.apple.Safari").category)
    }

    // MARK: modo de pegado

    private final class ModeSink: TextSink, @unchecked Sendable {
        let box: PasteModeBox; private(set) var seen: [PasteMode] = []
        init(_ box: PasteModeBox) { self.box = box }
        func insert(_ text: String) -> PasteOutcome { seen.append(box.mode); return .pasted }
    }

    func testPasteModeOfEachAppIsAppliedAndFactoryKeepsCommandV() {
        let box = PasteModeBox(), inner = ModeSink(box)
        var front: String? = "com.apple.Notes"
        // Tabla de prueba: Notas pega «adaptando el estilo»; el resto, como siempre.
        let table = AppContext(entries: [(["com.apple.Notes"], AppProfile(kind: .notes, pasteMode: .matchStyle))])
        let sink = ContextSink(inner: inner, box: box, frontBundleID: { front }, enabled: { true }, context: { table })
        _ = sink.insert("a"); front = "com.apple.Safari"; _ = sink.insert("b")
        XCTAssertEqual(inner.seen, [.matchStyle, .standard])
        XCTAssertEqual(box.mode, .standard, "al acabar vuelve a ⌘V: «Volver a pegar» no hereda el modo")
        // De fábrica, las ocho usan ⌘V (lo de hoy).
        let f = ContextSink(inner: inner, box: box, frontBundleID: { front }, enabled: { true })
        for id in ["com.microsoft.VSCode", "com.apple.Terminal", "com.anthropic.claudefordesktop", "com.apple.Safari", "com.apple.Notes",
                   "com.apple.MobileSMS", "com.apple.finder", "com.apple.systempreferences"] { front = id; _ = f.insert("x") }
        XCTAssertEqual(Set(inner.seen.suffix(8)), [.standard])
        XCTAssertEqual(f.lookups, 8)
    }

    func testReadContextOffLooksAtNoApp() {
        let box = PasteModeBox(), inner = ModeSink(box)
        let table = AppContext(entries: [(["com.apple.Notes"], AppProfile(kind: .notes, pasteMode: .matchStyle))])
        var asked = 0
        let sink = ContextSink(inner: inner, box: box, frontBundleID: { asked += 1; return "com.apple.Notes" }, enabled: { false }, context: { table })
        _ = sink.insert("a")
        XCTAssertEqual(asked, 0, "con la lectura apagada no se pregunta qué app hay delante")
        XCTAssertEqual(inner.seen, [.standard])
    }

    // MARK: Accesibilidad

    func testReadContextOffMakesZeroAccessibilityQueries() {
        for on in [false, true] {
            let access = FakeAccess(); access.field = FakeField("abre brisa montes hoy")
            let gated = GatedFieldAccess(inner: access, enabled: { on })
            let clock = ManualClock(start: 1)
            let w = CorrectionWatcher(access: gated, clock: clock, autoPoll: false, enabled: { true }) { _, _ in }
            for _ in 0..<10 { w.begin(pasted: "abre brisa montes hoy"); clock.advance(1); w.tick() }
            if on { XCTAssertGreaterThan(access.focusQueries, 0, "control −: encendido sí pregunta") }
            else { XCTAssertEqual(access.focusQueries, 0, "apagado: 0 consultas a Accesibilidad en 10 dictados") }
        }
    }

    /// La puerta por sí sola: apagada, cada una de sus tres preguntas se queda sin llegar a Accesibilidad.
    func testGateAnswersWithoutAskingWhenOff() {
        let access = FakeAccess(); access.field = FakeField("x")
        let off = GatedFieldAccess(inner: access, enabled: { false })
        for _ in 0..<10 { XCTAssertNil(off.focusedField()); XCTAssertNil(off.frontPid()); XCTAssertTrue(off.secureInputEnabled()) }
        XCTAssertEqual(access.focusQueries, 0, "0 consultas al campo activo")
        let on = GatedFieldAccess(inner: access, enabled: { true })
        XCTAssertNotNil(on.focusedField()); XCTAssertEqual(on.frontPid(), 100); XCTAssertEqual(access.focusQueries, 1, "control −: encendida sí pregunta")
    }

    // MARK: modo privado

    private func tenDictations(noSave: Bool) throws -> (rows: Int, audios: Int, pasted: Int) {
        var cfg = DictationController.Config(); cfg.noSave = noSave
        let rig = try GestureRig(config: cfg)
        for _ in 0..<10 { rig.tap(hold: 0.5); rig.down(); rig.wait(0.5); rig.up(); rig.wait(0.6); rig.tick(); rig.settle() }
        return (rig.rows(), rig.recordingDirs(), rig.sink.inserted.count)
    }

    func testPrivateModeTenDictationsLeaveNoRowAndNoAudio() throws {
        let r = try tenDictations(noSave: true)
        XCTAssertGreaterThanOrEqual(r.pasted, 10, "se pegan igual")
        XCTAssertEqual(r.rows, 0); XCTAssertEqual(r.audios, 0)
    }

    /// Control −: con los valores de fábrica, los mismos dictados sí se guardan.
    func testControlNegativeFactoryValuesSaveEverything() throws {
        let r = try tenDictations(noSave: false)
        XCTAssertEqual(r.rows, r.pasted); XCTAssertEqual(r.audios, r.pasted); XCTAssertGreaterThanOrEqual(r.rows, 10)
    }

    func testPrivateModeAlsoDropsAudioWhenTranscriptionFails() throws {
        var cfg = DictationController.Config(); cfg.noSave = true
        let t = FakeTranscriber(); t.shouldFail = true
        let rig = try GestureRig(transcriber: t, config: cfg)
        rig.down(); rig.wait(0.6); rig.up(); rig.wait(0.6); rig.tick(); rig.settle()
        XCTAssertEqual(rig.rows(), 0); XCTAssertEqual(rig.recordingDirs(), 0, "ni el audio de un dictado que falló")
    }

    // MARK: ajustes

    func testSettingsFactoryAndRoundTrip() throws {
        let s = Settings()
        XCTAssertFalse(s.privateMode); XCTAssertTrue(s.readAppContext); XCTAssertTrue(s.categoryPrompts.isEmpty)
        var m = s; m.privateMode = true; m.readAppContext = false; m.categoryPrompts = ["email": "Saluda.", "code": "Tal cual."]
        let url = try makeTempDir("context-settings").appendingPathComponent("settings.json")
        try SettingsStore.save(m, to: url)
        let back = SettingsStore.load(from: url).settings
        XCTAssertEqual(back.privateMode, true); XCTAssertEqual(back.readAppContext, false); XCTAssertEqual(back.categoryPrompts, ["email": "Saluda.", "code": "Tal cual."])
        // un archivo antiguo sin las claves nuevas queda con los valores de fábrica
        try SettingsStore.save(Settings(), to: url)
        var raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        raw["privacy"] = nil; var st = raw["style"] as! [String: Any]; st["categories"] = nil; raw["style"] = st
        let old = SettingsStore.parse(try JSONSerialization.data(withJSONObject: raw)).settings
        XCTAssertEqual(old.privateMode, false); XCTAssertEqual(old.readAppContext, true); XCTAssertTrue(old.categoryPrompts.isEmpty)
    }
}
