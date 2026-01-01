import XCTest
@testable import SkyWhisperCore

/// F3a · 5.4 (reglas del atajo, «pegar el último» y su fila de Ajustes) y 5.1 (el troceador), sin teclas ni portapapeles reales.
final class PasteRulesTests: XCTestCase {
    private let cmdRight = HotkeySetting.rightCommand, optRight = HotkeySetting.rightOption
    private let ctrlRight = HotkeySetting(keyCode: 62, deviceMask: 0x2000)

    // MARK: 5.4 · la combinación

    func testTheFactoryShortcutIsValidAgainstEveryDictationKeyThatIsOffered() {
        for d in [cmdRight, optRight, HotkeySetting(keyCode: 63, deviceMask: 0x800000), HotkeySetting(keyCode: 105, deviceMask: 0)] {
            XCTAssertEqual(ShortcutRules.check(.factory, dictation: d), .valid, d.displayName)
        }
        XCTAssertEqual(ShortcutKey.factory.displayName, "⌃⇧V")
    }

    /// Criterio 5.4: el atajo elegido no choca con la tecla del dictado ni con ⌘C/⌘V/⌘Z (y los demás de siempre).
    func testItNeverCollidesWithCopyPasteUndoOrTheDictationKey() {
        for (code, name) in [(8, "⌘C"), (9, "⌘V"), (6, "⌘Z"), (7, "⌘X"), (0, "⌘A")] {
            guard case .rejected = ShortcutRules.check(ShortcutKey(keyCode: code, mods: .command), dictation: optRight) else { return XCTFail(name) }
        }
        guard case .rejected = ShortcutRules.check(ShortcutKey(keyCode: 6, mods: [.command, .shift]), dictation: optRight) else { return XCTFail("⌘⇧Z") }
        XCTAssertFalse(ShortcutRules.reserved.contains(.factory))
        // La tecla de dictar es ⌘ derecho: ninguna combinación con ⌘ vale (la pulsaría); con ⌥ derecho, ninguna con ⌥.
        guard case .rejected = ShortcutRules.check(ShortcutKey(keyCode: 2, mods: [.command, .control]), dictation: cmdRight) else { return XCTFail("dictar ⌘ + ⌘D") }
        guard case .rejected = ShortcutRules.check(ShortcutKey(keyCode: 2, mods: [.option, .control]), dictation: optRight) else { return XCTFail("dictar ⌥ + ⌥D") }
        guard case .rejected = ShortcutRules.check(.factory, dictation: HotkeySetting(keyCode: 60, deviceMask: 0x4)) else { return XCTFail("dictar ⇧") }
        guard case .rejected = ShortcutRules.check(.factory, dictation: ctrlRight) else { return XCTFail("dictar ⌃") }
        XCTAssertEqual(ShortcutRules.check(ShortcutKey(keyCode: 2, mods: [.option, .control]), dictation: cmdRight), .valid)
    }

    func testAShortcutNeedsAModifierAndAKnownKeyAndEscCancels() {
        guard case .rejected = ShortcutRules.check(ShortcutKey(keyCode: 9, mods: []), dictation: cmdRight) else { return XCTFail("sin modificador") }
        guard case .rejected = ShortcutRules.check(ShortcutKey(keyCode: 9, mods: .shift), dictation: cmdRight) else { return XCTFail("solo ⇧") }
        guard case .rejected = ShortcutRules.check(ShortcutKey(keyCode: 49, mods: .control), dictation: cmdRight) else { return XCTFail("espacio") }
        XCTAssertEqual(ShortcutRules.check(ShortcutKey(keyCode: 53, mods: .control), dictation: cmdRight), .cancelled)
        XCTAssertEqual(ShortcutRules.check(ShortcutKey(keyCode: 105, mods: .control), dictation: cmdRight), .valid, "F13 con ⌃")
    }

    // MARK: 5.4 · pegar el último

