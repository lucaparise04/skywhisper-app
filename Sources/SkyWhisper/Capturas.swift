#if SW_E2E
import AppKit
import SwiftUI
import SkyWhisperCore
import SkyWhisperPlatform

/// `SkyWhisper capturar --datos DIR --salida FILE.png [--seccion library|home|dictionary|style|settings|logs] [--modo claro|oscuro]
///   [--inventar] [--abrir N] [--buscar TEXTO] [--fechas hoy|ayer|7|30] [--ancho 980 --alto 640] [--solo-detalle]
///   [--aprendidas] (Diccionario con palabras aprendidas inventadas) · [--editar] (la fila elegida, abierta para corregir) · [--corregida] (la fila elegida, ya corregida a mano) ·
///   [--pastilla TEXTO] (solo la píldora con «Aprendí TEXTO»)
///   [--idioma es|it|en|pseudo] [--claves FILE] · [--escala 2] (resolución del PNG; 2 para el OCR) · [--pildora escuchando|manos-libres|procesando|pegado|
///   portapapeles|sin-voz|campo-seguro|error|aprendi] (solo la píldora en ese estado) · [--motor preparando|reiniciando|cerrado|atascado|ayudante|modelo|reinicios|errores]
///   (estado del motor en la barra lateral) · [--aviso] (los dos avisos de datos) · [--faltan-permisos] · [--cinta N] (Inicio con «Descargando la limpieza N %») · [--salir] (el diálogo de salir) · [--pestana palabras|reemplazos|voz] (Diccionario sin barra lateral)`
/// Captura SIN pantalla (NSHostingView + cacheDisplay): no abre ventana, no toca el Dock ni la barra, no pide permisos y no usa teclas.
/// `--datos` es una carpeta de datos de PRUEBA; con `--inventar` se llena con dictados inventados (nunca datos del usuario).
enum Capturas {
    static func run(_ argv: [String]) -> Int32 {
        var opt: [String: String] = [:]
        var i = 0
        while i < argv.count {
            let a = argv[i]
            if a.hasPrefix("--") {
                let k = String(a.dropFirst(2))
                if i + 1 < argv.count, !argv[i + 1].hasPrefix("--") { opt[k] = argv[i + 1]; i += 2 } else { opt[k] = "1"; i += 1 }
            } else { i += 1 }
        }
        guard let dataDir = opt["datos"], let out = opt["salida"] else {
            FileHandle.standardError.write(Data("uso: capturar --datos DIR --salida FILE.png [--seccion X] [--modo claro|oscuro] [--inventar] [--abrir N] [--buscar T] [--fechas hoy|ayer|7|30]\n".utf8))
            return 64
        }
        // `--idioma es|it|en|pseudo` fija el idioma de la interfaz; `--claves FILE` guarda las claves de texto que se pintaron.
        if let l = opt["idioma"] { L10n.force(language: l) }
        // `--instruccion FILE` deja escritos los textos que NO se traducen y se ven en pantalla: la instrucción de limpieza de fábrica (queda en español: es lo que recibe el modelo) y los dictados inventados (datos). Así el instrumento no los cuenta como «sin traducir».
        if let f = opt["instruccion"] { try? ([StyleModel.factory] + InventedData.visibleTexts).joined(separator: "\n").write(toFile: f, atomically: true, encoding: .utf8) }
        let clavesFile = opt["claves"]; if clavesFile != nil { L10n.startRecording() }
        defer { if let f = clavesFile { try? L10n.stopRecording().joined(separator: "\n").write(toFile: f, atomically: true, encoding: .utf8) } }
        let paths = AppPaths(root: URL(fileURLWithPath: dataDir))
        try? paths.ensureDirectories()
        if opt["inventar"] != nil { InventedData.seed(paths: paths) }
        if let uso = opt["uso"], let h = try? HistoryStore(url: paths.history) { InventedData.seedUsage(uso, history: h) }     // `--uso normal|larga`: un día de uso (98 dictados) o una jornada larga (400)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let scale = Double(opt["escala"] ?? "") ?? 1
        if let notice = opt["pastilla"] { return pillShot(notice, state: nil, out: out, dark: opt["modo"] == "oscuro", scale: scale) }
        if let st = opt["pildora"] { return pillShot(nil, state: st, out: out, dark: opt["modo"] == "oscuro", scale: scale) }
        let history = try? HistoryStore(url: paths.history)
        let controller = SettingsController(url: paths.settings)
        if opt["aprendidas"] != nil { InventedData.seedLearned(controller) }
        let model = AppModel(paths: paths, history: history, settings: controller, learning: LearningService(settings: controller, lexicon: SpellLexicon()))
        model.engineStatus = .ready; model.tapRunning = true
        model.loginItem = InertLoginItem()            // la captura nunca registra nada de verdad
        model.permissions = Dictionary(uniqueKeysWithValues: PermissionKind.allCases.map { ($0, opt["faltan-permisos"] != nil && $0 == .accessibility ? PermissionStatus.denied : PermissionStatus.granted) })
        if let m = opt["motor"] { model.engineStatus = engineStatus(m) }
        // Estilo en los estados que el uso normal tarda en alcanzar (instrucción de la app anterior, propia, limpieza lenta, sin el modelo de limpieza).
        if let e = opt["estilo"] {
            switch e {
            case "whisper": try? controller.update { $0.importedCleanupPrompt = "Limpia el texto, quita las muletillas y pon la puntuación." }
            case "usuario": try? controller.update { $0.cleanupPrompt = "Escribe con un tono cercano y frases cortas." }
            case "lenta": model.cleanupSlow = true
            case "sin-modelo": model.cleanerReady = { false }; try? controller.update { $0.importedCleanupPrompt = "Limpia el texto." }
            default: break
            }
        }
        if let c = opt["cinta"].flatMap(Double.init) { model.cleanupDownload = c / 100 }      // la cinta «Descargando la limpieza N %» de Inicio
        if opt["aviso"] != nil {       // los dos avisos de datos, con los textos de verdad (catálogo del idioma elegido)
            model.noticeCenter.post(key: "history.pending", L("settings.history.pending", Lcount("settings.history.pendingWhat", 2), L("settings.history.why.diskFull"), "history.sqlite.pendiente.jsonl"))
            model.noticeCenter.post(key: "settings.recovered", L("settings.recovered.withCopy", "2026-12-15", L("settings.recovered.kept", "settings.json.ilegible")))
        }
        model.selection = AppSection(rawValue: opt["seccion"] ?? "library") ?? .library
        let lib = model.library
        if opt["menu"] != nil { return dumpMenu(model) }
        if opt["salir"] != nil { return quitDialogShot(out: out, dark: opt["modo"] == "oscuro", scale: scale) }
        if opt["traslocado"] != nil { return translocationNoticeShot(out: out, dark: opt["modo"] == "oscuro", scale: scale) }
        pump(0.1)
        lib.reload(); pump(0.6)
        if let t = opt["buscar"] { lib.setQuery(t); pump(0.6) }
        if let f = opt["fechas"] {
            lib.setRange(f == "hoy" ? .today : f == "ayer" ? .yesterday : f == "7" ? .last7 : .last30); pump(0.6)
        }
        if let kind = opt["fila"], let history { InventedData.seedExtra(kind, paths: paths, history: history); lib.reload(); pump(0.6); if let id = InventedData.extraId(kind) { lib.reveal(id: id); pump(0.6) } }
        if let n = opt["abrir"].flatMap(Int.init), n < lib.flatRows.count { lib.selectedId = lib.flatRows[n].id } else if lib.selectedId == nil { lib.selectFirst() }
        if opt["editar"] != nil { model.editRequestId = lib.selectedId }
        if opt["corregida"] != nil, let id = lib.selectedId, let r = lib.selected {
            try? history?.saveEdit(id: id, text: AppModel.finalText(r).replacingOccurrences(of: "propuesta", with: "Quintarola")); lib.reload(); pump(0.6)
        }
        let size = CGSize(width: Double(opt["ancho"] ?? "") ?? Theme.Metrics.windowSize.width, height: Double(opt["alto"] ?? "") ?? Theme.Metrics.windowSize.height)
        let dark = opt["modo"] == "oscuro"
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        var content: AnyView = opt["solo-detalle"] != nil ? AnyView(LibraryView(app: model)) : AnyView(MainWindowView(app: model))
        // `--ajustes-estado escuchando|rechazada|f5|aprobacion|sin-audio`: Ajustes en un estado que el uso normal tarda en alcanzar (sin barra lateral).
        if let st = opt["ajustes-estado"] {
            let item = InertLoginItem(status: st == "aprobacion" ? .requiresApproval : .notRegistered)
            let pm = PreferencesModel(settings: SettingsAccess(controller: model.settings), paths: paths, microphoneName: { "AirPods Pro" },
                                      loginItem: item, retention: model.retention)
            switch st {
            case "escuchando": pm.hotkeyPicker.startListening()
            case "rechazada": pm.hotkeyPicker.startListening(); pm.hotkeyPicker.receiveKeyDown(keyCode: 0, autorepeat: false)
            case "f5": pm.hotkeyPicker.startListening(); pm.hotkeyPicker.receiveKeyDown(keyCode: 96, autorepeat: false)
            case "cmd": pm.hotkeyPicker.restoreDefault()
            default: break
            }
            content = AnyView(PreferencesView(app: model, model: pm).background(Theme.windowBackground(dark)))
        }
        if let tab = opt["pestana"] {   // el Diccionario en su pestaña, sin barra lateral (como las capturas de W2)
            let dm = DictionaryModel(settings: SettingsAccess(controller: controller), issues: { controller.issues }, historyURL: paths.history,
                                     countTokens: { text in text.components(separatedBy: ", ").reduce(0) { $0 + Int((Double($1.count) / 3.4).rounded(.up)) + 1 } })
            dm.tab = tab == "reemplazos" ? .replacements : tab == "voz" ? .voice : .words
            content = AnyView(DictionaryView(app: model, model: dm).background(Theme.windowBackground(dark)))
        }
        let host = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.appearance = appearance; window.contentView = host; window.setContentSize(size)
        host.appearance = appearance; host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded(); pump(0.8); host.layoutSubtreeIfNeeded()
        guard writePNG(host, size: size, scale: scale, to: out) else { return 1 }
        print("captura \(out) \(Int(size.width))×\(Int(size.height)) \(dark ? "oscuro" : "claro") filas=\(lib.flatRows.count) de \(lib.matching)")
        return 0
    }

