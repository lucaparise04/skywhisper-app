import Foundation

/// Lo que sale de transcribir un dictado por trozos: el mismo `TranscriptionResult` que daría el audio entero (texto unido, señales de la
/// puerta de voz de TODO el dictado) más lo que costó cada parte.
public struct StreamedTranscription: Sendable {
    public var result: TranscriptionResult
    public var chunks: Int
    /// Lo que tardó el motor en la cola (lo que el usuario esperó) y la suma de todos los trozos.
    public var tailMs: Int
    public var engineTotalMs: Int
    public var droppedChunks: Int
    /// Especulaciones calculadas durante el dictado y si la cola se resolvió con una (no costó nada al soltar).
    public var speculations: Int
    public var adoptedSpeculation: Bool
    public init(result: TranscriptionResult, chunks: Int, tailMs: Int, engineTotalMs: Int, droppedChunks: Int, speculations: Int, adoptedSpeculation: Bool) {
        self.result = result; self.chunks = chunks; self.tailMs = tailMs; self.engineTotalMs = engineTotalMs; self.droppedChunks = droppedChunks
        self.speculations = speculations; self.adoptedSpeculation = adoptedSpeculation
    }
}

/// Transcribe, en una cola propia y en orden, los trozos que cierra `LiveChunker` mientras el usuario habla. Un solo motor y un solo hilo:
/// los trozos no se pisan y cada uno lleva como contexto lo ya dicho. Cualquier fallo marca la sesión como fallida y quien pide el
/// resultado recibe `nil`: el controlador transcribe entonces el archivo entero por el camino de siempre (con sus reintentos).
public final class StreamingTranscriber: @unchecked Sendable {
    private let engine: RangeTranscriber
    private let wav: URL
    private let language: String?
    private let bias: String?
    private let cfg: StreamingConfig
    private let timeoutFor: (Int) -> TimeInterval
    private let gate: SpeechGateConfig
    private let log: Log?
    private let queue = DispatchQueue(label: "skywhisper.dictation.stream", qos: .userInteractive)

    private let lock = NSLock()
    private var cancelled = false
    private var failed = false
    // Solo los toca la cola serie.
    private var texts: [String] = []
    private var prior: [String: Double] = [:]
    private var segments: [SegmentSignal] = []
    private var langProbSum = 0.0, langWeight = 0.0
    private var firstTop: (code: String, prob: Double)?
    private var chosenLanguage: String?
    private var biasTokens: Int?
    private var biasTruncated = false
    private var engineTotal = 0
    private var done = 0, dropped = 0
    private var spec: [SpecKey: Outcome] = [:]
    private var speculations = 0, adopted = 0
    private var specSlot: ChunkSpan?                                // protegido por `lock`

    public init(engine: RangeTranscriber, wav: URL, language: String?, bias: String?, config: StreamingConfig, gate: SpeechGateConfig = .standard,
                timeoutFor: @escaping (Int) -> TimeInterval, log: Log? = nil) {
        self.engine = engine; self.wav = wav; self.language = language; self.bias = bias; cfg = config; self.gate = gate
        self.timeoutFor = timeoutFor; self.log = log
    }

    /// Encola un trozo (cerrado o especulativo); vuelve al instante (se llama desde el hilo de captura).
    public func submit(_ span: ChunkSpan) {
        if span.kind == .speculative {
            // Solo la última especulación vale: las anteriores que aún no empezaron se saltan (si no, las pausas de una frase apilarían trabajo inútil).
            lock.lock(); specSlot = span; lock.unlock()
            queue.async { [self] in runSpeculation() }
        } else {
            queue.async { [self] in _ = commit(span, reusing: nil) }
        }
    }

    /// Esc o descarte: lo que no ha empezado no empieza; lo que está en el motor termina solo y se ignora.
    public func cancel() { lock.lock(); cancelled = true; lock.unlock() }

