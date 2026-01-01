import XCTest
import AppKit
import SwiftUI
import SkyWhisperCore
@testable import SkyWhisperPlatform

/// (c), controles del instrumento de pantallas (`scripts/i18n/pantallas.sh`): una vista de prueba, que no es del producto, dibuja un PNG que lee el OCR
/// local. Control NEGATIVO: una frase demasiado larga en una línea a 200 px sale «cortada», y un `Text(verbatim:)` en pseudo sale «sin corchetes». Control POSITIVO: la
/// misma frase con ancho de sobra y un texto entre corchetes pasan. Sin ventana a la vista, sin red, sin sonido.
final class I18nScreenControlTests: XCTestCase {
    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }
    private let long = "Esta frase es demasiado larga para caber entera en una sola línea de doscientos píxeles"

    /// Las imágenes de prueba viven en una carpeta temporal por proceso; se borra al acabar (no queda material de trabajo suelto).
    override func tearDown() {
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("sw-i18n-pantallas-\(getpid())", isDirectory: true))
        super.tearDown()
    }

    private func png<V: View>(_ view: V, size: CGSize, name: String) throws -> URL {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Color.white))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua); window.contentView = host; host.appearance = window.appearance; host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.4)); host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                                 hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size; host.cacheDisplay(in: host.bounds, to: rep)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sw-i18n-pantallas-\(getpid())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name + ".png")
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        return url
    }

    /// `scripts/i18n/pantallas.sh png <modo> <png> --frases F`: (exit, salida).
    private func check(_ modo: String, _ png: URL, phrases: [String], language: String = "es") throws -> (Int32, String) {
        let script = root.appendingPathComponent("scripts/i18n/pantallas.sh")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: script.path), "falta scripts/i18n/pantallas.sh")
        let frases = png.deletingPathExtension().appendingPathExtension("frases.txt")
        try phrases.joined(separator: "\n").write(to: frases, atomically: true, encoding: .utf8)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.currentDirectoryURL = root
        p.arguments = [script.path, "png", modo, png.path, "--frases", frases.path, "--idioma", language]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        try p.run(); let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); p.waitUntilExit()
        return (p.terminationStatus, out)
    }

    func testControlNegative_aLongSentenceOnOneLineAt200pxIsCut() throws {
        let v = Text(verbatim: long).font(.system(size: 13)).lineLimit(1).frame(width: 200, alignment: .leading)
        let (code, out) = try check("corte", try png(v, size: CGSize(width: 220, height: 60), name: "larga-200"), phrases: [long])
        XCTAssertEqual(code, 1, out); XCTAssertTrue(out.contains("cortada"), out)
    }

    func testControlPositive_theSameSentenceWithRoomEnoughPasses() throws {
        let v = Text(verbatim: long).font(.system(size: 13)).lineLimit(1).frame(width: 700, alignment: .leading)
        let (code, out) = try check("corte", try png(v, size: CGSize(width: 720, height: 60), name: "larga-700"), phrases: [long])
        XCTAssertEqual(code, 0, out); XCTAssertTrue(out.contains("1 frases pintadas"), "la frase tiene que contar como pintada, no como ausente: \(out)")
    }

    func testControlPositive_aSentenceThatWrapsOnTwoLinesIsNotCut() throws {
        let v = Text(verbatim: long).font(.system(size: 13)).frame(width: 200, alignment: .leading)
        let (code, out) = try check("corte", try png(v, size: CGSize(width: 220, height: 90), name: "larga-dos-lineas"), phrases: [long])
        XCTAssertEqual(code, 0, out)
    }

    func testControlNegative_aLiteralWithoutBracketsIsFoundInPseudo() throws {
        let bracketed = L10n.withLanguage("pseudo") { L("settings.hotkey.title") }
        let v = VStack(alignment: .leading, spacing: 6) { Text(verbatim: bracketed); Text(verbatim: "Hola mundo cruel") }.font(.system(size: 14))
        let (code, out) = try check("pseudo", try png(v, size: CGSize(width: 300, height: 80), name: "pseudo-hola"), phrases: ["Dictation key"], language: "pseudo")
        XCTAssertEqual(code, 1, out); XCTAssertTrue(out.contains("sin corchetes"), out)
    }

    func testControlPositive_onlyBracketedTextPassesInPseudo() throws {
        let bracketed = L10n.withLanguage("pseudo") { L("settings.hotkey.title") }
        let (code, out) = try check("pseudo", try png(Text(verbatim: bracketed).font(.system(size: 14)), size: CGSize(width: 300, height: 60), name: "pseudo-bien"),
                                    phrases: ["Dictation key"], language: "pseudo")
        XCTAssertEqual(code, 0, out)
    }

    // MARK: P5F3a — el menú de la barra (se vuelca como texto) y las frases que acaban en el símbolo de una tecla

    /// `scripts/i18n/pantallas.py menu --volcado F --idioma L`: (exit, salida). El volcado es lo que imprime `capturar --menu`.
    private func menuCheck(_ lines: [String], language: String) throws -> (Int32, String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sw-i18n-pantallas-\(getpid())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dump = dir.appendingPathComponent("menu-\(language).txt")
        try lines.joined(separator: "\n").write(to: dump, atomically: true, encoding: .utf8)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/python3"); p.currentDirectoryURL = root
        p.arguments = ["-I", root.appendingPathComponent("scripts/i18n/pantallas.py").path, "menu", "--volcado", dump.path, "--idioma", language]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        try p.run(); let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); p.waitUntilExit()
        return (p.terminationStatus, out)
    }

    func testMenuControlPositive_italianTitlesInItalianPass() throws {
        let (code, out) = try menuCheck(["Pronto · ⌘ destro", "—", "Apri SkyWhisper", "Copia l'ultima dettatura [desactivado]", "Libreria…", "Impostazioni… ⌘,", "Pulisci ciò che detti ✓",
                                         "Per iniziare…", "Esci da SkyWhisper ⌘Q"], language: "it")
        XCTAssertEqual(code, 0, out); XCTAssertTrue(out.contains("8 títulos"), out)
    }

    func testMenuControlNegative_aSpanishTitleInTheItalianMenuIsFlagged() throws {
        let (code, out) = try menuCheck(["Apri SkyWhisper", "Abrir carpeta de datos", "Esci da SkyWhisper ⌘Q"], language: "it")
        XCTAssertEqual(code, 1, out); XCTAssertTrue(out.contains("Abrir carpeta de datos"), out)
        let (code2, out2) = try menuCheck(["Open SkyWhisper", "Salir de SkyWhisper"], language: "en")
        XCTAssertEqual(code2, 1, out2)
        let (code3, out3) = try menuCheck(["⟦menu.open⟧"], language: "it")
        XCTAssertEqual(code3, 1, out3); XCTAssertTrue(out3.contains("falta una clave"), out3)
    }

    func testMenuControlNegative_aTitleWithoutBracketsIsFlaggedInPseudo() throws {
        let (ok, outOk) = try menuCheck(["[Open SkyWhisper···]", "[Library···]…", "—", "[Quit SkyWhisper···] ⌘Q"], language: "pseudo")
        XCTAssertEqual(ok, 0, outOk)
        let (code, out) = try menuCheck(["[Open SkyWhisper···]", "Abrir carpeta de datos"], language: "pseudo")
        XCTAssertEqual(code, 1, out); XCTAssertTrue(out.contains("sin corchetes"), out)
    }

    /// El OCR no lee el símbolo ⌘ («⌘V» sale «9%V»): una frase que acaba en una tecla con símbolo se da por entera si se ve hasta antes del símbolo, y sigue saliendo cortada si no cabe.
    func testControl_aSentenceEndingInAKeySymbolIsJudgedWithoutTheSymbol() throws {
        let phrase = "Para pegar el texto donde tienes el cursor; SkyWhisper envía un ⌘V."
        let wide = Text(verbatim: phrase).font(.system(size: 13)).lineLimit(1).frame(width: 600, alignment: .leading)
        let (code, out) = try check("corte", try png(wide, size: CGSize(width: 620, height: 60), name: "tecla-ancha"), phrases: [phrase])
        XCTAssertEqual(code, 0, out); XCTAssertTrue(out.contains("1 frases pintadas"), out)
        let narrow = Text(verbatim: phrase).font(.system(size: 13)).lineLimit(1).frame(width: 200, alignment: .leading)
        let (code2, out2) = try check("corte", try png(narrow, size: CGSize(width: 220, height: 60), name: "tecla-estrecha"), phrases: [phrase])
        XCTAssertEqual(code2, 1, out2); XCTAssertTrue(out2.contains("cortada"), out2)
    }
}
