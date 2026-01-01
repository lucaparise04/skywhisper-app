import Foundation

/// Lo que ve la interfaz (píldora y menú). Se notifica desde hilos cualquiera: quien observa salta al hilo principal.
public enum DictationState: Equatable, Sendable {
    case idle
    case listening(handsFree: Bool)
    case processing
    case pasted
    case noSpeech
    case secureInput
    case clipboardChanged
    case error(String)
}

public protocol DictationObserver: AnyObject {
    func dictation(_ state: DictationState)
    /// Nivel (RMS 0…1) de cada trozo de audio, para la onda de la píldora.
    func dictationLevel(_ rms: Float)
    /// Una nota que la píldora enseña junto al estado (queda un minuto, reiniciando el motor…); `nil` la quita.
    func dictationNotice(_ text: String?)
}

public extension DictationObserver {
    func dictationLevel(_ rms: Float) {}
    func dictationNotice(_ text: String?) {}
}

/// Un dictado terminado de procesar (para pruebas y para el canal de pruebas).
public struct DictationResult: Equatable, Sendable {
    public var id: String
    public var text: String
    public var outcome: PasteOutcome
    public var micStartMs: Int?
    public var releaseToTextMs: Int?
    /// Palabras por minuto del dictado (`nil` si no hay cifra fiable: muy corto o sin voz).
    public var wordsPerMinute: Int? = nil
}

/// Orquesta un dictado: captura (audio → WAV en disco), cola FIFO (máx. 3), transcripción, pegado e historial.
/// Recibe órdenes de `KeyGesture` (a través de `HotkeyDriver`) o del canal de pruebas. El audio se guarda ANTES de transcribir.
public final class DictationController: @unchecked Sendable {
    public struct Config: Sendable {
        public var queueMax = 3
        /// `false` (solo para el control negativo de la cola): una sola plaza; si hay un dictado en proceso, el nuevo se pierde.
        public var queueEnabled = true
        /// La limpieza (fase 4) solo corre si hay un `Cleaner` y esto está activo; el plazo sale de `CleanupBudget` con estos ajustes.
        /// Saltarse el modelo cuando el texto no trae muletillas ni repeticiones (velocidad, 16-dic).
        public var cleanupOnlyIfNeeded = false
        public var cleanupEnabled = false
        public var cleanup = CleanupSetting()
        /// Diccionario del usuario: sustituciones exactas (antes de la limpieza) y sesgo de vocabulario ya recortado al tope del motor.
        public var replacements: [Replacement] = []
        public var bias: String? = nil
        /// Nombres bien escritos: `nil` = apagado. Va después de las sustituciones y antes de la limpieza.
        public var names: NameCorrector? = nil
        /// La segunda escucha: si lo transcrito lleva un trozo que suena a un nombre conocido, el motor vuelve a escuchar el audio con ese nombre
        /// como pista. `nil` = apagada. Va con «Escribir bien los nombres»: sin `names` no corre.
        public var secondListen: SecondListener? = nil
        /// Quedarse con lo último cuando el usuario se rectifica: reglas en código, antes de la limpieza.
        public var selfCorrect = false
        /// `dictation` para la app de uso normal; `bench` para las pruebas (sus filas no se mezclan con las reales).
        public var recordingSource = "dictation"
        public var modelName = "mlx-whisper-large-v3-turbo"
        /// Plazo base del motor: a esto se le suma `timeoutPerAudioSecond` por cada segundo de audio.
        public var requestTimeout: TimeInterval = 30
        /// Segundos de plazo por segundo de audio. Medido en el Air: 5 min tardan 28–37 s (≈ 1/10 del audio) y un audio con la
        /// temperatura de Whisper disparada llegó a 240 s en 10 min; 1/3 deja 230 s para 10 min sin esperar una eternidad a un motor colgado.
        public var timeoutPerAudioSecond: Double = 1.0 / 3
        /// Intentos con el motor por dictado: el primero y un reintento automático tras relanzarlo.
        public var maxAttempts = 2
        /// Duración máxima de una grabación (también en manos libres) y cuánto antes se avisa. `0` = sin tope (solo pruebas).
        public var maxDurationSec: Double = 600
        public var warnBeforeEndSec: Double = 60
        public var language: String? = nil
        public var keepAudio = true
        /// Atajos de voz: «mi firma» → su texto. Se aplican al final, sobre el texto ya limpio.
        public var voiceShortcuts: [VoiceShortcut] = []
        /// «Modo privado: no guardar». Ni fila ni audio: el audio existe solo mientras se transcribe y se borra al acabar (también si falla).
        public var noSave = false
        /// «Leer el contexto de la app». Apagado, no se mira qué app está delante y todos los dictados usan la instrucción general.
        public var readContext = true
        /// Instrucción de limpieza por categoría de app. Falta o en blanco = la general (lo de hoy).
        public var categoryInstructions: [StyleCategory: String] = [:]
        /// Cómo acaba el texto de cada categoría (el punto final). Falta = lo que dé la limpieza, como hoy.
        public var categoryEndings: [StyleCategory: StyleEnding] = [:]
        /// Con los sonidos encendidos: lo que dura el sonido de inicio. El micrófono se abre **después**, para que no se cuele en la grabación.
        public var startCueMs = 0
        /// Transcribir mientras se habla. Solo con un motor que sepa de tramos (`RangeTranscriber`); si algo falla, se transcribe el archivo entero.
        public var streaming = StreamingConfig()
        public init() {}

