#if SW_E2E
import AppKit
import AVFoundation
import SkyWhisperCore
import SkyWhisperPlatform
import SkyWhisperInstall

// Canal de pruebas (solo con -DSW_E2E): un socket Unix `control.sock` en modo 600 que acepta líneas de JSON.
// La variante instalada no lleva este código ni sus cadenas. Todo comando se valida: operaciones y campos conocidos.

/// Estado y opciones de las pruebas de punta a punta.
final class E2EState: @unchecked Sendable {
    private let lock = NSLock()
    private var files: [URL] = []
    var startDelayMs = 0
    var engineMode = "real"            // real | off | empty | fixed
    var fixedText = "Esta es una frase fija de prueba."
    var results: [DictationResult] = []
    /// Solo para la prueba sin teclas (`SW_PEGADO_SECO=1`): no se pega nada (ni ⌘V ni portapapeles); se da por «pegado».
    var dryPaste = false

    init(environment env: [String: String]) {
        dryPaste = env["SW_PEGADO_SECO"] == "1"
        engineMode = env["SW_ENGINE_MODE"] ?? "real"
        startDelayMs = Int(env["SW_START_DELAY_MS"] ?? "") ?? 0
    }

    func wrap(_ real: Transcriber) -> Transcriber { FaultTranscriber(state: self, inner: real) }
    func wrapSink(_ real: TextSink) -> TextSink { DrySink(state: self, inner: real) }

    func apply(to cfg: inout DictationController.Config, paster: Paster) {
        let env = ProcessInfo.processInfo.environment
        if env["SW_NO_QUEUE"] == "1" { cfg.queueEnabled = false }
        if let v = Int(env["SW_PASTE_PRE_MS"] ?? "") { paster.constants.preDelayMs = v }
        if let v = Int(env["SW_PASTE_RESTORE_MS"] ?? "") { paster.constants.restoreDelayMs = v }
    }

    func apply(to gesture: KeyGesture) {
        let env = ProcessInfo.processInfo.environment
        if let v = Double(env["SW_HOLD_MIN"] ?? "") { gesture.constants.holdMin = v }      // control «--sin-filtro» de 1.2
    }

    func queue(_ url: URL) { lock.lock(); files.append(url); lock.unlock() }
    func clearQueue() { lock.lock(); files = []; lock.unlock() }

    func nextSource() throws -> AudioSource? {
        lock.lock(); let f = files.isEmpty ? nil : files.removeFirst(); lock.unlock()
        guard let f else { return nil }
        let src: AudioSource = try FileAudioSource(url: f, realTime: true)
        return startDelayMs > 0 ? DelayedAudioSource(src, delayMs: startDelayMs) : src
    }

    func record(_ r: DictationResult) { lock.lock(); results.append(r); lock.unlock() }
    func resultsSince(_ i: Int) -> [DictationResult] { lock.lock(); defer { lock.unlock() }; return Array(results.dropFirst(i)) }
}

/// Sustituto del motor para los controles negativos: apagado, vacío o frase fija.
final class FaultTranscriber: Transcriber, @unchecked Sendable {
    let state: E2EState; let inner: Transcriber
    init(state: E2EState, inner: Transcriber) { self.state = state; self.inner = inner }
    func transcribe(wav: URL, language: String?, bias: String?, timeout: TimeInterval) throws -> TranscriptionResult {
        switch state.engineMode {
        case "off": throw EngineError.notRunning
        case "empty": return TranscriptionResult(text: "", language: "es", engineMs: 1)
        case "fixed": return TranscriptionResult(text: state.fixedText, language: "es", engineMs: 1)
        default: return try inner.transcribe(wav: wav, language: language, bias: bias, timeout: timeout)
        }
    }
}

