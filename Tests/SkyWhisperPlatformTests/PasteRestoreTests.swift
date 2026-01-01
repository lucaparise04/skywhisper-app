import XCTest
import AppKit
import SkyWhisperCore
@testable import SkyWhisperPlatform

private func note(_ id: String, _ text: String) {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".tmp/pruebas/evidence.log")
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let line = "[\(id)] \(text)\n"
    if let h = try? FileHandle(forWritingTo: url) { defer { try? h.close() }; h.seekToEndOfFile(); h.write(Data(line.utf8)) } else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    print("evidencia " + line, terminator: "")
}

/// 6. Pegado. SIEMPRE sobre un portapapeles con nombre propio: el general del usuario no se toca.
final class PasteRestoreTests: XCTestCase {
    private func board() -> NSPasteboard { NSPasteboard(name: NSPasteboard.Name("paste.\(UUID().uuidString)")) }
    private func png(_ side: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for i in 0..<(rep.bytesPerRow * side) { rep.bitmapData![i] = UInt8.random(in: 0...255) }           // ruido: no se comprime
        return rep.representation(using: .png, properties: [:])!
    }
    private func paste(_ pb: NSPasteboard, text: String = "texto dictado", constants: PasteConstants = PasteConstants(), readAfterMs: Int? = nil) -> (PasteOutcome, String?, Double) {
        var seen: String?
        let exp = XCTestExpectation(description: "app lee"); exp.isInverted = false
        let paster = Paster(board: RealPasteboard(pb), constants: constants, secureInput: { false }, postPaste: {
            if let d = readAfterMs { DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(d)) { seen = pb.string(forType: .string); exp.fulfill() } }
            else { seen = pb.string(forType: .string); exp.fulfill() }
            return true
        })
        let t0 = Date()
        let out = paster.insert(text)
        let ms = Date().timeIntervalSince(t0) * 1000
        wait(for: [exp], timeout: 3)
        return (out, seen, ms)
    }

    /// Texto con formato (RTF + HTML + texto plano) vuelve idéntico.
    func testRichTextRestored() {
        let pb = board(); defer { pb.clearContents() }
        pb.clearContents()
        let it = NSPasteboardItem()
        it.setString("Hola mundo", forType: .string)
        it.setData(Data(#"{\rtf1\ansi {\b Hola} mundo}"#.utf8), forType: .rtf)
        it.setString("<b>Hola</b> mundo", forType: .html)
        pb.writeObjects([it])
        let before = RealPasteboard(pb).snapshot(maxBytes: 1 << 26).digest()
        let (out, seen, _) = paste(pb)
        let after = RealPasteboard(pb).snapshot(maxBytes: 1 << 26).digest()
        note("formato", "texto con formato: resultado=\(out) la app vio='\(seen ?? "nil")' portapapeles idéntico=\(before == after) tipos=\(pb.pasteboardItems?.first?.types.map(\.rawValue) ?? [])")
        XCTAssertEqual(before, after); XCTAssertEqual(seen, "texto dictado")
    }

    /// Imagen de 1 MB + 2 archivos copiados en Finder: vuelven idénticos.
    func testImageAndFilesRestored() throws {
        let pb = board(); defer { pb.clearContents() }
        pb.clearContents()
        let dir = FileManager.default.temporaryDirectory
        let f1 = dir.appendingPathComponent("f-a.txt"), f2 = dir.appendingPathComponent("f-b.txt")
        try "a".write(to: f1, atomically: true, encoding: .utf8); try "b".write(to: f2, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: f1); try? FileManager.default.removeItem(at: f2) }
        let img = NSPasteboardItem(); img.setData(png(500), forType: .png)
        pb.writeObjects([img] as [NSPasteboardWriting] + [f1 as NSURL, f2 as NSURL])
        let before = RealPasteboard(pb).snapshot(maxBytes: 1 << 26)
        let (out, _, ms) = paste(pb)
        let after = RealPasteboard(pb).snapshot(maxBytes: 1 << 26)
        note("imagen-y-archivos", "imagen+2 archivos (\(before.totalBytes / 1024) KB, \(before.items.count) ítems): resultado=\(out) idéntico=\(before.digest() == after.digest()) ítems después=\(after.items.count) latencia insert=\(String(format: "%.0f", ms)) ms")
        XCTAssertEqual(before.digest(), after.digest())
    }

    /// Imagen de más de 32 MB (captura 5K, vídeo copiado): la instantánea se trunca y el portapapeles del usuario se destruye, sin aviso.
    func testHugeClipboardIsDestroyed() {
        let pb = board(); defer { pb.clearContents() }
        pb.clearContents()
        let it = NSPasteboardItem()
        it.setData(Data((0..<(40 * 1024 * 1024)).map { UInt8(truncatingIfNeeded: $0 &* 31) }), forType: NSPasteboard.PasteboardType("public.tiff"))
        it.setString("pie de imagen", forType: .string)
        pb.writeObjects([it])
        let hadTiff = pb.data(forType: NSPasteboard.PasteboardType("public.tiff"))?.count ?? 0
        let before = RealPasteboard(pb).snapshot(maxBytes: 1 << 30).digest()
        let (out, _, ms) = paste(pb)
        let tiffAfter = pb.data(forType: NSPasteboard.PasteboardType("public.tiff"))?.count ?? 0
        let after = RealPasteboard(pb).snapshot(maxBytes: 1 << 30).digest()
        note("portapapeles-enorme", "portapapeles de 40 MB: resultado=\(out) latencia insert=\(String(format: "%.0f", ms)) ms; TIFF antes=\(hadTiff / 1_048_576) MB después=\(tiffAfter / 1_048_576) MB; idéntico=\(before == after) (Paster.lastSnapshotTruncated no lo lee nadie)")
        XCTAssertEqual(before, after, "se pegó, se dijo «Pegado» y el contenido grande que el usuario tenía copiado desapareció")
    }

    /// App lenta: lee el portapapeles 500 ms después de ⌘V (restauración a los 390 ms): pega el contenido VIEJO del usuario, no el dictado.
    func testSlowAppPastesOldClipboard() {
        for ms in [100, 300, 500, 800] {
            let pb = board(); pb.clearContents(); pb.setString("LO QUE EL USUARIO TENÍA COPIADO", forType: .string)
            let (out, seen, _) = paste(pb, readAfterMs: ms)
            note("app-lenta", "la app lee a los \(ms) ms de ⌘V: Paster dice \(out); la app pegó='\(seen ?? "nil")'")
            if ms == 100 { XCTAssertEqual(seen, "texto dictado", "control +: una app rápida recibe el dictado") }
            if ms == 800 { XCTAssertEqual(seen, "texto dictado", "app lenta (Electron, VM, escritorio remoto): recibe lo viejo y Paster ya dijo .pasted") }
            pb.clearContents()
        }
    }

    /// El usuario copia otra cosa durante la espera: no se restaura (correcto) pero el resultado es `clipboardChanged` y el texto no entra.
    func testUserCopiesDuringPaste() {
        let pb = board(); defer { pb.clearContents() }
        pb.clearContents(); pb.setString("viejo", forType: .string)
        let paster = Paster(board: RealPasteboard(pb), constants: PasteConstants(), secureInput: { false }, postPaste: {
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(100)) { pb.clearContents(); pb.setString("LO NUEVO QUE COPIÓ EL USUARIO", forType: .string) }
            return true }, sleep: { Thread.sleep(forTimeInterval: $0) })
        let out = paster.insert("dictado")
        note("copia-durante-el-pegado", "copia durante el pegado: resultado=\(out); portapapeles final='\(pb.string(forType: .string) ?? "nil")' (no se pisa lo nuevo)")
        XCTAssertEqual(out, .clipboardChanged); XCTAssertEqual(pb.string(forType: .string), "LO NUEVO QUE COPIÓ EL USUARIO")
    }

    /// Campo de contraseña: no toca nada. Sin Accesibilidad: restaura y dice `failed`.
    func testSecureInputAndNoAccessibility() {
        let pb = board(); defer { pb.clearContents() }
        pb.clearContents(); pb.setString("intacto", forType: .string)
        let cc = pb.changeCount
        var posted = 0
        let secure = Paster(board: RealPasteboard(pb), secureInput: { true }, postPaste: { posted += 1; return true }, sleep: { _ in })
        XCTAssertEqual(secure.insert("secreto"), .secureInput)
        XCTAssertEqual(pb.changeCount, cc); XCTAssertEqual(posted, 0)
        let noAX = Paster(board: RealPasteboard(pb), secureInput: { false }, postPaste: { false }, sleep: { _ in })
        XCTAssertEqual(noAX.insert("sin permiso"), .failed)
        XCTAssertEqual(pb.string(forType: .string), "intacto")
        note("campo-seguro", "campo de contraseña: no toca el portapapeles ni pulsa ⌘V; sin Accesibilidad: .failed y el portapapeles vuelve a 'intacto'")
    }

    /// Control negativo del instrumento: si Paster NO restaurase, el digest cambiaría (la prueba del formato puede fallar).
    func testNegativeControlDigestDetectsChange() {
        let pb = board(); defer { pb.clearContents() }
        pb.clearContents(); pb.setString("a", forType: .string)
        let before = RealPasteboard(pb).snapshot(maxBytes: 1 << 20).digest()
        pb.clearContents(); pb.setString("b", forType: .string)
        XCTAssertNotEqual(before, RealPasteboard(pb).snapshot(maxBytes: 1 << 20).digest())
        note("control-negativo", "control −: un portapapeles cambiado SÍ cambia el digest (el instrumento detecta pérdidas)")
    }
}
