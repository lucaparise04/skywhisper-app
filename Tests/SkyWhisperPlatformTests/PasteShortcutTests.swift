import XCTest
import AppKit
import SkyWhisperCore
@testable import SkyWhisperPlatform

/// F3a · 5.4 «pegar el último» con el pegador de verdad (portapapeles con nombre propio, ⌘V falso) y 5.1 trozos en terminales con un receptor falso.
final class PasteShortcutTests: XCTestCase {
    private func board() -> NSPasteboard { NSPasteboard(name: NSPasteboard.Name("shortcuts.\(UUID().uuidString)")) }
    private func digest(_ pb: NSPasteboard) -> String { RealPasteboard(pb).snapshot(maxBytes: 1 << 30).digest() }

    /// Lo que el usuario tenía copiado: texto, una imagen y un tipo propio, de tamaños distintos por vuelta.
    private func seedClipboard(_ pb: NSPasteboard, _ i: Int) {
        pb.clearContents()
        let it = NSPasteboardItem()
        it.setString("LO DEL USUARIO \(i) " + String(repeating: "ñ", count: i * 7), forType: .string)
        it.setData(Data((0..<(512 + i * 97)).map { UInt8(truncatingIfNeeded: $0 &* (i + 3)) }), forType: NSPasteboard.PasteboardType("public.tiff"))
        it.setData(Data([1, 2, 3, UInt8(i)]), forType: NSPasteboard.PasteboardType("com.ejemplo.propio"))
        pb.writeObjects([it])
    }

    // MARK: 5.4

    /// Criterio 5.4: 20 de 20 pegan el último texto íntegro y el portapapeles vuelve byte a byte.
    func testTwentyOfTwentyPasteTheLastTextWholeAndTheClipboardComesBackByteForByte() {
        var ok = 0
        for i in 0..<20 {
            let pb = board(); defer { pb.clearContents() }
            seedClipboard(pb, i)
            let before = digest(pb)
            let last = "Último dictado número \(i): " + String(repeating: "texto con acentos y ñ, ", count: 3 + i * 5)
            var seen: String?; var posts = 0
            let paster = Paster(board: RealPasteboard(pb), secureInput: { false }, postPaste: { posts += 1; seen = pb.string(forType: .string); return true },
                                sleep: { _ in }, frontBundleID: { "com.apple.TextEdit" })
            let r = PasteLast.run(lastText: { last }, sink: paster)
            if r == .pasted(.pasted), seen == last, posts == 1, digest(pb) == before { ok += 1 }
            else { XCTFail("vuelta \(i): \(r), vio=\(String(describing: seen).prefix(30)), pegados=\(posts), igual=\(digest(pb) == before)") }
        }
        print("F3A 5.4 pegar el último (pegador falso): \(ok)/20")
        XCTAssertGreaterThanOrEqual(ok, 19)
    }

    /// Control −: con el historial vacío, 0 pegados, nada tocado y el aviso listo.
    func testControlEmptyHistoryPastesNothingAndTouchesNothing() {
        var pasted = 0
        for i in 0..<20 {
            let pb = board(); defer { pb.clearContents() }
            seedClipboard(pb, i)
            let before = digest(pb), changes = pb.changeCount
            var posts = 0
            let paster = Paster(board: RealPasteboard(pb), secureInput: { false }, postPaste: { posts += 1; return true }, sleep: { _ in })
            let r = PasteLast.run(lastText: { nil }, sink: paster)
            XCTAssertEqual(r, .nothingToPaste); pasted += posts
            XCTAssertEqual(digest(pb), before); XCTAssertEqual(pb.changeCount, changes, "ni se escribe en el portapapeles")
        }
        print("F3A 5.4 control − (historial vacío): \(pasted) pegados de 20")
        XCTAssertEqual(pasted, 0)
    }