/// Teclas y modificadores que sabe publicar el canal de pruebas.
enum SyntheticKeys {
    struct Mod { let keyCode: UInt16; let device: UInt64; let aggregate: UInt64 }
    static let mods: [String: Mod] = [
        "altRight": Mod(keyCode: 61, device: 0x40, aggregate: 0x80000),
        "altLeft": Mod(keyCode: 58, device: 0x20, aggregate: 0x80000),
        "cmdRight": Mod(keyCode: 54, device: 0x10, aggregate: 0x100000),
        "cmdLeft": Mod(keyCode: 55, device: 0x08, aggregate: 0x100000),
        "shiftRight": Mod(keyCode: 60, device: 0x04, aggregate: 0x20000),
        "ctrlRight": Mod(keyCode: 62, device: 0x2000, aggregate: 0x40000),
    ]
    static let flagNames: [String: UInt64] = ["cmd": 0x100000, "alt": 0x80000, "shift": 0x20000, "ctrl": 0x40000]
}

/// Con `SW_PEGADO_SECO=1` no toca el teclado ni el portapapeles; si no, pega de verdad.
final class DrySink: TextSink, @unchecked Sendable {
    private let state: E2EState; private let inner: TextSink
    init(state: E2EState, inner: TextSink) { self.state = state; self.inner = inner }
    func insert(_ text: String) -> PasteOutcome { state.dryPaste ? .pasted : inner.insert(text) }
}

final class DevControl: @unchecked Sendable {
    private unowned let app: AppDelegate
    private var fd: Int32 = -1
    private var path: URL?
    private let queue = DispatchQueue(label: "skywhisper.devcontrol", attributes: .concurrent)

    init(app: AppDelegate) { self.app = app }

    func start(at url: URL) {
        path = url
        unlink(url.path)
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return }
        var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(url.path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { close(s); return }
        withUnsafeMutableBytes(of: &addr.sun_path) { p in for (i, b) in bytes.enumerated() { p[i] = UInt8(bitPattern: b) } }
        let old = umask(0o177)
        let rc = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        umask(old)
        guard rc == 0, listen(s, 8) == 0 else { close(s); return }
        chmod(url.path, 0o600)
        fd = s
        let t = Thread { [weak self] in self?.acceptLoop() }
        t.name = "skywhisper.devcontrol.accept"; t.start()
    }

    func stop() { if fd >= 0 { close(fd); fd = -1 }; if let p = path { unlink(p.path) } }

    private func acceptLoop() {
        while fd >= 0 {
            let c = accept(fd, nil, nil)
            if c < 0 { break }
            queue.async { [self] in serve(c) }
        }
    }

    private func serve(_ c: Int32) {
        defer { close(c) }
        var buf = Data()
        var byte: UInt8 = 0
        while read(c, &byte, 1) == 1 {
            if byte == 10 {
                let reply = handle(line: buf); buf = Data()
                var out = reply; out.append(10)
                _ = out.withUnsafeBytes { write(c, $0.baseAddress, out.count) }
            } else { buf.append(byte); if buf.count > 1 << 20 { return } }
        }
    }

    private func json(_ o: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data("{\"ok\":false}".utf8) }
    private func fail(_ m: String) -> Data { json(["ok": false, "error": m]) }