    func testPasteLastPastesTheWholeLastTextOnceAfterWaitingForTheKeysToBeReleased() {
        let sink = FakeSink(); var order: [String] = []
        let long = String(repeating: "Esto es el último dictado, entero. ", count: 30)
        let r = PasteLast.run(lastText: { long }, sink: sink, waitReleased: { order.append("espera") })
        XCTAssertEqual(r, .pasted(.pasted)); XCTAssertEqual(sink.inserted, [long], "íntegro y una sola vez"); XCTAssertEqual(order, ["espera"])
    }

    /// Control −: sin historial no se pega nada (ni se espera) y el resultado lo dice.
    func testControlEmptyHistoryPastesNothing() {
        for last in [nil, "", "  \n "] as [String?] {
            let sink = FakeSink(); var waited = false
            XCTAssertEqual(PasteLast.run(lastText: { last }, sink: sink, waitReleased: { waited = true }), .nothingToPaste)
            XCTAssertTrue(sink.inserted.isEmpty); XCTAssertFalse(waited)
        }
        XCTAssertEqual(PasteLast.noHistoryMessage, "No hay ningún dictado para pegar todavía.")
    }

    func testPasteLastReportsHowThePasteWentWithoutPretending() {
        let sink = FakeSink(); sink.outcome = .secureInput
        XCTAssertEqual(PasteLast.run(lastText: { "hola" }, sink: sink), .pasted(.secureInput))
    }

    // MARK: 5.4 · la fila de Ajustes

    func testThePickerSavesAValidCombinationAndRefusesABadOneKeepingListening() {
        let (access, box) = SettingsAccess.inMemory()
        let p = PasteLastPickerModel(settings: access)
        var listening: [Bool] = []; p.onListeningChanged = { listening.append($0) }
        XCTAssertEqual(p.name, "⌃⇧V")
        p.startListening()
        p.receiveKeyDown(keyCode: 8, mods: .command, autorepeat: false)                       // ⌘C
        XCTAssertNotNil(p.rejection); XCTAssertTrue(p.isListening); XCTAssertEqual(box.settings.pasteLast, PasteLastSetting())
        p.receiveKeyDown(keyCode: 9, mods: [.control, .command], autorepeat: true)            // repetición: se ignora
        XCTAssertEqual(box.saves, 0)
        p.receiveKeyDown(keyCode: 9, mods: [.control, .option], autorepeat: false)            // ⌃⌥V: lleva ⌥, la tecla de dictar de fábrica
        XCTAssertNotNil(p.rejection); XCTAssertTrue(p.isListening); XCTAssertEqual(box.saves, 0)
        p.receiveKeyDown(keyCode: 9, mods: [.control, .command], autorepeat: false)           // ⌃⌘V
        XCTAssertNil(p.rejection); XCTAssertFalse(p.isListening)
        XCTAssertEqual(box.settings.pasteLast.key, ShortcutKey(keyCode: 9, mods: [.control, .command])); XCTAssertEqual(p.name, "⌃⌘V")
        XCTAssertEqual(listening, [true, false])
        XCTAssertTrue(p.canRestore)
        p.turnOff(); XCTAssertFalse(box.settings.pasteLast.enabled); XCTAssertEqual(p.name, "Sin atajo")
        p.restoreDefault(); XCTAssertEqual(box.settings.pasteLast, PasteLastSetting()); XCTAssertFalse(p.canRestore)
        p.startListening(); p.receiveKeyDown(keyCode: 53, mods: [], autorepeat: false)         // Esc
        XCTAssertFalse(p.isListening); XCTAssertEqual(box.settings.pasteLast, PasteLastSetting())
    }

    func testTheShortcutIsRejectedAgainstTheDictationKeyInSettings() {
        var s = Settings(); s.hotkey = .rightCommand
        let (access, box) = SettingsAccess.inMemory(s)
        let p = PasteLastPickerModel(settings: access)
        p.startListening()
        p.receiveKeyDown(keyCode: 9, mods: [.command, .control], autorepeat: false)
        XCTAssertNotNil(p.rejection); XCTAssertEqual(box.settings.pasteLast, PasteLastSetting())
    }