        /// El plazo para una petición de transcribir un audio de `ms` milisegundos.
        public func timeout(forAudioMs ms: Int) -> TimeInterval { requestTimeout + Double(max(0, ms)) / 1000 * timeoutPerAudioSecond }
    }

    private struct Capture {
        var id: String
        var dir: URL
        var wav: URL
        var writer: WAVWriter
        var source: AudioSource
        var startedAt: Date
        var keyDownAt: TimeInterval
        var firstChunkAt: TimeInterval?
        var category: StyleCategory?
        var done = DispatchSemaphore(value: 0)
        var writeError: Error?
        /// Muestras recibidas (para el tope de duración) y los límites con los que arrancó esta captura.
        var samples = 0
        var maxSec: Double = 0
        var warnBeforeSec: Double = 0
        var warned = false
        var limitHit = false
        /// El troceador mira el audio según llega y manda al motor los trozos ya cerrados.
        var chunker: LiveChunker?
        var stream: StreamingTranscriber?
    }

    private struct Job {
        var id: String
        var wav: URL
        var startedAt: Date
        var durationMs: Int
        var releaseAt: TimeInterval
        var micStartMs: Int?
        var category: StyleCategory?
        /// El disco se llenó mientras se grababa: falta el final del audio.
        var truncatedByDisk = false
        /// Lo ya transcrito por trozos y lo que falta (la cola); `nil` = un solo audio entero, como siempre.
        var stream: StreamingTranscriber?
        var tail: ChunkSpan?
        var energy: SpeechSignals?
    }

    let paths: AppPaths
    let history: HistoryStore?
    let transcriber: Transcriber
    private let sink: TextSink
    private let cleaner: Cleaner?
    private let makeSource: () throws -> AudioSource
    private let clock: Clock
    let log: Log?
    var config: Config
    public weak var observer: DictationObserver?
    /// La app que tiene el foco (identificador de paquete) y la tabla que la reconoce; solo se consultan con `readContext`.
    public var frontBundleID: (() -> String?)?
    public var appContext = AppContext.factory
    /// La captura terminó sola (tope de duración): quien lleva el gesto de la tecla debe darlo por terminado.
    public var onCaptureEnded: (() -> Void)?
    /// La limpieza con el modelo no llega a tiempo y se dejó de esperarla (para decirlo en Estilo).
    public let cleanupBreaker: CleanupBreaker
    /// Se llama (en el hilo del trabajador) al terminar cada dictado que llegó a procesarse.
    public var onResult: ((DictationResult) -> Void)?
    /// Se llama al final de cada dictado que quedó en un campo (pegado), con el texto pegado: el observador de correcciones empieza
    /// a mirar. Tiene que ser barato: corre en el hilo del trabajador, después de medir el tiempo hasta el texto.
    public var onPasted: ((String) -> Void)?

