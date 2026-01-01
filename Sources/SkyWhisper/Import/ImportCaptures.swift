#if SW_E2E
import AppKit
import SwiftUI
import SkyWhisperCore
import SkyWhisperInstall

/// `SkyWhisper capturar-importar --salida FILE.png --fase inicio|vista-previa|trayendo|hecho|rechazado [--idioma es|it|en|pseudo] [--modo claro|oscuro]
///   [--wm-abierta si|no] [--misma-tecla si|no] [--claves FILE] [--escala 2]`
/// Ajustes a 860 × 560 con la caja «Datos de WhisperMax» (la misma composición que `PreferencesView`: cabecera, hueco de 22 y caja) dibujada a un PNG SIN
/// pantalla. La bienvenida usa el mismo modelo por `capturar-bienvenida … --importar <fase>`. Todo es de mentira: las cifras salen de una WhisperMax inventada
/// y el importador no abre nada. «Hay carpeta» o «no la hay» lo decide la casa de la orden (`CFFIXED_USER_HOME`), como en la app de verdad.
@MainActor
enum ImportCaptures {
    /// Cifras de una WhisperMax de tamaño real (las de la prueba con datos reales de la Fase 2, redondeadas).
    static func previewNumbers() -> ImportPreview {
        var p = ImportPreview()
        p.replacements = 43; p.vocabulary = 60; p.newReplacements = 43; p.newVocabulary = 60; p.cleanupPromptOffered = true
        p.historyRows = 9_702; p.historyNew = 9_702
        p.audiosLinked = 1_431; p.audiosInWindow = 1_431; p.audiosToCopy = 1_431; p.audiosToCopyBytes = 2_100_000_000; p.audioBytes = 2_100_000_000
        p.audiosIncoherent = 19; p.unfinishedDictations = 17; p.freeBytes = 24_000_000_000
        return p
    }

    static func reportNumbers() -> ImportReport {
        var r = ImportReport()
        r.dictionary = .done; r.cleanupPrompt = .done; r.history = .done; r.audios = .done
        r.addedReplacements = 43; r.addedVocabulary = 60; r.cleanupPromptSaved = true
        r.historyInserted = 9_702; r.durationsCorrected = 1_431; r.durationsKept = 8_271
        r.audiosCopied = 1_431; r.audiosBytes = 2_100_000_000
        return r
    }

    private static func pump(_ seconds: Double = 0.05, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds * 100)
        repeat { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) } while !done() && Date() < end
    }

    /// Un modelo llevado hasta la fase pedida, con el importador de mentira. `trayendo` se queda a medias de verdad: el trabajo espera sin terminar.
    static func model(fase: String, wmOpen: Bool, sameKey: Bool) -> ImportModel {
        let gate = DispatchSemaphore(value: 0)
        let background = fase == "trayendo"
        let m = ImportModel(folderExists: { ImportRuntime.folderExists() },
                            inspect: { if fase == "rechazado" { throw ImportError.unknownFormat(reason: "db-migrations", foundVersion: nil) }; return previewNumbers() },
                            run: { _ in if background { gate.wait() }; return reportNumbers() },
                            isWhisperMaxRunning: { wmOpen }, sharesKey: { sameKey }, work: background ? DispatchQueue.global() : nil)
        guard m.isAvailable, fase != "inicio" else { return m }
        m.begin()
        pump(until: { if case .looking = m.phase { return false }; return true })
        m.bringAudios = true
        if fase == "hecho" || fase == "trayendo" { m.bring(); pump(until: { if case .done = m.phase { return true }; return fase == "trayendo" && m.phase == .bringing }) }
        return m
    }

    static func options(_ argv: [String]) -> [String: String] {
        var opt: [String: String] = [:]
        var i = 0
        while i < argv.count {
            if argv[i].hasPrefix("--") {
                let k = String(argv[i].dropFirst(2))
                if i + 1 < argv.count, !argv[i + 1].hasPrefix("--") { opt[k] = argv[i + 1]; i += 2 } else { opt[k] = "1"; i += 1 }
            } else { i += 1 }
        }
        return opt
    }

    static func run(_ argv: [String]) -> Int32 {
        let opt = options(argv)
        guard let out = opt["salida"] else {
            FileHandle.standardError.write(Data("uso: capturar-importar --salida FILE.png --fase inicio|vista-previa|trayendo|hecho|rechazado [--idioma es|it|en] [--modo claro|oscuro]\n".utf8))   // i18n:no uso de una herramienta de desarrollo, solo con -DSW_E2E
            return 64
        }
        if let l = opt["idioma"] { L10n.force(language: l) }
        let clavesFile = opt["claves"]; if clavesFile != nil { L10n.startRecording() }
        defer { if let f = clavesFile { try? L10n.stopRecording().joined(separator: "\n").write(toFile: f, atomically: true, encoding: .utf8) } }
        let scale = Double(opt["escala"] ?? "") ?? 1
        let dark = opt["modo"] == "oscuro"
        NSApplication.shared.setActivationPolicy(.prohibited)
        let fase = ["vista-previa": "vista-previa", "trayendo": "trayendo", "hecho": "hecho", "rechazado": "rechazado"][opt["fase"] ?? ""] ?? "inicio"
        let m = model(fase: fase, wmOpen: opt["wm-abierta"] != "no", sameKey: opt["misma-tecla"] != "no")
        let size = CGSize(width: 860, height: 560)
        let screen = VStack(spacing: 0) {
            SectionHeader(L("section.settings"), subtitle: L("settings.subtitle"))
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Metrics.boxGap) { ImportBox(model: m) }
                    .padding(.leading, Theme.Metrics.contentLeading).padding(.trailing, 22).padding(.bottom, 28)
            }
        }.frame(width: size.width, height: size.height).background(Theme.windowBackground(dark))
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: screen)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.appearance = appearance; window.contentView = host; window.setContentSize(size)
        host.appearance = appearance; host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.6)); host.layoutSubtreeIfNeeded()
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return 1 }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        guard (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))) != nil else { return 1 }
        print("captura \(out) fase \(fase) \(dark ? "oscuro" : "claro") tarjeta \(m.isAvailable ? "si" : "no")")   // i18n:no salida de una herramienta de desarrollo
        return 0
    }
}
#endif