    // MARK: 5.1 · el troceador

    private func sample(_ n: Int, seed: UInt64 = 7) -> String {
        var g = SeededRandom(seed: seed)
        let words = ["agente", "revisa", "el", "plano", "con", "cuidado", "añade", "pruebas", "ñandú", "canción", "y", "después", "avisa", "a", "todos", "—", "listo", "🙂"]
        var out = ""
        while out.count < n { out += words[Int(g.next() % UInt64(words.count))] + (g.next() % 17 == 0 ? "\n" : " ") }
        return String(out.prefix(n))
    }

    func testAShortTextIsNotChoppedEvenInATerminalAndALongOneIsNotChoppedElsewhere() {
        XCTAssertEqual(PasteChunker.plan(sample(100), frontBundleID: "com.apple.Terminal").count, 1, "100 caracteres no se trocean")
        XCTAssertEqual(PasteChunker.plan(sample(400), frontBundleID: "com.apple.Terminal").count, 1, "hasta el umbral, de una vez")
        for id in ["com.apple.TextEdit", "com.apple.Safari", nil] as [String?] {
            XCTAssertEqual(PasteChunker.plan(sample(700), frontBundleID: id), [sample(700)], "fuera de una terminal nada cambia (\(id ?? "ninguna"))")
        }
    }

    /// La tabla de apps de F3b y la de terminales de aquí no se separan: toda terminal que F3b conoce, el troceo también.
    func testEveryTerminalTheAppContextTableKnowsIsChoppedToo() {
        let theirs = AppContext.factory.entries.filter { $0.profile.kind == .terminal }.flatMap(\.bundleIDs)
        XCTAssertFalse(theirs.isEmpty)
        for id in theirs { XCTAssertTrue(TerminalApps.isTerminal(id), id) }
    }

    func testALongTextInATerminalGoesInOrderedSmallPiecesThatAddUpToTheExactText() {
        for id in ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty"] {
            for seed in 1...20 {
                let t = sample(700, seed: UInt64(seed))
                let parts = PasteChunker.plan(t, frontBundleID: id)
                XCTAssertGreaterThanOrEqual(parts.count, 3); XCTAssertEqual(parts.joined(), t, "ni se pierde ni se añade nada")
                XCTAssertTrue(parts.allSatisfy { $0.count <= PasteChunking().chunkChars && !$0.isEmpty })
            }
        }
    }

    func testItCutsAfterNewlinesAndSpacesNotInsideWordsAndNeverInsideAGrapheme() {
        let t = String(repeating: "ejecutores ", count: 60)                                             // 660: 240 no cae justo tras un espacio
        for p in PasteChunker.plan(t, frontBundleID: "com.apple.Terminal").dropLast() { XCTAssertTrue(p.hasSuffix(" "), "corta tras un espacio: «\(p.suffix(5))»") }
        let nl = (0..<10).map { _ in String(repeating: "x", count: 60) + "\n" }.joined()
        for p in PasteChunker.plan(nl, frontBundleID: "com.apple.Terminal").dropLast() { XCTAssertTrue(p.hasSuffix("\n")) }
        let emoji = String(repeating: "👨‍👩‍👧‍👦", count: 200)                                                  // una sola «letra» de 11 unidades
        let parts = PasteChunker.plan(emoji, frontBundleID: "com.apple.Terminal")
        XCTAssertEqual(parts.joined(), emoji); XCTAssertTrue(parts.allSatisfy { $0.count <= 240 && $0.allSatisfy { $0 == "👨‍👩‍👧‍👦" } })
        let solid = String(repeating: "a", count: 1000)                                                  // sin dónde cortar: corta en el tope
        XCTAssertEqual(PasteChunker.plan(solid, frontBundleID: "com.apple.Terminal").map(\.count), [240, 240, 240, 240, 40])
        XCTAssertEqual(PasteChunker.split("", maxChars: 10), [""])
    }
}

/// Generador con semilla (para que cada ejecución pruebe lo mismo).
struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state >> 33 }
}