    let lock = NSLock()
    private var capture: Capture?
    private var captureBox: CaptureBox?
    private var inFlight = 0
    private let workQueue = DispatchQueue(label: "skywhisper.dictation.work")
    let group = DispatchGroup()
    private var handsFree = false

    /// Contadores observables (pruebas 1.2: «0 llamadas al motor, 0 pegados, 0 filas»).
    public private(set) var engineCalls = 0
    public private(set) var discards = 0
    public private(set) var droppedForQueue = 0
    /// Llamadas al motor contando los reintentos (`engineCalls` cuenta dictados).
    public private(set) var engineAttempts = 0
    /// Trozos del último dictado transcrito mientras se hablaba (0 si fue el archivo entero). Para el banco de transcripción por trozos.
    public private(set) var lastChunks = 0

    private final class CaptureBox { var capture: Capture; init(_ c: Capture) { capture = c } }

    public init(paths: AppPaths, history: HistoryStore?, transcriber: Transcriber, sink: TextSink,
                makeSource: @escaping () throws -> AudioSource, clock: Clock = SystemClock(), log: Log? = nil,
                config: Config = Config(), cleaner: Cleaner? = nil) {
        self.paths = paths; self.history = history; self.transcriber = transcriber; self.sink = sink; self.cleaner = cleaner
        self.makeSource = makeSource; self.clock = clock; self.log = log; self.config = config
        self.cleanupBreaker = CleanupBreaker(clock: clock)
    }

    public func updateConfig(_ f: (inout Config) -> Void) { lock.lock(); f(&config); lock.unlock() }
    public var isCapturing: Bool { lock.lock(); defer { lock.unlock() }; return captureBox != nil }

    private func notify(_ s: DictationState) { observer?.dictation(s) }

    // MARK: órdenes de la tecla

    /// `at` = marca de tiempo del evento que originó la orden (para `micStartMs` y `releaseToText`).
    public func perform(_ command: KeyCommand, at: TimeInterval) {
        switch command {
        case .startCapture: startCapture(keyDownAt: at)
        case .stopAndTranscribe: stopAndTranscribe(releaseAt: at)
        case .lock: handsFree = true; notify(.listening(handsFree: true))
        case .discard(let reason): endCapture(delete: true, why: reason.rawValue)
        case .cancel: endCapture(delete: true, why: "cancel")
        }
    }

    /// Archivo vacío junto al audio de un dictado hecho en modo privado (sin contenido: solo dice «no guardar»).
    static let privateMarker = ".privado"

