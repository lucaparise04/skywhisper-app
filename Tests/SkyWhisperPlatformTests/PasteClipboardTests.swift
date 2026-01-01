import XCTest
import AppKit
import SkyWhisperCore
@testable import SkyWhisperPlatform

/// Pegado: I10 (portapapeles enorme) e I11 (app lenta, dos dictados seguidos). Siempre sobre portapapeles con nombre propio.
final class PasteClipboardTests: XCTestCase {
    private func board() -> NSPasteboard { NSPasteboard(name: NSPasteboard.Name("clip.\(UUID().uuidString)")) }
    private func blob(_ mb: Int) -> Data { Data((0..<(mb * 1024 * 1024)).map { UInt8(truncatingIfNeeded: $0 &* 31) }) }

    // MARK: I10

    /// Si el portapapeles no cabe en la instantánea, NO se toca: ni se pega ni se restaura a medias. Control +: con tope suficiente, vuelve idéntico.
    func testClipboardTooBigForSnapshotIsLeftUntouched() {
        for (cap, expectOutcome) in [(1 << 20, PasteOutcome.clipboardTooLarge), (16 << 20, PasteOutcome.pasted)] {
            let pb = board(); defer { pb.clearContents() }
            pb.clearContents()
            let it = NSPasteboardItem()
            it.setData(blob(3), forType: NSPasteboard.PasteboardType("public.tiff")); it.setString("pie", forType: .string)
            pb.writeObjects([it])
            let before = RealPasteboard(pb).snapshot(maxBytes: 1 << 30).digest()
            let changeBefore = pb.changeCount
            var posted = 0
            var c = PasteConstants(); c.snapshotMaxBytes = cap
            let paster = Paster(board: RealPasteboard(pb), constants: c, secureInput: { false }, postPaste: { posted += 1; return true }, sleep: { _ in })
            let out = paster.insert("dictado")
            XCTAssertEqual(out, expectOutcome, "tope \(cap)")
            XCTAssertEqual(RealPasteboard(pb).snapshot(maxBytes: 1 << 30).digest(), before, "tope \(cap): lo que el usuario tenía copiado queda idéntico")
            if expectOutcome == .clipboardTooLarge {
                XCTAssertEqual(posted, 0, "no se pulsa ⌘V"); XCTAssertEqual(pb.changeCount, changeBefore, "ni se escribe nada en el portapapeles")
                XCTAssertTrue(paster.lastSnapshotTruncated)
            }
        }
    }

    /// 40 MB (un caso medido) con las constantes de fábrica: sobrevive byte a byte.
    func testFortyMegabytesSurviveWithDefaultConstants() {
        let pb = board(); defer { pb.clearContents() }
        pb.clearContents()
        let it = NSPasteboardItem(); it.setData(blob(40), forType: NSPasteboard.PasteboardType("public.tiff")); it.setString("pie", forType: .string)
        pb.writeObjects([it])
        let before = RealPasteboard(pb).snapshot(maxBytes: 1 << 30).digest()
        let paster = Paster(board: RealPasteboard(pb), secureInput: { false }, postPaste: { true }, sleep: { _ in })
        XCTAssertEqual(paster.insert("dictado"), .pasted)
        XCTAssertEqual(RealPasteboard(pb).snapshot(maxBytes: 1 << 30).digest(), before)
        XCTAssertEqual(PasteConstants().snapshotMaxBytes, 256 * 1024 * 1024)
    }

    // MARK: I11

    /// Una app que NUNCA lee (o no pega: sin campo de texto): se espera el tope y se restaura igual. El tiempo se mide con lo dormido.
    func testNoReadSignal_waitsForCeilingThenRestoresAlways() {
        let pb = board(); defer { pb.clearContents() }
        pb.clearContents(); pb.setString("LO DEL USUARIO", forType: .string)
        var slept = 0.0
        let paster = Paster(board: RealPasteboard(pb), secureInput: { false }, postPaste: { true }, sleep: { slept += $0 })
        XCTAssertEqual(paster.insert("dictado"), .pasted)
        XCTAssertEqual(pb.string(forType: .string), "LO DEL USUARIO", "el texto del usuario se restaura siempre")
        XCTAssertGreaterThanOrEqual(slept, 1.45, "sin señal de lectura espera el tope (\(slept) s)")
        XCTAssertLessThan(slept, 1.7)
    }

