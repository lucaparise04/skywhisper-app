import XCTest
import AppKit
import SkyWhisperCore
@testable import SkyWhisperPlatform

/// Espía: registra cómo se escribió el texto temporal sin tocar ningún portapapeles real.
final class SpyBoard: PasteboardAccess {
    var changeCount = 10
    var snapshotValue = PasteboardSnapshot(items: [[.init(type: "public.utf8-plain-text", data: Data("antes".utf8))]])
    var written: [String] = []
    var restored: [PasteboardSnapshot] = []
    var usedCurrentHostOnly = false
    func snapshot(maxBytes: Int) -> PasteboardSnapshot { snapshotValue }
    func writeTemporaryText(_ text: String) -> Int { written.append(text); changeCount += 1; return changeCount }
    func restore(_ snap: PasteboardSnapshot) { restored.append(snap); changeCount += 1 }
}

final class PasterTests: XCTestCase {
    private func namedBoard() -> NSPasteboard { NSPasteboard(name: NSPasteboard.Name("com.scalasai.skywhisper.test.\(UUID().uuidString)")) }

    private func twoItemBoard(_ pb: NSPasteboard) -> Data {
        pb.clearContents()
        let a = NSPasteboardItem(); a.setString("hola", forType: .string)
        let custom = Data((0..<2000).map { UInt8($0 % 251) })
        a.setData(custom, forType: NSPasteboard.PasteboardType("com.scalasai.test.custom"))
        let b = NSPasteboardItem(); b.setString("segundo", forType: .string)
        pb.writeObjects([a, b])
        return custom
    }

    /// 1.4 (lógica): el texto llega entero y el portapapeles vuelve a lo que tenía, byte a byte (2 ítems y un tipo propio).
    func testPasteRestoresClipboardByteForByte() throws {
        let pb = namedBoard(); defer { pb.clearContents() }
        _ = twoItemBoard(pb)
        let before = RealPasteboard(pb).snapshot(maxBytes: 1 << 20)
        var seenAtPaste: String?
        let paster = Paster(board: RealPasteboard(pb), constants: PasteConstants(), secureInput: { false },
                            postPaste: { seenAtPaste = pb.string(forType: .string); return true }, sleep: { _ in })
        XCTAssertEqual(paster.insert("texto dictado"), .pasted)
        XCTAssertEqual(seenAtPaste, "texto dictado", "durante el pegado el portapapeles lleva el texto")
        let after = RealPasteboard(pb).snapshot(maxBytes: 1 << 20)
        XCTAssertEqual(after, before, "el portapapeles debe volver idéntico")
        XCTAssertEqual(after.digest(), before.digest())
        XCTAssertEqual(after.items.count, 2)
    }

    /// Control −: la comparación sabe fallar (un byte distinto cambia la huella).
    func testDigestDetectsOneByteDifference() {
        var a = PasteboardSnapshot(items: [[.init(type: "x", data: Data([1, 2, 3]))]])
        let d1 = a.digest()
        a.items[0][0].data = Data([1, 2, 4])
        XCTAssertNotEqual(a.digest(), d1)
    }

    /// Si el portapapeles cambia durante el pegado, no se pisa al restaurar.
    func testClipboardChangedDuringPasteIsNotOverwritten() throws {
        let pb = namedBoard(); defer { pb.clearContents() }
        _ = twoItemBoard(pb)
        let paster = Paster(board: RealPasteboard(pb), constants: PasteConstants(), secureInput: { false },
                            postPaste: { true }, sleep: { [unowned pb] s in
            if s > 0.1 { pb.clearContents(); pb.setString("lo copió otro", forType: .string) }   // a mitad de la espera de restauración
        })
        XCTAssertEqual(paster.insert("dictado"), .clipboardChanged)
        XCTAssertEqual(pb.string(forType: .string), "lo copió otro", "no se pisa lo que copió el usuario")
    }