    /// El PNG de una vista a `scale`× (2 para que el OCR lea la letra pequeña).
    /// `opaque`: el fondo de la ventana (los avisos de macOS dibujan sobre transparente y el OCR lo lee como negro sobre negro: solo veía el botón).
    private static func writePNG(_ host: NSView, size: CGSize, scale: Double, to out: String, opaque: Bool = false) -> Bool {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return false }
        rep.size = size
        if opaque, let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ctx
            host.effectiveAppearance.performAsCurrentDrawingAppearance { NSColor.windowBackgroundColor.setFill(); NSRect(origin: .zero, size: size).fill() }
            NSGraphicsContext.restoreGraphicsState()
        }
        host.cacheDisplay(in: host.bounds, to: rep)
        return (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))) != nil
    }

    private static func engineStatus(_ name: String) -> EngineStatus {
        switch name {
        case "preparando": return .preparing
        case "reiniciando": return .restarting(.died)
        case "cerrado": return .down(.died)
        case "atascado": return .down(.stuck)
        case "ayudante": return .down(.missingHelper)
        case "modelo": return .down(.missingModel)
        case "reinicios": return .down(.tooManyRestarts)
        case "errores": return .down(.failing)
        case "alterado": return .down(.tampered)
        default: return .ready
        }
    }

    /// La píldora con el aviso «Aprendí …» o en el estado pedido, sobre un fondo de color de ventana (el vidrio de la píldora necesita algo detrás).
    private static func pillShot(_ notice: String?, state: String?, out: String, dark: Bool, scale: Double) -> Int32 {
        let model = PillModel(); model.notice = notice
        switch state {
        case "escuchando": model.state = .listening(handsFree: false)
        case "manos-libres": model.state = .listening(handsFree: true)
        case "procesando": model.state = .processing; model.notice = EngineStatus.restarting(.died).pillNote
        case "pegado": model.state = .pasted; model.words = 38; model.wpm = 142
        case "portapapeles": model.state = .clipboardChanged
        case "sin-voz": model.state = .noSpeech
        case "campo-seguro": model.state = .secureInput
        case "error": model.state = .error(EngineError.timeout(op: "x").userMessage)
        case "aprendi": model.notice = L("pill.more", "Quintarolo", 2)
        default: break
        }
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // La píldora real se ajusta a su contenido (`fittingSize`, como `PillController`): la captura también, con un margen alrededor.
        let natural = NSHostingView(rootView: PillView(model: model)).fittingSize
        let canvas = CGSize(width: max(360, natural.width + 40), height: max(90, natural.height + 40))
        let content = ZStack { Color(nsColor: dark ? .black : .white); PillView(model: model) }.frame(width: canvas.width, height: canvas.height)
        let host = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: canvas), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = appearance; window.contentView = host; host.appearance = appearance; host.frame = NSRect(origin: .zero, size: canvas)
        host.layoutSubtreeIfNeeded(); pump(0.5); host.layoutSubtreeIfNeeded()
        guard writePNG(host, size: canvas, scale: scale, to: out) else { return 1 }
        print("captura \(out) píldora \(state ?? "aprendí") \(dark ? "oscuro" : "claro")")
        return 0
    }

    /// El diálogo de «¿Salir de SkyWhisper?» (el mismo `NSAlert` que `applicationShouldTerminate`) dibujado sin mostrarlo: la ventana del alert, a un PNG.
    private static func quitDialogShot(out: String, dark: Bool, scale: Double) -> Int32 {
        let alert = NSAlert()
        alert.messageText = L("menu.quitDialog.title")
        alert.informativeText = L("menu.quitDialog.text")
        alert.addButton(withTitle: L("menu.quitDialog.keep")); alert.addButton(withTitle: L("menu.quitDialog.quit"))
        alert.layout()
        let window = alert.window
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        guard let host = window.contentView else { return 1 }
        host.layoutSubtreeIfNeeded(); pump(0.3)
        let size = host.bounds.size
        guard writePNG(host, size: size, scale: scale, to: out, opaque: true) else { return 1 }
        print("captura \(out) diálogo de salir \(Int(size.width))×\(Int(size.height))")
        return 0
    }

    /// El aviso de «mueve la app a Aplicaciones» (el mismo `NSAlert` que `showTranslocationNotice`, con los mismos textos) dibujado sin mostrarlo.
    private static func translocationNoticeShot(out: String, dark: Bool, scale: Double) -> Int32 {
        let alert = NSAlert()
        alert.messageText = WelcomeStrings.translocatedTitle
        alert.informativeText = WelcomeStrings.translocatedBody
        alert.addButton(withTitle: WelcomeStrings.close)
        alert.layout()
        let window = alert.window
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        guard let host = window.contentView else { return 1 }
        host.layoutSubtreeIfNeeded(); pump(0.3)
        let size = host.bounds.size
        guard writePNG(host, size: size, scale: scale, to: out, opaque: true) else { return 1 }
        print("captura \(out) aviso de traslocación \(Int(size.width))×\(Int(size.height))")
        return 0
    }

    /// Vuelca el NSMenu REAL del rayo (sin icono en la barra y sin abrirlo): título, atajo, activado y marca de cada entrada.
    private static func dumpMenu(_ model: AppModel) -> Int32 {
        let status = StatusController(app: model, microphoneRequired: false, showIcon: false)
        let menu = NSMenu(); status.fill(menu)
        func dump(_ m: NSMenu, _ indent: String) {
            for it in m.items {
                if it.isSeparatorItem { print("\(indent)—"); continue }
                let key = it.keyEquivalent.isEmpty ? "" : " ⌘\(it.keyEquivalent.uppercased())"
                print("\(indent)\(it.title)\(key)\(it.isEnabled ? "" : " [desactivado]")\(it.state == .on ? " ✓" : "")")
                if let sub = it.submenu { dump(sub, indent + "    ") }
            }
        }
        dump(menu, "")
        return 0
    }

    private static func pump(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
}