    /// Una app rápida (lee enseguida) sigue como hoy: restaura a ≈ 350 ms + el margen, no al tope.
    func testFastApp_restoresAsBefore() {
        let pb = board(); defer { pb.clearContents() }
        pb.clearContents(); pb.setString("LO DEL USUARIO", forType: .string)
        var slept = 0.0; var seen: String?
        let paster = Paster(board: RealPasteboard(pb), secureInput: { false }, postPaste: { seen = pb.string(forType: .string); return true }, sleep: { slept += $0 })
        XCTAssertEqual(paster.insert("dictado"), .pasted)
        XCTAssertEqual(seen, "dictado"); XCTAssertEqual(pb.string(forType: .string), "LO DEL USUARIO")
        XCTAssertEqual(slept, 0.39, accuracy: 0.005, "una app que lee a la primera restaura a los ≈ 390 ms, como antes (esperó \(slept))")
    }

    /// Una app lenta (lee a los 1.000 ms, desde OTRO hilo) recibe el dictado, y después el usuario recupera lo suyo.
    func testSlowApp_getsDictationAndTheUserGetsHisBack() {
        let pb = board(); defer { pb.clearContents() }
        pb.clearContents(); pb.setString("LO DEL USUARIO", forType: .string)
        let got = expectation(description: "la app lenta lee")
        let box = Box()
        let paster = Paster(board: RealPasteboard(pb), secureInput: { false }, postPaste: {
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) { box.set(pb.string(forType: .string)); got.fulfill() }
            return true })
        XCTAssertEqual(paster.insert("dictado"), .pasted)
        wait(for: [got], timeout: 5)
        XCTAssertEqual(box.value, "dictado", "la app lenta recibió el dictado, no lo viejo")
        XCTAssertEqual(pb.string(forType: .string), "LO DEL USUARIO", "y el texto del usuario volvió")
    }

    /// Dictar dos veces seguidas (aquí: dos hilos a la vez sobre el mismo `Paster`) no toma el texto temporal del primero como «lo del usuario».
    func testTwoPastesBackToBackDoNotCorruptTheClipboard() {
        let pb = board(); defer { pb.clearContents() }
        pb.clearContents()
        let it = NSPasteboardItem(); it.setString("LO DEL USUARIO", forType: .string); it.setData(Data([1, 2, 3, 4]), forType: NSPasteboard.PasteboardType("com.scalasai.test.custom"))
        pb.writeObjects([it])
        let before = RealPasteboard(pb).snapshot(maxBytes: 1 << 20).digest()
        let paster = Paster(board: RealPasteboard(pb), secureInput: { false }, postPaste: { true })
        let done = DispatchGroup(); let results = Box()
        for (i, delay) in [(1, 0.0), (2, 0.15)] {
            done.enter()
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { results.append("\(i):\(paster.insert("dictado \(i)"))"); done.leave() }
        }
        XCTAssertEqual(done.wait(timeout: .now() + 15), .success)
        XCTAssertEqual(results.list.sorted(), ["1:pasted", "2:pasted"])
        XCTAssertEqual(RealPasteboard(pb).snapshot(maxBytes: 1 << 20).digest(), before, "tras dos pegados seguidos, el portapapeles del usuario está intacto")
    }

    private final class Box: @unchecked Sendable {
        private let l = NSLock(); private var v: String?; private var items: [String] = []
        func set(_ s: String?) { l.lock(); v = s; l.unlock() }
        func append(_ s: String) { l.lock(); items.append(s); l.unlock() }
        var value: String? { l.lock(); defer { l.unlock() }; return v }
        var list: [String] { l.lock(); defer { l.unlock() }; return items }
    }
}