    private func startCapture(keyDownAt: TimeInterval) {
        lock.lock(); let busy = captureBox != nil; let cfg = config; lock.unlock()
        if busy { return }
        handsFree = false
        var ms = Int(Date().timeIntervalSince1970 * 1000)
        var dir = paths.recordings.appendingPathComponent(String(ms), isDirectory: true)
        while FileManager.default.fileExists(atPath: dir.path) {     // dos dictados en el mismo ms: id único
            ms += 1; dir = paths.recordings.appendingPathComponent(String(ms), isDirectory: true)
        }
        let id = String(ms)
        let wav = dir.appendingPathComponent("output.wav")
        let writer: WAVWriter
        do { writer = try WAVWriter(url: wav) } catch {
            // Sin sitio donde escribir el audio el fallo es del DISCO; el mensaje no puede culpar al micrófono.
            try? FileManager.default.removeItem(at: dir)         // el WAV ya se había creado: sin sitio no queda ninguna carpeta huérfana
            log?.error("capture_start_failed", ["error": .code("disk")])
            notify(.error(L("dictation.err.disk")))
            return
        }
        if cfg.noSave { FileManager.default.createFile(atPath: dir.appendingPathComponent(Self.privateMarker).path, contents: Data(), attributes: [.posixPermissions: 0o600]) }   // si la app muere a media transcripción, la recuperación sabe que era privado
        do {
            let source = try makeSource()
            var cap = Capture(id: id, dir: dir, wav: wav, writer: writer, source: source, startedAt: Date(), keyDownAt: keyDownAt)
            // La categoría se toma al EMPEZAR a dictar (la app donde el usuario habla), no al pegar: si cambia de ventana mientras se transcribe, el estilo es el de donde dictó.
            if cfg.readContext, !(cfg.categoryInstructions.isEmpty && cfg.categoryEndings.isEmpty) { cap.category = appContext.profile(forBundleID: frontBundleID?()).category }
            cap.maxSec = cfg.maxDurationSec; cap.warnBeforeSec = cfg.warnBeforeEndSec
            if cfg.streaming.enabled, let ranged = transcriber as? RangeTranscriber {
                cap.chunker = LiveChunker(config: cfg.streaming)
                cap.stream = StreamingTranscriber(engine: ranged, wav: wav, language: cfg.language, bias: cfg.bias, config: cfg.streaming,
                                                  timeoutFor: { cfg.timeout(forAudioMs: $0) }, log: log)
            }
            let box = CaptureBox(cap)
            lock.lock(); captureBox = box; lock.unlock()
            notify(.listening(handsFree: false))      // la píldora sale YA: abrir el micrófono tarda de 50 ms a más de 1 s (Bluetooth, primer uso)
            lock.lock(); let cueMs = config.startCueMs; lock.unlock()
            if cueMs > 0 { Thread.sleep(forTimeInterval: Double(cueMs) / 1000) }
            try source.start()
            let t = Thread { [weak self] in self?.pump(box) }
            t.name = "skywhisper.capture"; t.qualityOfService = .userInteractive; t.start()
        } catch {
            lock.lock(); captureBox = nil; lock.unlock()
            try? FileManager.default.removeItem(at: dir)         // el WAV ya se había creado: sin micrófono no queda ninguna carpeta huérfana
            log?.error("capture_start_failed", ["error": .code(String(describing: type(of: error)))])
            notify(.error((error as? UserFacingError)?.userMessage ?? L("dictation.err.mic")))
        }
    }

    /// Hilo de captura: lee del origen y escribe al WAV mientras se graba.
    private func pump(_ box: CaptureBox) {
        let source = box.capture.source
        while let chunk = source.nextChunk() {
            if box.capture.firstChunkAt == nil { box.capture.firstChunkAt = clock.now }
            // Tras el primer fallo de escritura (disco lleno) no se insiste: un trozo a medias dejaría el audio desalineado.
            if box.capture.writeError == nil {
                do { try box.capture.writer.append(samples: chunk) }
                catch { box.capture.writeError = error; box.capture.stream?.abandon(); log?.error("capture_write_failed", [:]) }
            }
            // Lo grabado ya está en el archivo; los trozos cerrados se mandan al motor mientras el usuario sigue hablando.
            if box.capture.writeError == nil, let chunker = box.capture.chunker, let stream = box.capture.stream {
                for span in chunker.feed(chunk) { stream.submit(span) }
            }
            box.capture.samples += chunk.count
            checkLimits(box)
            if !chunk.isEmpty {
                var sum: Float = 0
                for x in chunk { sum += x * x }
                observer?.dictationLevel(min(1, (sum / Float(chunk.count)).squareRoot() * 4))
            }
        }
        box.capture.done.signal()
    }

    /// Tope de duración (10 min): un minuto antes avisa, y al llegar transcribe y pega lo grabado (también en manos libres).
    private func checkLimits(_ box: CaptureBox) {
        let c = box.capture
        guard c.maxSec > 0 else { return }
        let secs = Double(c.samples) / 16_000
        if !c.warned, c.warnBeforeSec > 0, secs >= c.maxSec - c.warnBeforeSec, secs < c.maxSec {
            box.capture.warned = true
            observer?.dictationNotice(DurationLimit.warning(remainingSec: c.warnBeforeSec))
        }
        if !c.limitHit, secs >= c.maxSec {
            box.capture.limitHit = true
            observer?.dictationNotice(DurationLimit.reached(maxSec: c.maxSec))
            // No se para desde el hilo de captura: `finishCapture` espera a que este hilo acabe.
            DispatchQueue.global(qos: .userInitiated).async { [weak self, weak box] in self?.autoStop(box) }
        }
    }