    private func handle(line: Data) -> Data {
        guard let any = try? JSONSerialization.jsonObject(with: line), let req = any as? [String: Any], let op = req["op"] as? String
        else { return fail("json no válido") }
        switch op {
        case "status": return status()
        case "results": return resultsOp(req)
        case "queueFile": return queueFile(req)
        case "clearQueue": app.e2e.clearQueue(); return json(["ok": true])
        case "sequence": return sequence(req)
        case "setHotkey": return setHotkey(req)
        case "setGesture": return setGesture(req)
        case "setPaste": return setPaste(req)
        case "setEngineMode": return setEngineMode(req)
        case "setStartDelay": app.e2e.startDelayMs = max(0, min(5000, req["ms"] as? Int ?? 0)); return json(["ok": true])
        case "setQueue": app.controller.updateConfig { $0.queueEnabled = (req["enabled"] as? Bool) ?? true }; return json(["ok": true])
        case "pillDemo": return pillDemo(req)
        case "showWindow": DispatchQueue.main.async { self.app.mainWindow.show() }; return json(["ok": true])
        case "snapshot": return snapshot(req)
        case "windowInfo": return windowInfo()
        case "dictate": return dictate(req)
        case "setCleanup":
            app.controller.updateConfig { c in
                if let e = req["enabled"] as? Bool { c.cleanupEnabled = e }
                if let v = req["maxMs"] as? Int, (0...10_000).contains(v) { c.cleanup.maxMs = v }
                if let v = req["ceilingMs"] as? Int, (0...60_000).contains(v) { c.cleanup.ceilingMs = v }      // el techo del presupuesto, para probar la limpieza en un Mac cargado
            }
            return json(["ok": true])
        case "installStart": return installStart(req)
        case "installStatus": return installStatus()
        case "uninstall": return uninstall(req)
        case "wmImportInspect": return wmImportInspect()
        case "wmImportRun": return wmImportRun(req)
        case "quit": DispatchQueue.main.async { self.app.quitFromControlChannel = true; NSApp.terminate(nil) }; return json(["ok": true])
        default: return fail("operación desconocida: \(op)")
        }
    }

    /// Enseña la píldora (y el icono de la barra y la ventana) con un estado, SIN dictado, sin teclas y sin pegar nada.
    /// Campos opcionales: `seconds` (reloj), `words` (palabras), `wave` (onda de prueba fija), `appearance` (`light`/`dark`/`system`, de toda la app), `pill: false` (solo el icono de la barra, sin enseñar la píldora).
    private static func demoState(_ req: [String: Any]) -> DictationState? {
        switch req["state"] as? String ?? "listening" {
        case "listening": return .listening(handsFree: false)
        case "processing": return .processing
        case "pasted": return .pasted
        case "noSpeech": return .noSpeech
        case "error": return .error(req["message"] as? String ?? "No se pudo pegar")
        case "idle": return .idle
        default: return nil
        }
    }

    private func pillDemo(_ req: [String: Any]) -> Data {
        guard let st = Self.demoState(req) else { return fail("estado desconocido: \(req["state"] as? String ?? "")") }
        let showPill = req["pill"] as? Bool ?? true
        let seconds = req["seconds"] as? Int, words = req["words"] as? Int, wave = req["wave"] as? Bool ?? false
        if let a = req["appearance"] as? String {
            guard ["light", "dark", "system"].contains(a) else { return fail("apariencia desconocida: \(a)") }
            DispatchQueue.main.async { NSApp.appearance = a == "system" ? nil : NSAppearance(named: a == "dark" ? .darkAqua : .aqua) }
        }
        let misplace = req["descolocar"] as? Bool ?? false       // control: la primera lectura dice que macOS la dejó fuera de la pantalla
        DispatchQueue.main.async {
            if misplace {
                var first = true
                self.app.pill.realOrigin = { n in guard let r = PillController.serverOrigin(n) else { return nil }; defer { first = false }; return first ? CGPoint(x: r.x + 3276, y: r.y) : r }
            }
            if showPill { self.app.pill.update(st) }
            if let s = seconds { self.app.pillModel.listeningSince = Date().addingTimeInterval(-Double(s)) }
            if let w = words { self.app.pillModel.words = w }
            if wave { self.app.pillModel.levels = (0..<Theme.barCount).map { Float(0.25 + 0.55 * abs(sin(Double($0) * 0.9))) } }
            self.app.status.update(st); self.app.appModel.state = st
        }
        return json(["ok": true])
    }