    /// Deja la sesión como fallida (la grabación perdió audio: el archivo no es fiable para trozos).
    public func abandon() { lock.lock(); failed = true; lock.unlock() }

    private var isDead: Bool { lock.lock(); defer { lock.unlock() }; return cancelled || failed }

    private struct SpecKey: Hashable { var start: Int, end: Int }
    private enum Outcome { case ok(RangeTranscription, ms: Int), failed(String) }

    private func runSpeculation() {
        lock.lock(); let span = specSlot; specSlot = nil; lock.unlock()
        guard let span, !isDead, spec[SpecKey(start: span.startSample, end: span.endSample)] == nil else { return }
        spec = [:]                                                  // una sola especulación guardada: la más reciente
        spec[SpecKey(start: span.startSample, end: span.endSample)] = run(span)
        speculations += 1
    }

    /// Espera a los trozos pendientes, transcribe la cola y une todo. `nil` si algo falló o se canceló: hay que transcribir el archivo entero.
    public func finish(tail: ChunkSpan?, energy: SpeechSignals) -> StreamedTranscription? {
        var tailMs = 0
        let t0 = DispatchTime.now().uptimeNanoseconds
        queue.sync { [self] in
            guard let tail, !isDead else { return }
            // Si la especulación vigente cubre toda la voz de la cola, ya está calculada (o lo estará en cuanto acabe lo que está en el motor).
            var reuse: Outcome?
            var span = tail
            if let end = tail.speculativeEnd, let o = spec[SpecKey(start: tail.startSample, end: end)] { reuse = o; adopted += 1; span.endSample = end }
            commit(span, reusing: reuse)
        }
        tailMs = Int((DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)      // lo que esperó el usuario al motor: incluye lo que quedaba en curso
        return queue.sync { [self] in
            if isDead { return nil }
            let text = StreamingTranscriber.join(texts)
            var sig = energy
            sig.segments = segments
            if langWeight > 0 { sig.languageProb = langProbSum / langWeight }
            sig.languageTop = firstTop?.code; sig.languageTopProb = firstTop?.prob
            let lang = prior.max { $0.value < $1.value }?.key ?? chosenLanguage
            let r = TranscriptionResult(text: text, language: language ?? lang ?? chosenLanguage, engineMs: tailMs, biasTokens: biasTokens,
                                        biasTruncated: biasTruncated, signals: sig)
            return StreamedTranscription(result: r, chunks: done, tailMs: tailMs, engineTotalMs: engineTotal, droppedChunks: dropped,
                                         speculations: speculations, adoptedSpeculation: adopted > 0)
        }
    }

    /// Pide el trozo al motor (con el texto ya dicho como contexto). No toca el estado del dictado: eso lo hace `commit`.
    private func run(_ span: ChunkSpan) -> Outcome {
        let context = texts.isEmpty ? nil : StreamingTranscriber.contextTail(StreamingTranscriber.punctuated(texts.joined(separator: " ")), max: cfg.contextMaxChars)
        let weight = max(0.5, span.voicedS)
        let t0 = DispatchTime.now().uptimeNanoseconds
        do {
            let r = try engine.transcribeRange(wav: wav, startSample: span.startSample, sampleCount: span.count, language: language, bias: bias,
                                               context: context, languagePrior: prior, weight: weight,
                                               timeout: timeoutFor(Int(span.durationS * 1000)))
            return .ok(r, ms: Int((DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000))
        } catch {
            return .failed(String(describing: error).prefix(40).description)
        }
    }

    /// Apunta un trozo en el dictado: lo transcribe (o aprovecha `reusing`) y suma su texto, su idioma y sus señales. Devuelve los ms de motor.
    @discardableResult
    private func commit(_ span: ChunkSpan, reusing: Outcome?) -> Int {
        guard !isDead else { return 0 }
        var outcome = reusing
        if outcome == nil, span.kind == .cut, let o = spec[SpecKey(start: span.startSample, end: span.endSample)] { outcome = o; adopted += 1 }
        let out = outcome ?? run(span)
        spec = [:]
        let weight = max(0.5, span.voicedS)
        switch out {
        case .failed(let why):
            lock.lock(); failed = true; lock.unlock()
            log?.error("stream_chunk_failed", ["error": .code(why)])
            return 0
        case .ok(let r, let ms):
            engineTotal += r.result.engineMs
            if biasTokens == nil { biasTokens = r.result.biasTokens; biasTruncated = r.result.biasTruncated }
            // La misma puerta que decide sobre el dictado, aplicada al trozo: un trozo que Whisper rellenó con «Gracias.» no entra.
            let verdict = SpeechGate.decide(r.result, config: gate)
            // Solo se descarta un trozo por «alucinación» (frase de despedida con poca voz). El resto de la puerta (confianza baja, etc.) decide sobre el
            // dictado ENTERO al final, como hoy: aplicada a un trozo suelto tiraba colas reales de dictados reales («…entré a tramite ese link»).
            var keep = verdict.isPaste
            if case .noSpeech(let why) = verdict, why != .hallucination { keep = true }
            if keep {
                texts.append(r.result.text)
                for (k, p) in r.languageProbs { prior[k, default: 0] += weight * Foundation.log(max(p, 1e-6)) }
                if let sig = r.result.signals {
                    let off = span.startSample.asSeconds
                    segments += sig.segments.map { SegmentSignal(start: $0.start + off, end: $0.end + off, noSpeechProb: $0.noSpeechProb,
                                                                 avgLogprob: $0.avgLogprob, compressionRatio: $0.compressionRatio) }
                    if let p = sig.languageProb { langProbSum += p * weight; langWeight += weight }
                    if firstTop == nil, let top = sig.languageTop { firstTop = (top, sig.languageTopProb ?? 0) }
                }
                chosenLanguage = r.result.language ?? chosenLanguage
            } else {
                dropped += 1
                log?.info("stream_chunk_dropped", ["why": .code(String(describing: verdict).prefix(30).description)])
            }
            done += 1
            return ms
        }
    }

    private static let enders = CharacterSet(charactersIn: ".?!…,;:")

    /// Whisper imita el estilo del texto previo: si el trozo anterior acabó sin ningún signo, el siguiente sale sin puntuación ni mayúsculas
    /// (medido en inglés: 1 signo de 21). Al contexto (no al texto final) se le pone un punto si le falta.
    static func punctuated(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = t.unicodeScalars.last, !enders.contains(last) else { return t }
        return t + "."
    }

    /// Une los textos de los trozos. Si uno acabó sin signo y el siguiente empieza con mayúscula (Whisper empezó frase nueva), el corte era un
    /// final de frase y se le pone el punto; si empieza en minúscula, era la misma frase y no se toca.
    static func join(_ texts: [String]) -> String {
        var out = ""
        for raw in texts {
            var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            t = t.replacingOccurrences(of: #"^(\.\.\.|…)\s*"#, with: "", options: .regularExpression)       // «...» de Whisper al empezar un trozo a mitad de frase
            t = t.replacingOccurrences(of: #"\s*(\.\.\.|…)$"#, with: "", options: .regularExpression)       // y al acabar uno cortado en una pausa
            if t.isEmpty { continue }
            if let last = out.unicodeScalars.last, !enders.contains(last), let first = t.first, first.isUppercase { out += "." }
            out = out.isEmpty ? t : out + " " + t
        }
        return out
    }

    /// Lo último del texto ya dicho, sin partir una palabra por delante.
    static func contextTail(_ text: String, max n: Int) -> String {
        guard text.count > n else { return text }
        let cut = text.suffix(n)
        if let sp = cut.firstIndex(of: " ") { return String(cut[cut.index(after: sp)...]) }
        return String(cut)
    }
}

private extension Int {
    var asSeconds: Double { Double(self) / LiveChunker.sampleRate }
}