    /// Entrada segura: no pega, no toca el portapapeles.
    func testSecureInputDoesNotPasteNorTouchClipboard() throws {
        let pb = namedBoard(); defer { pb.clearContents() }
        _ = twoItemBoard(pb)
        let before = pb.changeCount
        var posted = false
        let paster = Paster(board: RealPasteboard(pb), secureInput: { true }, postPaste: { posted = true; return true }, sleep: { _ in })
        XCTAssertEqual(paster.insert("secreto"), .secureInput)
        XCTAssertFalse(posted); XCTAssertEqual(pb.changeCount, before)
    }

    /// El texto temporal pasa por `writeTemporaryText` (que usa `prepareForNewContents(with: .currentHostOnly)`).
    func testTemporaryTextGoesThroughCurrentHostOnlyPath() {
        let spy = SpyBoard()
        let paster = Paster(board: spy, secureInput: { false }, postPaste: { true }, sleep: { _ in })
        XCTAssertEqual(paster.insert("x"), .pasted)
        XCTAssertEqual(spy.written, ["x"])
        XCTAssertEqual(spy.restored.count, 1)
    }

    /// Sobre el portapapeles real: tipos transitorios presentes y el texto accesible.
    func testRealPasteboardWritesTransientTypes() throws {
        let pb = namedBoard(); defer { pb.clearContents() }
        let real = RealPasteboard(pb)
        _ = real.writeTemporaryText("abc")
        let types = (pb.pasteboardItems?.first?.types.map(\.rawValue)) ?? []
        XCTAssertTrue(types.contains("public.utf8-plain-text"))
        XCTAssertTrue(types.contains(PasteboardMarkers.transient))
        XCTAssertTrue(types.contains(PasteboardMarkers.concealed))
        XCTAssertEqual(pb.string(forType: .string), "abc")
    }

    /// El código usa de verdad `.currentHostOnly` (guardián de texto: si alguien lo quita, esta prueba falla).
    func testSourceUsesCurrentHostOnly() throws {
        let here = URL(fileURLWithPath: #filePath)
        let src = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/SkyWhisperPlatform/PasteboardSnapshot.swift")
        let text = try String(contentsOf: src, encoding: .utf8)
        XCTAssertTrue(text.contains("pb.prepareForNewContents(with: .currentHostOnly)"))
    }

    func testSnapshotCapTruncates() throws {
        let pb = namedBoard(); defer { pb.clearContents() }
        pb.clearContents()
        let i = NSPasteboardItem(); i.setData(Data(count: 5000), forType: NSPasteboard.PasteboardType("com.scalasai.test.big")); pb.writeObjects([i])
        let s = RealPasteboard(pb).snapshot(maxBytes: 1000)
        XCTAssertTrue(s.truncated)
    }

    func testEmptyClipboardIsRestoredEmpty() throws {
        let pb = namedBoard(); defer { pb.clearContents() }
        pb.clearContents()
        let paster = Paster(board: RealPasteboard(pb), secureInput: { false }, postPaste: { true }, sleep: { _ in })
        XCTAssertEqual(paster.insert("hola"), .pasted)
        XCTAssertNil(pb.string(forType: .string))
    }

    func testFailedPostRestoresAndReportsFailed() throws {
        let pb = namedBoard(); defer { pb.clearContents() }
        _ = twoItemBoard(pb)
        let before = RealPasteboard(pb).snapshot(maxBytes: 1 << 20)
        let paster = Paster(board: RealPasteboard(pb), secureInput: { false }, postPaste: { false }, sleep: { _ in })
        XCTAssertEqual(paster.insert("x"), .failed)
        XCTAssertEqual(RealPasteboard(pb).snapshot(maxBytes: 1 << 20), before)
    }
}

final class PermissionsTests: XCTestCase {
    func testPanelLinksAndThreeKindsDistinguished() {
        XCTAssertEqual(PermissionKind.allCases.count, 3)
        XCTAssertEqual(Set(PermissionKind.allCases.map(\.panelURL.absoluteString)).count, 3)
        XCTAssertTrue(PermissionKind.inputMonitoring.panelURL.absoluteString.hasSuffix("Privacy_ListenEvent"))
        XCTAssertTrue(PermissionKind.accessibility.panelURL.absoluteString.hasSuffix("Privacy_Accessibility"))
        XCTAssertTrue(PermissionKind.microphone.panelURL.absoluteString.hasSuffix("Privacy_Microphone"))
    }
}

final class EventClockTests: XCTestCase {
    /// La marca de tiempo de un evento puede venir en cuatro relojes; todos deben dar la misma hora en la base de systemUptime.
    func testAllFourClocksConvertToUptimeBase() {
        let up = MachTime.nowNs(), cont = MachTime.continuousNs(), abs = mach_absolute_time(), ct = mach_continuous_time()
        let sleepNs = cont &- up
        let target = Double(up) / 1e9 - 0.250                       // un evento de hace 250 ms
        let raws: [(EventClock.Domain, UInt64)] = [
            (.uptimeNs, up &- 250_000_000),
            (.continuousNs, cont &- 250_000_000),
            (.absTicks, abs &- MachTime.ticks(fromNs: 250_000_000)),
            (.continuousTicks, ct &- MachTime.ticks(fromNs: 250_000_000)),
        ]
        for (d, raw) in raws {
            XCTAssertEqual(EventClock.detect(raw: raw, upNs: up, contNs: cont, absTicks: abs, contTicks: ct), d, "dominio \(d)")
            let t = EventClock.uptimeSeconds(fromRaw: raw, upNs: up, contNs: cont, absTicks: abs, contTicks: ct)
            XCTAssertEqual(t, target, accuracy: 0.001, "dominio \(d) (sueño acumulado \(Double(sleepNs) / 1e9) s)")
        }
    }