extension InventedData {
    /// Los dictados de HOY de un día de uso: `normal` = 98 dictados y 1.237 palabras en 7 min de voz; `larga` = 400, 37.110 palabras y 229 min. Se cuentan desde la medianoche
    /// local, así que no dependen de la hora a la que se corre. Texto de las muestras (datos, ya en `visibleTexts`).
    static func seedUsage(_ kind: String, history: HistoryStore) {
        let (n, words, ms) = kind == "larga" ? (400, 37_110, 229 * 60_000) : (98, 1_237, 7 * 60_000)
        let start = Calendar.current.startOfDay(for: Date())
        let text = "Voy saliendo, llego en diez minutos."
        for i in 0..<n {
            let row = RecordingRow(id: "uso-\(kind)-\(i)", createdAt: start.addingTimeInterval(60 + Double(i) * 3), durationMs: ms / n + (i < ms % n ? 1 : 0), modelName: "inventado",
                                   language: "es", rawResult: text, llmResult: text, wordCount: words / n + (i < words % n ? 1 : 0), source: "dictation",
                                   cleanupOutcome: "model", pasteOutcome: "pasted", timingsJson: "{\"releaseToText\":1450}")
            try? history.insert(row)
        }
    }
}

/// `--fila pendiente|silencio|campo|portapapeles|recuperada|nombres|mezclada|antigua|sin-voz` añade UNA fila inventada con ese estado y la deja elegida.
extension InventedData {
    static func extraId(_ kind: String) -> String? { ["pendiente", "silencio", "campo", "portapapeles", "recuperada", "nombres", "mezclada", "antigua"].contains(kind) ? "extra-\(kind)" : nil }