    private func autoStop(_ box: CaptureBox?) {
        guard let box else { return }
        lock.lock(); let current = captureBox === box; lock.unlock()
        guard current else { return }
        log?.info("capture_limit_reached", [:])
        if stopAndTranscribe(releaseAt: clock.now) { onCaptureEnded?() }
    }

    /// Para la captura, espera a que el hilo vacíe el origen y cierra el WAV.
    private func finishCapture() -> Capture? {
        lock.lock(); let box = captureBox; captureBox = nil; lock.unlock()
        guard let box else { return nil }
        box.capture.source.stop()
        box.capture.done.wait()
        try? box.capture.writer.close()
        return box.capture
    }

    private func endCapture(delete: Bool, why: String) {
        guard let cap = finishCapture() else { return }
        cap.stream?.cancel()
        discards += 1
        if delete { try? FileManager.default.removeItem(at: cap.dir) }
        handsFree = false
        log?.info("capture_discarded", ["why": .code(why)])
        notify(.idle)
    }

    @discardableResult
    private func stopAndTranscribe(releaseAt: TimeInterval) -> Bool {
        guard let cap = finishCapture() else { return false }
        handsFree = false
        let bytes = (try? FileManager.default.attributesOfItem(atPath: cap.wav.path)[.size] as? Int) ?? 44
        let durationMs = max(0, (bytes - 44) / 32)               // 16 kHz · 16 bits · mono = 32 bytes por ms
        let micStart = cap.firstChunkAt.map { max(0, Int(((($0 - cap.keyDownAt) * 1000)).rounded())) }
        var job = Job(id: cap.id, wav: cap.wav, startedAt: cap.startedAt, durationMs: durationMs, releaseAt: releaseAt, micStartMs: micStart,
                      category: cap.category, truncatedByDisk: cap.writeError != nil)
        if cap.writeError == nil, let stream = cap.stream, let chunker = cap.chunker {
            job.stream = stream; job.tail = chunker.finish(); job.energy = chunker.energy
        } else { cap.stream?.cancel() }
        lock.lock()
        let cfg = config
        if inFlight >= (cfg.queueEnabled ? cfg.queueMax : 1) {
            lock.unlock()
            droppedForQueue += 1
            log?.error("queue_full", [:])
            // El audio ya está en disco; ahora tiene también su fila («Sin transcribir» → «Reintentar» en la Biblioteca).
            job.stream?.cancel()
            record(job, raw: "", language: nil, engineMs: 0, outcome: .failed, pasteMs: nil, cfg: cfg)
            notify(.error(L(cfg.queueEnabled ? "dictation.err.queueFull" : "dictation.err.busy")))
            return true
        }
        inFlight += 1
        lock.unlock()
        notify(.processing)
        group.enter()
        workQueue.async { [weak self] in
            self?.process(job, cfg)
            self?.group.leave()
        }
        return true
    }

    // MARK: trabajador

    /// Un dictado sin texto se guarda para reintentar solo si alguien habló: ≥ 0,6 s de voz en ≥ 3 s de audio. Los silencios del banco dan ≤ 0,2 s.
    static let spokeMinVoicedS = 0.6, spokeMinMs = 3_000

