import AppKit
import Carbon
import SkyWhisperPlatform

// Ventana de pruebas: un campo de texto, contador de teclas y modo «entrada segura». Sirve de «app de destino» y de
// observador del pegado en las pruebas de punta a punta; no forma parte de la app.
//   SkyWhisperFixture --out <carpeta> [--secure]      ventana; escribe campo.txt, eventos.log, teclas.txt, listo
//   SkyWhisperFixture front                           bundle id de la app frontal
//   SkyWhisperFixture clip set|clear|digest|text      portapapeles general: 2 ítems con un tipo propio / vaciar / huella / texto
//   SkyWhisperFixture clip save|load <archivo>        guarda / restaura el portapapeles del usuario (base64, modo 600)
//   SkyWhisperFixture ax value <bundle-id>            valor del elemento con foco de otra app (solo lectura)
//   SkyWhisperFixture clip set-n <n>                  igual que set pero con el contenido de la variante n (para distinguir)

func nowNs() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
let argv = Array(CommandLine.arguments.dropFirst())

// MARK: app frontal (sin interfaz): para que los guiones sepan dónde caería el pegado sin depender de la app de SkyWhisper
if argv.first == "front" { print(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""); exit(0) }

// MARK: subcomando del portapapeles (sin interfaz)
if argv.first == "clip" {
    let pb = NSPasteboard.general
    let custom = NSPasteboard.PasteboardType("com.scalasai.skywhisper.fixture.custom")
    switch argv.dropFirst().first {
    case "set", "set-n":
        let n = argv.count > 2 ? argv[2] : "0"
        pb.clearContents()
        let a = NSPasteboardItem()
        a.setString("portapapeles de prueba \(n)", forType: .string)
        a.setData(Data((0..<4096).map { UInt8(($0 &* 31 &+ (Int(n) ?? 0)) % 251) }), forType: custom)
        let b = NSPasteboardItem(); b.setString("segundo ítem \(n)", forType: .string)
        pb.writeObjects([a, b])
        print("ok")
    case "clear": pb.clearContents(); print("ok")
    case "save":   // guarda el portapapeles del usuario para restaurarlo al acabar la prueba (recurso exclusivo)
        guard argv.count > 2 else { exit(64) }
        let snap = RealPasteboard(pb).snapshot(maxBytes: 64 << 20)
        let obj: [[[String: String]]] = snap.items.map { $0.map { ["t": $0.type, "d": $0.data.base64EncodedString()] } }
        try? JSONSerialization.data(withJSONObject: obj).write(to: URL(fileURLWithPath: argv[2]), options: .atomic)
        chmod(argv[2], 0o600); print("ok \(snap.items.count) ítems \(snap.totalBytes) bytes")
    case "load":
        guard argv.count > 2, let d = try? Data(contentsOf: URL(fileURLWithPath: argv[2])),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [[[String: String]]] else { exit(64) }
        let items = obj.map { $0.map { PasteboardSnapshot.Entry(type: $0["t"] ?? "", data: Data(base64Encoded: $0["d"] ?? "") ?? Data()) } }
        RealPasteboard(pb).restore(PasteboardSnapshot(items: items)); print("ok")
    case "digest": print(RealPasteboard(pb).snapshot(maxBytes: 64 << 20).digest())
    case "text": print(pb.string(forType: .string) ?? "")
    default: FileHandle.standardError.write(Data("clip set|set-n N|clear|digest|text\n".utf8)); exit(64)
    }
    exit(0)
}

// MARK: observador de Accesibilidad (solo lectura): valor del elemento con foco de una app (para pruebas)
if argv.first == "ax" {
    guard argv.count > 2, argv[1] == "value", let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == argv[2] })
    else { FileHandle.standardError.write(Data("ax value <bundle-id>\n".utf8)); exit(64) }
    let el = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue)   // activa el árbol de Accesibilidad de Electron
    var focused: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, kAXFocusedUIElementAttribute as CFString, &focused) == .success, let f = focused else { exit(2) }
    var value: CFTypeRef?
    if AXUIElementCopyAttributeValue(f as! AXUIElement, kAXValueAttribute as CFString, &value) == .success, let s = value as? String { print(s) }
    exit(0)
}

// MARK: ventana
var outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
if let i = argv.firstIndex(of: "--out"), i + 1 < argv.count { outDir = URL(fileURLWithPath: argv[i + 1]) }
let secure = argv.contains("--secure")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

final class FixtureDelegate: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSWindowDelegate {
    var window: NSWindow!
    var textView: NSTextView!
    var total = 0, esc = 0
    let log = outDir.appendingPathComponent("eventos.log")

    func append(_ line: String) {
        if let h = try? FileHandle(forWritingTo: log) { h.seekToEndOfFile(); h.write(Data((line + "\n").utf8)); try? h.close() }
        else { try? (line + "\n").write(to: log, atomically: true, encoding: .utf8) }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let menu = NSMenu(); let appItem = NSMenuItem(); menu.addItem(appItem)
        let appMenu = NSMenu(); appMenu.addItem(withTitle: "Salir", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); appItem.submenu = appMenu
        let editItem = NSMenuItem(); menu.addItem(editItem)
        let edit = NSMenu(title: "Edición")
        edit.addItem(withTitle: "Cortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Pegar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Seleccionar todo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = menu

        window = NSWindow(contentRect: NSRect(x: 200, y: 300, width: 640, height: 260), styleMask: [.titled, .closable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "SkyWhisperFixture"
        let scroll = NSScrollView(frame: window.contentView!.bounds); scroll.autoresizingMask = [.width, .height]
        textView = NSTextView(frame: scroll.bounds); textView.autoresizingMask = [.width, .height]
        textView.isRichText = false; textView.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        textView.isAutomaticQuoteSubstitutionEnabled = false; textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false; textView.isAutomaticSpellingCorrectionEnabled = false
        textView.delegate = self
        scroll.documentView = textView
        window.contentView!.addSubview(scroll)
        window.makeKeyAndOrderFront(nil); window.makeFirstResponder(textView)
        NSApp.activate(ignoringOtherApps: true)

        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [self] ev in
            total += 1; if ev.keyCode == 53 { esc += 1 }
            try? "total=\(total) esc=\(esc)\n".write(to: outDir.appendingPathComponent("teclas.txt"), atomically: true, encoding: .utf8)
            return ev
        }
        try? "total=0 esc=0\n".write(to: outDir.appendingPathComponent("teclas.txt"), atomically: true, encoding: .utf8)
        try? "".write(to: outDir.appendingPathComponent("campo.txt"), atomically: true, encoding: .utf8)
        if secure { EnableSecureEventInput() }
        try? "pid=\(getpid()) secure=\(secure)\n".write(to: outDir.appendingPathComponent("listo"), atomically: true, encoding: .utf8)
    }

    func textDidChange(_ n: Notification) {
        let t = textView.string
        try? t.write(to: outDir.appendingPathComponent("campo.txt"), atomically: true, encoding: .utf8)
        append("text \(nowNs()) \(t.count)")
    }

    func applicationWillTerminate(_ n: Notification) { if secure { DisableSecureEventInput() } }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = FixtureDelegate()
app.delegate = delegate
app.run()
