#if SW_E2E
import AppKit
import SwiftUI
import SkyWhisperCore
import SkyWhisperInstall

/// `SkyWhisper capturar-bienvenida --salida FILE.png --paso 1…6 [--modo claro|oscuro] [--memoria 8|16] [--permisos ninguno|mixto|todos]
///   [--descarga ninguna|voz|limpieza|pausa|sin-red|error|lista] [--disco-libre-gb N] [--tecla escuchando]
///   [--idioma es|it|en|pseudo] [--claves FILE] [--escala 2]`
/// Dibuja la bienvenida a un PNG SIN pantalla (como `capturar`): no abre ventana, no pide permisos, no usa la red ni el disco de nadie.
/// Los permisos son de mentira (la tarjeta muestra los tres estados) y los modelos, un manifiesto inventado.
@MainActor
enum WelcomeCaptures {
    final class FakePerms: PermissionProviding {
        var states: [WelcomePermission: WelcomePermissionState]
        init(_ s: [WelcomePermission: WelcomePermissionState]) { states = s }
        func state(_ p: WelcomePermission) -> WelcomePermissionState { states[p] ?? .denied }
        func openPanel(_ p: WelcomePermission) {}
        func requestMicrophone() {}
    }

    static func run(_ argv: [String]) -> Int32 {
        var opt: [String: String] = [:]
        var i = 0
        while i < argv.count {
            if argv[i].hasPrefix("--") {
                let k = String(argv[i].dropFirst(2))
                if i + 1 < argv.count, !argv[i + 1].hasPrefix("--") { opt[k] = argv[i + 1]; i += 2 } else { opt[k] = "1"; i += 1 }
            } else { i += 1 }
        }
        guard let out = opt["salida"] else {
            FileHandle.standardError.write(Data("uso: capturar-bienvenida --salida FILE.png --paso 1…6 [--modo claro|oscuro] [--memoria 8|16] [--permisos ninguno|mixto|todos] [--descarga …]\n".utf8))   // i18n:no uso de una herramienta de desarrollo, solo con -DSW_E2E
            return 64
        }
        // `--idioma es|it|en|pseudo` fija el idioma; `--claves FILE` guarda las claves de texto pintadas; `--escala 2` la resolución del PNG (para el OCR).
        if let l = opt["idioma"] { L10n.force(language: l) }
        let clavesFile = opt["claves"]; if clavesFile != nil { L10n.startRecording() }
        defer { if let f = clavesFile { try? L10n.stopRecording().joined(separator: "\n").write(toFile: f, atomically: true, encoding: .utf8) } }
        let scale = Double(opt["escala"] ?? "") ?? 1
        let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
        let dark = opt["modo"] == "oscuro"
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sw-bienvenida-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let rev = String(repeating: "a", count: 40), sha = String(repeating: "b", count: 64)
        let manifest = ModelManifest(modelos: [
            ModelSpec(id: ModelID.voice, repo: "o/v", revision: rev, archivos: [ModelFile(ruta: "weights.safetensors", bytes: 1_613_977_612, sha256: sha)]),
            ModelSpec(id: ModelID.cleanup, repo: "o/l", revision: rev, archivos: [ModelFile(ruta: "model.safetensors", bytes: 2_274_445_071, sha256: sha)]),
        ])
        let mem = UInt64(Double(opt["memoria"] ?? "16") ?? 16) * (1 << 30)
        let free = Int64((Double(opt["disco-libre-gb"] ?? "120") ?? 120) * 1_000_000_000)
        let dl = ModelDownloader(manifest: manifest, source: ModelSource(base: URL(string: "http://127.0.0.1:9")!), modelsRoot: tmp.appendingPathComponent("Models"))   // i18n:no nombre de una carpeta, no texto
        let co = InstallCoordinator(downloader: dl, stateURL: tmp.appendingPathComponent("install.json"), tier: MemoryTier.tier(physicalMemory: mem), publish: { $0() })
        let perms: [WelcomePermission: WelcomePermissionState]
        switch opt["permisos"] ?? "mixto" {
        case "todos": perms = [.microphone: .granted, .accessibility: .granted, .inputMonitoring: .granted]
        case "ninguno": perms = [.microphone: .notDetermined, .accessibility: .denied, .inputMonitoring: .denied]
        default: perms = [.microphone: .granted, .accessibility: .denied, .inputMonitoring: .notDetermined]
        }
        let snapshot = SystemSnapshot(appleSilicon: true, osMajor: 27, physicalMemory: mem, freeDiskBytes: free)
        let model = WelcomeModel(coordinator: co, permissions: FakePerms(perms), snapshot: { snapshot }, resumeAt: Int(opt["paso"] ?? "1") ?? 1)
        func prog(_ f: Double, of total: Int64) -> ModelPhase {
            .downloading(DownloadProgress(bytesDone: Int64(Double(total) * f), bytesTotal: total, bytesPerSecond: 38_000_000, waitingForNetwork: false))
        }
        let v: Int64 = 1_613_977_612, c: Int64 = 2_274_445_071
        switch opt["descarga"] ?? "ninguna" {
        case "voz": co.previewSet(voice: prog(0.42, of: v), cleanup: .pending); model.startPreview()
        case "limpieza": co.previewSet(voice: .done, cleanup: prog(0.31, of: c)); model.startPreview()
        case "pausa": co.previewSet(voice: .paused, cleanup: .pending); model.startPreview()
        case "sin-red": co.previewSet(voice: .waitingForNetwork, cleanup: .pending); model.startPreview()
        case "error": co.previewSet(voice: .failed(.notEnoughDisk(missingBytes: 1_800_000_000)), cleanup: .pending); model.startPreview()
        case "lista": co.previewSet(voice: .done, cleanup: .done); model.startPreview()
        default: break
        }
        let store = SettingsAccess(controller: SettingsController(url: tmp.appendingPathComponent("settings.json")))
        let picker = HotkeyPickerModel(settings: store)
        if opt["tecla"] == "escuchando" { picker.startListening() }
        let env = WelcomeEnvironment(hotkey: picker, launchAtLogin: LaunchAtLoginModel(service: InertLoginItem()))
        // `--importar inicio|vista-previa|trayendo|hecho|rechazado` (con `--wm-abierta si|no` y `--misma-tecla si|no`): la tarjeta «Traer mis datos…» del paso 6.
        if let fase = opt["importar"] { env.importModel = ImportCaptures.model(fase: fase, wmOpen: opt["wm-abierta"] != "no", sameKey: opt["misma-tecla"] != "no") }
        let size = WelcomeView.size
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: WelcomeView(model: model, env: env))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.appearance = appearance; window.contentView = host; window.setContentSize(size)
        host.appearance = appearance; host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.6)); host.layoutSubtreeIfNeeded()
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return 1 }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        guard (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))) != nil else { return 1 }
        print("captura \(out) paso \(model.step) \(dark ? "oscuro" : "claro")")
        return 0
    }
}
#endif