    private func process(_ job: Job, _ cfg: Config) {
        defer { lock.lock(); inFlight -= 1; lock.unlock() }
        let t0 = clock.now
        var raw = ""
        var language: String?
        var engineMs = 0
        var streamChunks: Int?
        var voicedS = 0.0
        lock.lock(); engineCalls += 1; lock.unlock()
        do {
            // Si se fue transcribiendo mientras se hablaba, solo faltaba la cola; si algo falló, el archivo entero, como siempre.
            let streamed = job.stream.flatMap { $0.finish(tail: job.tail, energy: job.energy ?? SpeechSignals(durationS: 0, voicedS: 0, voicedFrac: 0, voicedRunS: 0)) }
            if job.stream != nil, streamed == nil { log?.info("stream_fallback", [:]) }
            streamChunks = streamed?.chunks
            lock.lock(); lastChunks = streamed?.chunks ?? 0; lock.unlock()
            let r = try streamed?.result ?? transcribeWithRetry(wav: job.wav, durationMs: job.durationMs, cfg: cfg)
            raw = SpeechGate.filtered(r).text; language = r.language; engineMs = r.engineMs; voicedS = r.signals?.voicedS ?? 0
        } catch {
            log?.error("engine_failed", ["error": .code(String(describing: error).prefix(40).description)])
            // La fila queda con su marca («Sin transcribir») y el audio, para «Reintentar» desde la Biblioteca.
            record(job, raw: "", language: nil, engineMs: 0, outcome: .failed, pasteMs: nil, cfg: cfg)
            onResult?(DictationResult(id: job.id, text: "", outcome: .failed, micStartMs: job.micStartMs, releaseToTextMs: nil))
            notify(.error(TranscriptionFailure.message(for: error)))
            return
        }
        // Sustituciones, nombres, segunda escucha del mismo audio y rectificaciones: sobre lo transcrito. `raw` queda como lo dijo el motor.
        let refined = refine(raw: raw, cfg: cfg, wav: job.wav, language: language)
        var text = refined.text
        var fixes = refined.fixes
        guard !text.isEmpty else {
            // Dictado vacío o «sin voz»: resultado normal. No se pega. Un silencio no deja nada: si quedara el audio suelto, al reabrir la app saldría
            // como «sin transcribir». Si hubo voz de verdad y aun así no salió texto, la fila queda con su audio y «Reintentar»: lo dicho no se pierde.
            if voicedS >= Self.spokeMinVoicedS, job.durationMs >= Self.spokeMinMs {
                record(job, raw: "", language: language, engineMs: engineMs, outcome: .failed, pasteMs: nil, cfg: cfg)
            } else { try? FileManager.default.removeItem(at: job.wav.deletingLastPathComponent()) }
            onResult?(DictationResult(id: job.id, text: "", outcome: .none, micStartMs: job.micStartMs, releaseToTextMs: nil))
            notify(.noSpeech)
            return
        }
        // Limpieza (fase 4, enganche de docs/FASE4-limpieza.md): entre transcribir y pegar, con plazo. Nunca lanza: si no hay
        // limpiador o está apagada, se pega la transcripción tal cual (`cleanupOutcome = "off"`).
        var cleaned = Cleaned(text: text, outcome: "off", llm: nil, ms: nil)
        // Una categoría con instrucción propia pide la limpieza aunque no haya muletillas (puede pedir un tono o un formato); las demás,
        // como siempre: solo si hace falta.
        let custom = StyleInstructions.custom(for: job.category, in: cfg.categoryInstructions)
        if let cleaner, cfg.cleanupEnabled, custom != nil || !cfg.cleanupOnlyIfNeeded || CleanupNeed.isNeeded(text) {
            let spent = Int(((clock.now - job.releaseAt) * 1000).rounded())
            let budget = CleanupBudget.ms(maxMs: cfg.cleanup.maxMs, ceilingMs: cfg.cleanup.ceilingMs, spentMs: spent,
                                          pasteReserveMs: cfg.cleanup.pasteReserveMs)
            // Con varias limpiezas seguidas sin llegar a tiempo, no se espera (budget 0 = versión por reglas, al instante).
            let waits = cleanupBreaker.decide() != .skip
            let out: CleanupResult
            if let custom, let styled = cleaner as? InstructionCleaner {
                out = styled.clean(text, language: language, budgetMs: waits ? budget : 0, style: custom)
            } else { out = cleaner.clean(text, language: language, budgetMs: waits ? budget : 0) }
            cleanupBreaker.record(out)
            let pasteable = out.text.trimmingCharacters(in: .whitespacesAndNewlines)
            cleaned = Cleaned(text: pasteable.isEmpty ? text : out.text, outcome: pasteable.isEmpty ? "raw" : out.outcome.rawValue,
                              llm: out.outcome == .model ? out.text : nil, ms: out.cleanMs)
        }
        // La limpieza no puede estropear un nombre ya arreglado: si el modelo lo cambió, el nombre final es el que vale.
        if let names = cfg.names, fixes.contains(where: { $0.kind == .name && !cleaned.text.contains($0.to) }) {
            let r = names.apply(cleaned.text); cleaned.text = r.text
            if cleaned.llm != nil { cleaned.llm = r.text }          // la Biblioteca enseña `llmResult` cuando existe
            fixes += r.fixes.map { CorrectionItem(kind: .name, from: $0.from, to: $0.to) }
        }
        // Los atajos de voz van los últimos para que ni la limpieza ni los nombres toquen lo que sale de uno.
        let expanded = VoiceShortcutApplier.apply(cleaned.text, shortcuts: cfg.voiceShortcuts)
        if !expanded.used.isEmpty { cleaned.text = expanded.text; if cleaned.llm != nil { cleaned.llm = expanded.text } }
        if let category = job.category, let ending = cfg.categoryEndings[category] {          // el final de la categoría, en código (instantáneo)
            cleaned.text = ending.apply(cleaned.text)
            if let llm = cleaned.llm { cleaned.llm = ending.apply(llm) }
        }
        let finalFixes = fixes.filter { $0.kind == .rectification || cleaned.text.contains($0.to) }
        let tp = clock.now
        let outcome = sink.insert(cleaned.text)
        let pasteMs = Int(((clock.now - tp) * 1000).rounded())
        let release = Int(((clock.now - job.releaseAt) * 1000).rounded())
        let pasted = outcome == .pasted || outcome == .clipboardChanged
        let wpm = pasted ? WordsPerMinute.compute(text: cleaned.text, wav: job.wav) : nil       // sobre el WAV, ya pegado; antes de que se borre
        record(job, raw: raw, cleaned: cleaned, language: language, engineMs: engineMs, outcome: outcome, pasteMs: pasteMs, cfg: cfg,
               releaseToTextMs: release, totalMs: Int(((clock.now - t0) * 1000).rounded()), corrections: finalFixes,
               chunks: streamChunks)
        if !cfg.keepAudio { try? FileManager.default.removeItem(at: job.wav.deletingLastPathComponent()) }      // «Nunca» guardar audio
        onResult?(DictationResult(id: job.id, text: cleaned.text, outcome: outcome, micStartMs: job.micStartMs, releaseToTextMs: release, wordsPerMinute: wpm))
        switch outcome {
        case .pasted: notify(job.truncatedByDisk ? .error(DiskFull.truncatedMessage) : .pasted)
        case .secureInput: notify(.secureInput)
        case .clipboardChanged: notify(job.truncatedByDisk ? .error(DiskFull.truncatedMessage) : .clipboardChanged)
        case .clipboardTooLarge: notify(.error(L("dictation.err.clipboard")))
        case .failed, .none: notify(.error(L("dictation.err.paste")))
        }
        if outcome == .pasted || outcome == .clipboardChanged { onPasted?(cleaned.text) }
    }