    /// Vista previa SIN pantalla: dibuja la vista de la píldora o de la ventana en un PNG (para revisar la maqueta; no es una captura real).
    private func snapshot(_ req: [String: Any]) -> Data {
        guard let target = req["target"] as? String, let path = req["path"] as? String, path.hasSuffix(".png") else { return fail("faltan target y path (.png)") }
        let dark = (req["appearance"] as? String) == "dark"
        if target == "bar" { return barSnapshot(req, path: path, dark: dark) }
        var ok = false
        DispatchQueue.main.sync {
            let view: NSView? = target == "pill" ? app.pill.contentView : app.mainWindow.contentView
            guard let v = view else { return }
            if let st = Self.demoState(req) {
                if target == "pill" {
                    app.pillModel.state = st
                    if let sec = req["seconds"] as? Int { app.pillModel.listeningSince = Date().addingTimeInterval(-Double(sec)) }
                    if let w = req["words"] as? Int { app.pillModel.words = w }
                    if req["wave"] as? Bool ?? false { app.pillModel.levels = (0..<Theme.barCount).map { Float(0.25 + 0.55 * abs(sin(Double($0) * 0.9))) } }
                } else { app.appModel.state = st }
            }
            v.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            if target == "pill" { v.setFrameSize(v.fittingSize) }
            v.layoutSubtreeIfNeeded()
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            ok = (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
        }
        return ok ? json(["ok": true]) : fail("no se pudo dibujar")
    }

    /// Vista previa SIN pantalla del icono de la barra: la plantilla del estado, teñida como la barra (negro sobre claro, blanco sobre oscuro),
    /// a 8× sobre un fondo liso del tamaño del hueco real (`barLength` × 24 pt). Solo para revisar la forma; no es una captura real.
    private func barSnapshot(_ req: [String: Any], path: String, dark: Bool) -> Data {
        guard let st = Self.demoState(req) else { return fail("estado desconocido") }
        let kind: BarGlyph.Kind
        switch st { case .listening: kind = .recording; case .processing: kind = .processing(phase: 0.3); default: kind = .idle }
        let img = BarGlyph.image(kind), scale: CGFloat = 8
        let w = StatusController.barLength, h: CGFloat = 24
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w * scale), pixelsHigh: Int(h * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return fail("no se pudo dibujar") }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        (dark ? NSColor(srgbRed: 0.16, green: 0.16, blue: 0.18, alpha: 1) : NSColor(srgbRed: 0.94, green: 0.95, blue: 0.96, alpha: 1)).setFill()
        NSRect(x: 0, y: 0, width: w * scale, height: h * scale).fill()
        let r = NSRect(x: (w - img.size.width) / 2 * scale, y: (h - img.size.height) / 2 * scale, width: img.size.width * scale, height: img.size.height * scale)
        let tinted = NSImage(size: r.size, flipped: false) { rect in
            img.draw(in: rect); (dark ? NSColor.white : NSColor.black).setFill(); rect.fill(using: .sourceIn); return true
        }
        tinted.draw(in: r)
        NSGraphicsContext.restoreGraphicsState()
        let ok = (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
        return ok ? json(["ok": true, "widthPt": w, "glyphWidthPt": img.size.width]) : fail("no se pudo escribir")
    }

    // MARK: La descarga de los modelos desde la prueba de punta a punta (sin ventana ni clics)

    /// Hace lo que «Descargar» (con el aviso de conexión ya aceptado): `cleanup` decide si baja también la limpieza.
    private func installStart(_ req: [String: Any]) -> Data {
        let withCleanup = req["cleanup"] as? Bool ?? true
        var ok = false
        DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                app.install.startDownloadFromControl(withCleanup: withCleanup, settings: app.settingsController, loginItem: app.appModel.loginItem)
                ok = app.install.coordinator != nil
            }
        }
        return ok ? json(["ok": true]) : fail("no hay manifiesto de modelos")
    }

    private func phaseText(_ p: ModelPhase) -> [String: Any] {
        switch p {
        case .pending: return ["phase": "pending"]
        case .paused: return ["phase": "paused"]
        case .waitingForNetwork: return ["phase": "waiting"]
        case .done: return ["phase": "done"]
        case .failed(let f): return ["phase": "failed", "why": "\(f)"]
        case .downloading(let d): return ["phase": "downloading", "done": d.bytesDone, "total": d.bytesTotal]
        }
    }

    private func installStatus() -> Data {
        var out: [String: Any] = ["ok": true]
        let i = app.install!
        out["voiceReady"] = i.voiceReady; out["cleanupReady"] = i.cleanupReady
        out["cleanerAvailable"] = app.cleanerAvailable; out["cleanupPrimed"] = app.cleanupPrimed
        out["needsWelcome"] = i.needsWelcome
        out["handoff"] = "\(app.handoff?.state ?? .idle)"
        out["engineWarm"] = app.engineWarm
        out["engineStatus"] = "\(app.appModel.engineStatus)"
        out["tier"] = MemoryTier.current.rawValue
        out["dataMigration"] = "\(i.dataMigration)"
        DispatchQueue.main.sync {
            if let c = i.coordinator { out["voice"] = phaseText(c.voice); out["cleanup"] = phaseText(c.cleanup); out["welcomeSaved"] = "\(c.savedState.bienvenida)" }
            out["cleanupRibbon"] = app.appModel.cleanupDownload as Any? ?? NSNull()
            out["welcomeVisible"] = MainActor.assumeIsolated { i.welcomeVisible }
        }
        return json(out)
    }

    /// «Quitar todo» / «Quitar solo los modelos» desde la prueba de punta a punta. Usa el MISMO desinstalador que el botón de Ajustes, con el mismo
    /// entorno (`UninstallRuntime`): la variante de pruebas se niega si no hay casa de prueba (`SW_CASA_PRUEBA`) o si una ruta cae fuera de ella. Con `exit: true`
    /// la app sale al terminar (como al desinstalar de verdad).
    private func uninstall(_ req: [String: Any]) -> Data {
        let env = UninstallRuntime.environment(paths: app.paths)
        let mode: UninstallMode = (req["mode"] as? String) == "models" ? .modelsOnly : .everything(keepDictations: req["keepDictations"] as? Bool ?? true)
        let permissions = UninstallRuntime.permissionMode(req["resetPermissions"] as? Bool ?? false)
        let u = Uninstaller(env: env, loginItem: nil)      // las pruebas nunca tocan el arranque al encender (SMAppService) de nadie
        var out: [String: Any] = ["home": env.home.path, "dataRoot": env.dataRoot.path, "house": env.house?.path ?? NSNull()]
        do {
            let plan = u.plan(keepDictations: { if case .everything(let k) = mode { return k }; return true }())
            out["planBytes"] = plan.totalBytes; out["keptBytes"] = plan.keptBytes
            let r = try u.run(mode: mode, permissions: permissions)
            out["ok"] = r.ok; out["removedBytes"] = r.removedBytes; out["removedCount"] = r.removedCount; out["failed"] = r.failed; out["kept"] = r.kept
            out["appTrashedTo"] = r.appTrashedTo ?? NSNull(); out["permissionsCommand"] = r.permissionsCommand ?? NSNull(); out["permissionsRan"] = r.permissionsRan
            if req["exit"] as? Bool == true { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) } }
        } catch let refusal as UninstallRefusal {
            out["ok"] = false; out["refused"] = refusal.code; out["why"] = refusal.description
        } catch { out["ok"] = false; out["error"] = "\(error)" }
        return json(out)
    }

    /// «Traer mis datos…» sin pulsar nada: mira con el MISMO importador y las mismas instancias vivas que la pantalla. Solo cifras y códigos.
    private func wmImportInspect() -> Data {
        guard ImportRuntime.folderExists() else { return json(["ok": false, "error": "sin carpeta"]) }
        do {
            let p = try ImportRuntime.importer(app: app.appModel).inspect()
            return json(["ok": true, "replacements": p.replacements, "vocabulary": p.vocabulary, "newReplacements": p.newReplacements, "newVocabulary": p.newVocabulary,
                         "conflicts": p.replacementConflicts, "cleanupOffered": p.cleanupPromptOffered, "historyRows": p.historyRows, "historyNew": p.historyNew,
                         "audiosLinked": p.audiosLinked, "audiosToCopy": p.audiosToCopy, "audiosToCopyBytes": p.audiosToCopyBytes, "audiosIncoherent": p.audiosIncoherent,
                         "audiosOutsideWindow": p.audiosOutsideWindow, "unfinished": p.unfinishedDictations, "diskEnough": p.diskEnough])
        } catch let e as ImportError { return json(["ok": false, "rejected": e.code])
        } catch { return json(["ok": false, "error": "otro"]) }
    }

    /// Trae lo que diga `parts` (`dictionary`, `cleanup`, `history`, `audios`) con el mismo importador y las instancias vivas de la app. Solo cifras y códigos.
    private func wmImportRun(_ req: [String: Any]) -> Data {
        guard ImportRuntime.folderExists() else { return json(["ok": false, "error": "sin carpeta"]) }
        let parts = Set((req["parts"] as? [String]) ?? ["dictionary", "cleanup", "history"])
        let options = ImportOptions(dictionary: parts.contains("dictionary"), cleanupPrompt: parts.contains("cleanup"), history: parts.contains("history"), audios: parts.contains("audios"))
        do {
            let r = try ImportRuntime.importer(app: app.appModel).run(options)
            DispatchQueue.main.async { self.app.appModel.reloadLatest() }
            return json(["ok": true, "report": r.description, "rowsInserted": r.historyInserted, "rowsAlreadyThere": r.historyAlreadyThere, "addedReplacements": r.addedReplacements,
                         "addedVocabulary": r.addedVocabulary, "audiosCopied": r.audiosCopied, "durationsCorrected": r.durationsCorrected, "durationsKept": r.durationsKept])
        } catch let e as ImportError { return json(["ok": false, "rejected": e.code])
        } catch { return json(["ok": false, "error": "otro"]) }
    }

    private func windowInfo() -> Data {
        var out: [String: Any] = [:]
        DispatchQueue.main.sync {
            out["windowVisible"] = app.mainWindow.isVisible; out["windowNumber"] = app.mainWindow.windowNumber
            out["pillVisible"] = app.pill.isVisible; out["pillRebuilds"] = app.pill.rebuilds
            // Marcos en coordenadas de pantalla con el origen arriba a la izquierda (para `screencapture -R`).
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            func rect(_ r: NSRect?) -> Any { guard let r else { return NSNull() }; return [r.minX, top - r.maxY, r.width, r.height] }
            out["pillFrame"] = rect(app.pill.isVisible ? app.pill.frame : nil)
            out["statusItemFrame"] = rect(app.status.buttonFrame); out["statusItemLength"] = app.status.itemLength
            out["windowFrame"] = rect(app.mainWindow.frame)
            out["activationPolicy"] = NSApp.activationPolicy().rawValue
        }
        out["ok"] = true
        return json(out)
    }

    private func status() -> Data {
        let perms = Dictionary(uniqueKeysWithValues: Permissions.snapshot().map { ($0.key.rawValue, $0.value.rawValue) })
        var out: [String: Any] = [
            "ok": true, "capturing": app.controller.isCapturing, "engineCalls": app.controller.engineCalls,
            "discards": app.controller.discards, "dropped": app.controller.droppedForQueue,
            "rows": (try? app.history?.count()) ?? -1,
            "recordings": ((try? FileManager.default.contentsOfDirectory(atPath: app.paths.recordings.path)) ?? []).count,
            "permissions": perms, "frontApp": FrontApp.bundleID ?? "", "ownBundle": Bundle.main.bundleIdentifier ?? "",
            "hotkey": ["keyCode": app.tap.hotkey.keyCode, "deviceMask": app.tap.hotkey.deviceMask],
            "tap": ["running": app.tap.isRunning, "main": app.tap.mainTapEnabled, "esc": app.tap.escTapEnabled,
                    "escConsumed": app.tap.escConsumed, "reenabled": app.tap.reenableCount],
            "engineMode": app.e2e.engineMode, "build": BuildStamp.value,
            "statusIcon": app.status.hasIcon, "secureInput": SecureInput.isEnabled(), "engineWarm": app.engineWarm, "pid": getpid(),
        ]
        DispatchQueue.main.sync { out["pillVisible"] = app.pill.isVisible }
        return json(out)
    }

    private func resultsOp(_ req: [String: Any]) -> Data {
        let from = req["from"] as? Int ?? 0
        let items = app.e2e.resultsSince(from).map { r -> [String: Any] in
            let row = try? app.history?.fetch(id: r.id)
            return ["id": r.id, "text": r.text, "outcome": r.outcome.rawValue, "micStartMs": r.micStartMs as Any? ?? NSNull(),
             "releaseToTextMs": r.releaseToTextMs as Any? ?? NSNull(),
             "cleanupOutcome": row?.cleanupOutcome as Any? ?? NSNull(), "source": row?.source as Any? ?? NSNull(), "rawChars": row?.rawResult.count as Any? ?? NSNull(),
             "llmChars": row?.llmResult?.count as Any? ?? NSNull(), "timingsJson": row?.timingsJson as Any? ?? NSNull()]
        }
        return json(["ok": true, "results": items, "total": from + items.count])
    }

    /// Un dictado SIN teclas: el controlador recibe las mismas órdenes que daría la tecla (empezar, y terminar al acabar el audio).
    private func dictate(_ req: [String: Any]) -> Data {
        guard let p = req["path"] as? String, p.hasSuffix(".wav"), let wav = try? WAVReader.read(URL(fileURLWithPath: p)) else { return fail("falta un .wav legible") }
        let seconds = Double(wav.samples.count) / 16_000
        app.e2e.queue(URL(fileURLWithPath: p))
        app.controller.perform(.startCapture, at: SystemClock().now)
        Thread.sleep(forTimeInterval: seconds + 0.2)
        app.controller.perform(.stopAndTranscribe, at: SystemClock().now)
        return json(["ok": true, "seconds": seconds])
    }

    private func queueFile(_ req: [String: Any]) -> Data {
        guard let p = req["path"] as? String, p.hasSuffix(".wav"), FileManager.default.fileExists(atPath: p) else { return fail("falta un .wav existente") }
        guard (try? WAVReader.read(URL(fileURLWithPath: p))) != nil else { return fail("el WAV no se lee (16 kHz mono 16 bits)") }
        app.e2e.queue(URL(fileURLWithPath: p)); return json(["ok": true])
    }

    private func setHotkey(_ req: [String: Any]) -> Data {
        guard let k = req["keyCode"] as? Int, let m = req["deviceMask"] as? Int, (0...127).contains(k), m > 0 else { return fail("keyCode/deviceMask no válidos") }
        app.tap.hotkey = HotkeySetting(keyCode: k, deviceMask: m); return json(["ok": true])
    }

    private func setGesture(_ req: [String: Any]) -> Data {
        if let v = req["holdMin"] as? Double, (0...2).contains(v) { app.driver.gesture.constants.holdMin = v }
        if let v = req["doubleTapWindow"] as? Double, (0...2).contains(v) { app.driver.gesture.constants.doubleTapWindow = v }
        return json(["ok": true])
    }

    private func setPaste(_ req: [String: Any]) -> Data {
        if let v = req["preMs"] as? Int, (0...2000).contains(v) { app.paster.constants.preDelayMs = v }
        if let v = req["restoreMs"] as? Int, (0...5000).contains(v) { app.paster.constants.restoreDelayMs = v }
        return json(["ok": true])
    }

    private func setEngineMode(_ req: [String: Any]) -> Data {
        guard let m = req["mode"] as? String, ["real", "off", "empty", "fixed"].contains(m) else { return fail("modo no válido") }
        app.e2e.engineMode = m
        if let t = req["text"] as? String, t.count < 2_000 { app.e2e.fixedText = t }       // F3a: la prueba de trozos pega ~700
        return json(["ok": true])
    }

    // MARK: eventos sintéticos con tiempos absolutos

    private func sequence(_ req: [String: Any]) -> Data {
        guard let steps = req["steps"] as? [[String: Any]], !steps.isEmpty, steps.count < 200 else { return fail("faltan steps") }
        let lead = UInt64(max(10, min(2000, req["leadMs"] as? Int ?? 60))) * 1_000_000
        let base = SyntheticInput.nowNs() + lead
        let sinceNs = SyntheticInput.nowNs()
        var held: [String: SyntheticKeys.Mod] = [:]
        var posted = 0
        // Audio de prueba (1.5): se prepara antes para que `play()` arranque a la hora indicada, junto al micrófono.
        var players: [Int: AVAudioPlayer] = [:]
        for (i, s) in steps.enumerated() {
            if let f = s["play"] as? String {
                guard f.hasSuffix(".wav"), let p = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: f)) else { return fail("no se puede reproducir \(f)") }
                p.prepareToPlay(); players[i] = p
            }
        }
        let ordered = steps.enumerated().sorted { ($0.element["t"] as? Double ?? 0) < ($1.element["t"] as? Double ?? 0) }
        for (idx, s) in ordered {
            guard let tms = s["t"] as? Double, tms >= 0, tms < 120_000 else { return fail("paso sin t válido") }
            let target = base + UInt64(tms * 1_000_000)
            wait(until: target)
            var agg: UInt64 = held.values.reduce(0) { $0 | $1.aggregate | $1.device }
            if let name = s["modifier"] as? String {
                guard let m = SyntheticKeys.mods[name] else { return fail("modificador desconocido: \(name)") }
                let down = (s["down"] as? Bool) ?? true
                if down { held[name] = m; agg = held.values.reduce(0) { $0 | $1.aggregate | $1.device } } else { held[name] = nil }
                if SyntheticInput.postModifier(keyCode: m.keyCode, down: down, rawFlags: agg, timestampNs: target) { posted += 1 }
                if !down { agg = held.values.reduce(0) { $0 | $1.aggregate | $1.device } }
            } else if s["play"] != nil, let p = players[idx] {
                p.play(); posted += 1
            } else if s["esc"] as? Bool == true {
                let route = SyntheticInput.KeyRoute(rawValue: s["via"] as? String ?? "") ?? .hid
                if SyntheticInput.postKey(keyCode: 53, flags: CGEventFlags(rawValue: agg), timestampNs: target, route: route) { posted += 1 }
            } else if let code = s["key"] as? Int, (0...127).contains(code) {
                var f = agg
                for n in (s["flags"] as? [String]) ?? [] { f |= SyntheticKeys.flagNames[n] ?? 0 }
                if SyntheticInput.postKey(keyCode: UInt16(code), flags: CGEventFlags(rawValue: f), timestampNs: target) { posted += 1 }
            } else { return fail("paso desconocido") }
        }
        if posted == 0 { return fail("no se pudo publicar ningún evento (falta el permiso de Accesibilidad)") }
        Thread.sleep(forTimeInterval: 0.08)
        let observed = app.tap.recentObserved().filter { $0.seenNs >= sinceNs }.map { o -> [String: Any] in
            ["kind": o.kind, "keyCode": o.keyCode, "flags": o.flags, "tsNs": o.timestampNs, "raw": o.rawTimestamp, "domain": o.domain, "seenNs": o.seenNs]
        }
        return json(["ok": true, "posted": posted, "baseNs": base, "observed": observed])
    }

    private func wait(until target: UInt64) {
        while true {
            let now = SyntheticInput.nowNs()
            if now >= target { return }
            let remain = target - now
            if remain > 3_000_000 { usleep(UInt32((remain - 2_000_000) / 1000)) }
        }
    }
}
#endif