    /// Una app que se queda con el portapapeles (el usuario copió otra cosa a medias): no se pisa y el resultado lo dice.
    func testAClipboardChangedMidPasteIsNotOverwritten() {
        let pb = board(); defer { pb.clearContents() }
        seedClipboard(pb, 1)
        let paster = Paster(board: RealPasteboard(pb), secureInput: { false }, postPaste: { pb.clearContents(); pb.setString("NUEVO", forType: .string); return true }, sleep: { _ in })
        XCTAssertEqual(PasteLast.run(lastText: { "x" }, sink: paster), .pasted(.clipboardChanged))
        XCTAssertEqual(pb.string(forType: .string), "NUEVO")
    }

    /// El registro real del atajo global con el sistema (sin pulsar ninguna tecla): se puede poner, una segunda copia no puede quedarse con la misma
    /// combinación, y al quitarla queda libre. Combinación rara (⌃⌥⇧⌘F20) para no chocar con nada.
    func testTheSystemRegistrationIsRealAndExclusive() {
        let key = ShortcutKey(keyCode: 90, mods: [.control, .option, .shift, .command])
        let a = GlobalShortcut(onPress: {}), b = GlobalShortcut(onPress: {})
        defer { a.unregister(); b.unregister() }
        XCTAssertTrue(a.register(key)); XCTAssertTrue(a.isRegistered)
        XCTAssertFalse(b.register(key), "otra app (o copia) ya tiene esa combinación"); XCTAssertFalse(b.isRegistered)
        a.unregister(); XCTAssertFalse(a.isRegistered)
        XCTAssertTrue(b.register(key), "al quitarla queda libre")
        XCTAssertEqual(GlobalShortcut.carbonModifiers([.control, .shift]), UInt32(4096 + 512))
    }

    // MARK: 5.1 · receptor falso

    /// Un programa en una terminal que solo guarda `capacity` caracteres sin leer y los lee a `rate` por segundo (lo que se desborda se pierde, como
    /// un agente que está dibujando mientras llega el texto). Repite lo que recibió.
    final class Receiver {
        let capacity: Int, rate: Double
        var now = 0.0, level = 0.0, got = ""
        init(capacity: Int = 256, rate: Double = 1500) { self.capacity = capacity; self.rate = rate }
        func advance(_ s: TimeInterval) { now += s; level = max(0, level - s * rate) }
        func receive(_ text: String) {
            let room = max(0, capacity - Int(level.rounded(.up)))
            let take = Array(text).prefix(room)
            got += String(take); level += Double(take.count)
        }
    }

    private func longText(_ i: Int) -> String {
        var g = SeededRandom(seed: UInt64(i + 100))
        let words = ["revisa", "el", "plano", "y", "después", "añade", "las", "pruebas", "del", "agente", "con", "cuidado", "canción", "ñandú"]
        var out = ""
        while out.count < 700 { out += words[Int(g.next() % UInt64(words.count))] + (g.next() % 23 == 0 ? "\n" : " ") }
        return String(out.prefix(700))
    }

    private func run(text: String, front: String?, chunking: PasteChunking = PasteChunking(), pre: Int = 40, posts: inout Int) -> (got: String, outcome: PasteOutcome, clipboardIntact: Bool) {
        let pb = board(); defer { pb.clearContents() }
        seedClipboard(pb, 5)
        let before = digest(pb)
        let rx = Receiver(); var c = PasteConstants(); c.chunking = chunking; c.preDelayMs = pre
        var n = 0
        let paster = Paster(board: RealPasteboard(pb), constants: c, secureInput: { false },
                            postPaste: { n += 1; rx.receive(pb.string(forType: .string) ?? ""); return true },
                            sleep: { rx.advance($0) }, frontBundleID: { front })
        let out = paster.insert(text)
        posts = n
        return (rx.got, out, digest(pb) == before)
    }

    /// Criterio 5.1: ~700 caracteres llegan enteros y en orden en ≥ 19 de 20 (receptor falso con el ritmo del troceador).
    func testSevenHundredCharactersArriveWholeAndInOrderAtLeast19Of20() {
        var ok = 0
        for i in 0..<20 {
            let t = longText(i); var posts = 0
            let r = run(text: t, front: "com.apple.Terminal", posts: &posts)
            if r.got == t, r.outcome == .pasted, r.clipboardIntact, posts >= 3 { ok += 1 } else { XCTFail("vuelta \(i): llegaron \(r.got.count) de \(t.count), \(posts) trozos, \(r.outcome)") }
        }
        print("F3A 5.1 trozos en terminal (receptor falso): \(ok)/20")
        XCTAssertGreaterThanOrEqual(ok, 19)
    }