    /// Sustituciones del diccionario (antes de la limpieza, orden habitual), nombres bien escritos, la segunda escucha del mismo audio
    /// Si queda un nombre dudoso (solo con `wav`) y rectificaciones. La usan el dictado y «Reintentar».
    func refine(raw: String, cfg: Config, wav: URL? = nil, language: String? = nil) -> (text: String, fixes: [CorrectionItem]) {
        var text = ReplacementApplier.apply(raw.trimmingCharacters(in: .whitespacesAndNewlines), replacements: cfg.replacements)
        var fixes: [CorrectionItem] = []
        if let names = cfg.names, !text.isEmpty {
            let r = names.apply(text); text = r.text
            fixes += r.fixes.map { CorrectionItem(kind: .name, from: $0.from, to: $0.to) }
        }
        if let sl = cfg.secondListen, cfg.names != nil, let wav, !text.isEmpty {
            let r = secondListen(sl, text: text, wav: wav, language: language, cfg)
            text = r.text
            fixes += r.fixes.map { CorrectionItem(kind: .name, from: $0.from, to: $0.to) }
        }
        if cfg.selfCorrect, !text.isEmpty {
            let r = SelfCorrector.apply(text); text = r.text
            fixes += r.removed.map { CorrectionItem(kind: .rectification, from: $0) }
        }
        return (text, fixes)
    }