    static func seedExtra(_ kind: String, paths: AppPaths, history: HistoryStore) {
        guard let id = extraId(kind) else { return }
        // A una hora fija de hoy (14:00, después de las filas de `seed`): con «ahora − 30 s» el orden de la lista cambiaba según la hora a la que se corría la matriz.
        let fixed = Calendar.current.startOfDay(for: Date()).addingTimeInterval(14 * 3600)
        var row = RecordingRow(id: id, createdAt: fixed, durationMs: 9_000, modelName: "inventado", language: "es",
                               rawResult: "eh mándale a Marta el presupuesto de la clínica y o sea dile que lo reviso mañana",
                               llmResult: "Mándale a Marta el presupuesto de la clínica y dile que lo reviso mañana.", wordCount: 15, source: "dictation",
                               cleanupOutcome: "model", pasteOutcome: "pasted", timingsJson: "{\"releaseToText\":1450}")
        var withAudio = true
        switch kind {
        case "pendiente": row.rawResult = ""; row.result = ""; row.llmResult = nil; row.wordCount = 0; row.pasteOutcome = "failed"
        case "silencio": row.rawResult = ""; row.result = ""; row.llmResult = nil; row.wordCount = 0; row.pasteOutcome = "none"
        case "campo": row.pasteOutcome = "secure_input"
        case "portapapeles": row.pasteOutcome = "clipboard_too_large"
        case "recuperada": row.source = "recovered"; row.pasteOutcome = nil; row.timingsJson = nil; row.llmResult = nil
        case "nombres":
            row.correctionsJson = Corrections.encode([CorrectionItem(kind: .name, from: "Marca", to: "Marta"), CorrectionItem(kind: .rectification, from: "a las seis")])
        case "mezclada": row.language = "es+it"
        case "antigua": row.source = "migrated"; row.createdAt = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 10, minute: 5))!; row.pasteOutcome = nil; withAudio = false
        default: break
        }
        if withAudio, let w = try? WAVWriter(url: paths.recordings.appendingPathComponent(id).appendingPathComponent("output.wav")) {
            let samples = (0..<(6 * 16_000)).map { i -> Float in 0.5 * abs(sin(Float(i) / 16_000 * 1.7)) * sin(Float(i) * 0.09) }
            try? w.append(samples: samples); try? w.close(); row.audioPath = "recordings/\(id)/output.wav"
        }
        try? history.insert(row)
    }
}