    /// Control −: sin trozos (fuera de una terminal, o con el troceo apagado) el receptor recibe el texto deformado y el comparador lo detecta.
    func testControlWithoutChunksTheComparatorSeesTheTextDeformed() {
        var deformedOutside = 0, deformedOff = 0, deformedNoGap = 0
        for i in 0..<20 {
            let t = longText(i); var posts = 0
            let a = run(text: t, front: "com.apple.TextEdit", posts: &posts)
            XCTAssertEqual(posts, 1, "fuera de una terminal, un solo pegado"); if a.got != t { deformedOutside += 1 }
            var off = PasteChunking(); off.thresholdChars = 1_000_000
            if run(text: t, front: "com.apple.Terminal", chunking: off, posts: &posts).got != t { deformedOff += 1 }
            var fast = PasteChunking(); fast.gapMs = 0
            if run(text: t, front: "com.apple.Terminal", chunking: fast, pre: 0, posts: &posts).got != t { deformedNoGap += 1 }
        }
        print("F3A 5.1 control −: deformados sin terminal \(deformedOutside)/20 · sin trozos \(deformedOff)/20 · trozos sin pausa \(deformedNoGap)/20")
        XCTAssertEqual(deformedOutside, 20); XCTAssertEqual(deformedOff, 20); XCTAssertEqual(deformedNoGap, 20)
    }

    func testAHundredCharactersAreNotChoppedInATerminalAndOutsideNothingChanges() {
        var posts = 0
        let short = String(longText(1).prefix(100))
        let a = run(text: short, front: "com.apple.Terminal", posts: &posts)
        XCTAssertEqual(posts, 1); XCTAssertEqual(a.got, short); XCTAssertTrue(a.clipboardIntact)
        let t = longText(2)
        _ = run(text: t, front: "com.google.Chrome", posts: &posts); XCTAssertEqual(posts, 1)
        _ = run(text: t, front: nil, posts: &posts); XCTAssertEqual(posts, 1)
    }

    func testAFailedPasteInTheMiddleStopsAndGivesTheClipboardBack() {
        let pb = board(); defer { pb.clearContents() }
        seedClipboard(pb, 3); let before = digest(pb)
        var n = 0
        let paster = Paster(board: RealPasteboard(pb), secureInput: { false }, postPaste: { n += 1; return n < 2 }, sleep: { _ in }, frontBundleID: { "com.apple.Terminal" })
        XCTAssertEqual(paster.insert(longText(4)), .failed); XCTAssertEqual(n, 2, "no sigue con los demás trozos")
        XCTAssertEqual(digest(pb), before)
    }

    func testIfTheUserCopiesSomethingBetweenChunksTheRestIsNotPastedOverIt() {
        let pb = board(); defer { pb.clearContents() }
        seedClipboard(pb, 3); var n = 0
        let paster = Paster(board: RealPasteboard(pb), secureInput: { false },
                            postPaste: { n += 1; if n == 2 { pb.clearContents(); pb.setString("COPIADO AHORA", forType: .string) }; return true },
                            sleep: { _ in }, frontBundleID: { "com.apple.Terminal" })
        XCTAssertEqual(paster.insert(longText(4)), .clipboardChanged); XCTAssertEqual(n, 2)
        XCTAssertEqual(pb.string(forType: .string), "COPIADO AHORA")
    }

    func testSecureInputStillPastesNothingInATerminal() {
        let pb = board(); defer { pb.clearContents() }
        var n = 0
        let paster = Paster(board: RealPasteboard(pb), secureInput: { true }, postPaste: { n += 1; return true }, sleep: { _ in }, frontBundleID: { "com.apple.Terminal" })
        XCTAssertEqual(paster.insert(longText(1)), .secureInput); XCTAssertEqual(n, 0)
    }
}

struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state >> 33 }
}