    /// El plazo crece con el audio y, si el motor falla de forma que un relanzamiento arregla (plazo, muerte), se reintenta una vez.
    func transcribeWithRetry(wav: URL, durationMs: Int, cfg: Config) throws -> TranscriptionResult {
        var attempt = 1
        while true {
            lock.lock(); engineAttempts += 1; lock.unlock()
            do {
                return try transcriber.transcribe(wav: wav, language: cfg.language, bias: cfg.bias,
                                                  timeout: cfg.timeout(forAudioMs: durationMs))
            } catch {
                let retryable = (error as? EngineError)?.isRetryable ?? true
                guard attempt < cfg.maxAttempts, retryable else { throw error }
                attempt += 1
                log?.info("engine_retry", ["attempt": .int(attempt)])
                observer?.dictationNotice(L("dictation.retrying"))
            }
        }
    }

    /// La segunda escucha del mismo audio. Nunca lanza ni retrasa más de su plazo: si algo falla se queda lo primero. `rawResult` no se toca.
    private func secondListen(_ sl: SecondListener, text: String, wav: URL, language: String?, _ cfg: Config) -> SecondListenOutcome {
        let out = sl.refine(text, language: language) { [self] bias in
            let r = try transcriber.transcribe(wav: wav, language: cfg.language ?? language, bias: bias, timeout: min(cfg.requestTimeout, sl.config.timeout))
            let rep = ReplacementApplier.apply(r.text.trimmingCharacters(in: .whitespacesAndNewlines), replacements: cfg.replacements)
            return cfg.names?.apply(rep).text ?? rep
        }
        if out.verdict != .noSuspects {
            log?.info("second_listen", ["verdict": .code(out.verdict.rawValue), "ms": .int(out.listenMs), "fixes": .int(out.fixes.count)])
        }
        return out
    }

    private struct Cleaned { var text: String; var outcome: String; var llm: String?; var ms: Int? }

    private func record(_ job: Job, raw: String, cleaned: Cleaned? = nil, language: String?, engineMs: Int, outcome: PasteOutcome, pasteMs: Int?,
                        cfg: Config, releaseToTextMs: Int? = nil, totalMs: Int? = nil, corrections: [CorrectionItem] = [], chunks: Int? = nil) {
        // Con «no guardar» no hay fila y el audio se borra aquí mismo (el texto ya se entregó o ya se perdió el dictado: nada que reintentar).
        if cfg.noSave { try? FileManager.default.removeItem(at: job.wav.deletingLastPathComponent()); return }
        guard let history else { return }
        let timings = Timings(releaseToText: releaseToTextMs, micStart: job.micStartMs, engine: engineMs, clean: cleaned?.ms,
                              paste: pasteMs, total: totalMs, load: Timings.loadAverage1m(), chunks: chunks)
        // Con «Nunca» no queda ruta de audio, salvo en un dictado que el motor no pudo transcribir (su audio es lo único que queda).
        let rel: String? = (cfg.keepAudio || raw.isEmpty) ? "recordings/\(job.id)/output.wav" : nil
        let row = RecordingRow(id: job.id, createdAt: job.startedAt, durationMs: job.durationMs, modelName: cfg.modelName,
                               processingMs: engineMs, language: language, rawResult: raw, result: cleaned?.text ?? raw, llmResult: cleaned?.llm,
                               audioPath: rel, source: cfg.recordingSource, cleanupOutcome: raw.isEmpty ? nil : (cleaned?.outcome ?? "off"),
                               pasteOutcome: outcome.rawValue, timingsJson: timings.json(),
                               correctionsJson: Corrections.encode(corrections))
        history.enqueue(row)         // la fila se entrega y el dictado sigue; la base la guarda con reintentos y, si no entra, la espera aparte
    }

    /// Espera a que se vacíe la cola (pruebas y cierre ordenado).
    @discardableResult
    public func waitIdle(timeout: TimeInterval) -> Bool {
        let idle = group.wait(timeout: .now() + timeout) == .success
        history?.settleWriter()             // el primer intento de guardar cada fila ya se hizo (los reintentos siguen por su cuenta)
        return idle
    }
}