/// Dictados INVENTADOS para las capturas (nada del usuario): hoy, ayer, días anteriores, uno con campo seguro, uno recuperado y uno sin audio.
enum InventedData {
    /// Palabras del Diccionario inventadas: unas del usuario y otras aprendidas de correcciones (con su reemplazo), para ver la marca y el filtro.
    static func seedLearned(_ controller: SettingsController) {
        let lex = SpellLexicon()
        let day = Date().addingTimeInterval(-3 * 86_400)
        try? controller.update { s in
            s.vocabulary = ["Quintarolo", "Trasmare", "Brisal", "Hetzner"]
            s.replacements = [Replacement(original: "tras mare", with: "Trasmare")]
            s.learn([Lesson(from: "Quiraflo", to: "Quiraflyo"), Lesson(from: "brisa montes", to: "BrisaMontes")], lexicon: lex, now: day)
            s.learn([Lesson(from: "Mazucato", to: "Mazzucato"), Lesson(from: "esca las", to: "Scalas")], lexicon: lex, now: Date())
        }
    }

    /// Los textos de los dictados inventados (datos, no interfaz): el instrumento no los cuenta como «sin traducir».
    static let visibleTexts: [String] = [
        "eh revisa la propuesta de la clínica y o sea quita la parte de soporte que eso va en otro contrato déjala en dos páginas como mucho",
        "Revisa la propuesta de la clínica y quita la parte de soporte, que eso va en otro contrato. Déjala en dos páginas como mucho.",
        "hola marta te confirmo la reunión del jueves a las diez y media llevo el informe", "Hola, Marta: te confirmo la reunión del jueves a las diez y media. Llevo el informe.",
        "mueve la validación del formulario al servidor y deja los mensajes de error en castellano", "voy saliendo llego en diez minutos", "Voy saliendo, llego en diez minutos.",
        "ciao paolo ti mando entro stasera la proposta aggiornata", "ideas para la charla del martes la primera que casi ninguna empresa mide lo que pierde cada mes por no contestar a tiempo",
        "corre las pruebas otra vez y si pasan guarda los cambios con un mensaje claro", "Corre las pruebas otra vez y, si pasan, guarda los cambios con un mensaje claro.",
        "hazme una tabla con las tres opciones qué cuesta cada una al mes y cuál recomiendas", "quedamos el jueves a las cuatro y te llevo el contrato",
        "recuérdame cambiar la contraseña del correo antes de que acabe la semana",
        "contraseña de prueba que no se pegó porque el cursor estaba en un campo seguro", "este audio se grabó pero no llegó a escribirse",
        "eh mándale a Marta el presupuesto de la clínica y o sea dile que lo reviso mañana", "Mándale a Marta el presupuesto de la clínica y dile que lo reviso mañana.",
        "Marca", "Marta", "a las seis", "Quintarola",
    ]

