#if SW_E2E
import AppKit
import SwiftUI
import SkyWhisperCore
import SkyWhisperInstall

/// `SkyWhisper capturar-desinstalar --salida FILE.png [--idioma es|it|en|pseudo] [--modo claro|oscuro] [--conservar si|no] [--estado revisando|listo|negado|sin-conservar]`
/// Dibuja el diálogo «Desinstalar SkyWhisper…» a un PNG SIN pantalla. Trabaja sobre una casa inventada en una carpeta temporal (archivos dispersos con los
/// tamaños de verdad: no ocupan disco) y no toca nada de nadie.
@MainActor
enum UninstallCaptures {
    static func run(_ argv: [String]) -> Int32 {
        var opt: [String: String] = [:]
        var i = 0
        while i < argv.count {
            if argv[i].hasPrefix("--") { let k = String(argv[i].dropFirst(2)); if i + 1 < argv.count, !argv[i + 1].hasPrefix("--") { opt[k] = argv[i + 1]; i += 2 } else { opt[k] = "1"; i += 1 } } else { i += 1 }
        }
        guard let out = opt["salida"] else { return 64 }
        if let l = opt["idioma"] { _ = L10n.force(language: l) }
        NSApplication.shared.setActivationPolicy(.prohibited)
        let dark = opt["modo"] == "oscuro"
        let fm = FileManager.default
        let house = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sw-desinst-\(UUID().uuidString.prefix(6))", isDirectory: true).resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: house) }
        let data = house.appendingPathComponent("Library/Application Support/SkyWhisper")   // i18n:no ruta de una carpeta inventada
        func sparse(_ rel: String, _ size: UInt64, base: URL? = nil) {
            let u = (base ?? data).appendingPathComponent(rel)
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: u.path, contents: nil)
            if let h = try? FileHandle(forWritingTo: u) { try? h.truncate(atOffset: size); try? h.close() }
        }
        sparse("Models/whisper-large-v3-turbo/weights.safetensors", 1_613_977_612); sparse("Models/qwen3-4b-instruct-2507-4bit/model.safetensors", 2_263_022_417)
        sparse("history.sqlite", 4_200_000); sparse("recordings/1/output.wav", 38_000_000); sparse("settings.json", 7_700); sparse("logs/app.log", 120_000)
        let id = "com.scalasai.skywhisper"
        sparse("Library/Preferences/\(id).plist", 3_000, base: house); sparse("Library/Caches/\(id)/Cache.db", 1_200_000, base: house)   // i18n:no rutas de una carpeta inventada
        let app = house.appendingPathComponent("Applications/SkyWhisper.app"); sparse("Contents/MacOS/SkyWhisper", 369_000_000, base: app)
        let login = InertLoginItem(status: .enabled)
        let noHouse = opt["estado"] == "negado"
        let env = UninstallEnvironment(home: house, dataRoot: data, bundleID: id, appBundle: app, trashDirectory: house.appendingPathComponent(".Trash"),
                                       house: noHouse ? nil : house, requireHouse: noHouse)
        let model = UninstallModel(makeUninstaller: { Uninstaller(env: env, loginItem: login, clearDefaults: { _ in }) }, work: nil)
        model.keepDictations = opt["conservar"] != "no"
        model.begin()
        switch opt["estado"] ?? "revisando" {
        case "listo": model.removeEverything()
        case "negado": model.removeEverything()
        case "sin-conservar": model.keepDictations = false
        default: break
        }
        let size = NSSize(width: 580, height: opt["estado"] == "listo" ? 140 : 560)
        let view = UninstallSheet(model: model, close: {}).background(Theme.windowBackground(dark))
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = appearance; window.contentView = host; window.setContentSize(size); host.appearance = appearance; host.frame = NSRect(origin: .zero, size: size)
        let fit = host.fittingSize; host.frame = NSRect(origin: .zero, size: NSSize(width: 580, height: max(fit.height, 100)))
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.5)); host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 1 }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))) != nil else { return 1 }
        print("captura \(out) \(L10n.current) \(dark ? "oscuro" : "claro") estado \(opt["estado"] ?? "revisando")")   // i18n:no salida de una herramienta de desarrollo
        return 0
    }
}
#endif