    /// Intervalos: dos eventos separados 90 ms en cualquier reloj dan 90 ms (no 3,7 s como con la unidad equivocada).
    func testIntervalsSurviveTheClockDomain() {
        let up = MachTime.nowNs(), cont = MachTime.continuousNs(), abs = mach_absolute_time(), ct = mach_continuous_time()
        let raw1 = abs &- MachTime.ticks(fromNs: 190_000_000), raw2 = abs &- MachTime.ticks(fromNs: 100_000_000)
        let a = EventClock.uptimeSeconds(fromRaw: raw1, upNs: up, contNs: cont, absTicks: abs, contTicks: ct)
        let b = EventClock.uptimeSeconds(fromRaw: raw2, upNs: up, contNs: cont, absTicks: abs, contTicks: ct)
        XCTAssertEqual(b - a, 0.090, accuracy: 0.0005)
    }

    func testUnknownClockFallsBackToNow() {
        let t = EventClock.uptimeSeconds(fromRaw: 1)
        XCTAssertEqual(t, ProcessInfo.processInfo.systemUptime, accuracy: 0.05)
    }

    func testOwnClockMatchesSystemUptime() {
        XCTAssertEqual(Double(MachTime.nowNs()) / 1e9, ProcessInfo.processInfo.systemUptime, accuracy: 0.05)
    }
}

/// Guardia de ausencia: el historial de marcas sintéticas sobrevive al arranque de la app de pruebas. Si se vaciara,
/// la guardia no podría explicar la última entrada (de la prueba anterior, de hace segundos) y creería que el usuario volvió.
final class SyntheticMarksTests: XCTestCase {
    private func tempDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("sw-marks-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func testTrimKeepsRecentMarksAndNeverEmptiesTheHistory() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        SyntheticInput.markDirectory = dir; defer { SyntheticInput.markDirectory = nil }
        for _ in 0..<5 { SyntheticInput.mark() }
        SyntheticInput.trimMarks(keep: 200)                       // lo que hace el arranque de la app
        let url = dir.appendingPathComponent("sintetico.ts")
        let kept = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(kept.count, 5, "arrancar la app no borra las marcas de la prueba anterior")
        for _ in 0..<300 { SyntheticInput.mark() }
        SyntheticInput.trimMarks(keep: 200)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8).split(separator: "\n").count, 200, "recorta, no vacía")
        XCTAssertNotNil(Double(try String(contentsOf: url, encoding: .utf8).split(separator: "\n").last ?? ""), "cada línea es una marca numérica")
    }
}