    static func seed(paths: AppPaths) {
        guard let h = try? HistoryStore(url: paths.history), (try? h.count()) == 0 else { return }
        let now = Date()
        let cal = Calendar.current
        let stamp = DateFormatter(); stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.timeZone = TimeZone(identifier: "UTC"); stamp.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        func at(_ daysAgo: Int, _ hour: Int, _ minute: Int) -> Date {
            let day = cal.startOfDay(for: cal.date(byAdding: .day, value: -daysAgo, to: now)!)
            return day.addingTimeInterval(Double(hour * 3600 + minute * 60 + 17))
        }
        let samples: [(raw: String, clean: String?)] = [
            ("eh revisa la propuesta de la clínica y o sea quita la parte de soporte que eso va en otro contrato déjala en dos páginas como mucho",
             "Revisa la propuesta de la clínica y quita la parte de soporte, que eso va en otro contrato. Déjala en dos páginas como mucho."),
            ("hola marta te confirmo la reunión del jueves a las diez y media llevo el informe", "Hola, Marta: te confirmo la reunión del jueves a las diez y media. Llevo el informe."),
            ("mueve la validación del formulario al servidor y deja los mensajes de error en castellano", nil),
            ("voy saliendo llego en diez minutos", "Voy saliendo, llego en diez minutos."),
            ("ciao paolo ti mando entro stasera la proposta aggiornata", nil),
            ("ideas para la charla del martes la primera que casi ninguna empresa mide lo que pierde cada mes por no contestar a tiempo", nil),
            ("corre las pruebas otra vez y si pasan guarda los cambios con un mensaje claro", "Corre las pruebas otra vez y, si pasan, guarda los cambios con un mensaje claro."),
            ("hazme una tabla con las tres opciones qué cuesta cada una al mes y cuál recomiendas", nil),
            ("quedamos el jueves a las cuatro y te llevo el contrato", nil),
            ("recuérdame cambiar la contraseña del correo antes de que acabe la semana", nil),
        ]
        var rows: [RawRecording] = []
        var n = 0
        func add(_ d: Date, _ s: (raw: String, clean: String?), source: String = "dictation", paste: String? = "pasted", withAudio: Bool = true, lang: String? = "es") {
            n += 1
            let id = "inventado-\(String(format: "%03d", n))"
            let words = (s.clean ?? s.raw).split(whereSeparator: { $0.isWhitespace }).count
            var audio: String?
            if withAudio, let w = try? WAVWriter(url: paths.recordings.appendingPathComponent(id).appendingPathComponent("output.wav")) {
                let secs = 4 + (n % 5) * 2
                let samples = (0..<(secs * 16_000)).map { i -> Float in
                    let t = Float(i) / 16_000
                    return 0.5 * abs(sin(t * 1.7 + Float(n))) * sin(Float(i) * 0.09) * (sin(t * 5.3) > -0.4 ? 1 : 0.08)
                }
                try? w.append(samples: samples); try? w.close()
                audio = "recordings/\(id)/output.wav"
            }
            rows.append(RawRecording(id: id, createdAt: stamp.string(from: d), durationMs: 4_000 + (n % 5) * 2_000, route: "local", modelName: "m",
                                     language: lang, rawResult: s.raw, result: s.clean ?? s.raw, llmResult: s.clean, wordCount: words, audioPath: audio, source: source,
                                     cleanupOutcome: s.clean == nil ? "off" : "model", pasteOutcome: paste,
                                     timingsJson: source == "dictation" ? "{\"releaseToText\":1450}" : nil))
        }
        for (i, s) in samples.enumerated() { add(at(0, 13, 41 - i * 7), s) }
        for (i, s) in samples.enumerated() { add(at(1, 17, 50 - i * 5), s) }
        for d in 2..<60 { for (i, s) in samples.prefix(3).enumerated() { add(at(d, 10 + i * 2, 12 + (d % 5) * 7), s, source: "migrated", paste: nil, withAudio: d % 4 == 0, lang: nil) } }
        add(at(0, 9, 4), ("contraseña de prueba que no se pegó porque el cursor estaba en un campo seguro", nil), paste: "secure_input")
        add(at(3, 18, 22), ("este audio se grabó pero no llegó a escribirse", nil), source: "recovered", paste: nil)
        _ = try? h.insertMigrated(rows)
    }
}
#endif
