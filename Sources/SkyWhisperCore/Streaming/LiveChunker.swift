import Foundation

/// Cómo se trocea un dictado MIENTRAS se habla: el motor va transcribiendo lo ya dicho y, al soltar la tecla, solo falta la cola.
/// Cada valor lleva su medida (banco de exactitud).
public struct StreamingConfig: Equatable, Sendable {
    /// Apagado (de fábrica) = el camino de siempre: un solo audio entero al soltar (con la codificación única y el bucle de ventanas del motor).
    public var enabled = ProcessInfo.processInfo.environment["SW_TROCEO"] == "1"     // APAGADO de fábrica (decisión del director, 16-dic: la exactitud manda); SW_TROCEO=1 lo enciende
    /// Un corte solo se hace en una PAUSA de al menos esto (silencio continuo, medido con los mismos −40 dBFS que la puerta de voz).
    /// Cortar en mitad de una frase cambia la puntuación y puede partir una palabra; una pausa de 0,3 s es el final de una frase o un respiro.
    public var minPauseS = 0.30
    /// Transcripción ESPECULATIVA de la cola: tras esta pausa (más corta que `minPauseS`) se empieza a transcribir lo dicho hasta ahí, sin cortar. Si
    /// El usuario suelta la tecla durante la pausa (lo normal: termina de hablar y suelta unas décimas después), el texto ya está; si sigue hablando,
    /// se tira y no se ha cortado nada. Es el mismo audio que transcribiría la cola: no cambia el texto, solo cuándo se calcula.
    public var speculate = true
    public var speculatePauseS = 0.20
    public var speculateVoicedS = 0.5
    /// Un trozo no se cierra antes de tener esto de duración ni esto de voz. Medido en el banco de exactitud: cortar en cada pausa (trozos de 2-3 s)
    /// hacía perder palabras («leche» salía «lecce» en una lista dictada con pausas) y la puntuación; Whisper lee mejor ventanas largas. Por eso solo se
    /// corta cuando el trozo ya es largo (22 s; medido con 60 dictados reales largos: con cortes desde 15 s salían «...» y palabras cambiadas en la unión): un dictado normal va entero y la cola se resuelve por la especulación; los largos se parten en trozos
    /// de 15 a 25 s. (La codificación de la cola cuesta lo mismo con 3 s que con 25 s: el modelo siempre mira una ventana de 30 s.)
    public var minChunkS = 22.0
    public var chunkVoicedS = 1.0
    /// El PRIMER trozo fija el idioma y el tono del resto: pide más voz para que un arranque corto («Apunta en la lista…») no se confunda de idioma.
    public var firstChunkVoicedS = 3.0
    /// Tope duro de un trozo. Whisper trabaja con ventanas de 30 s; si se habla sin una sola pausa, se corta donde menos se oye.
    public var maxChunkS = 28.0
    public var forcedSearchFromS = 18.0
    /// Una cola o un trozo sin una racha de voz de esto no se transcribe: es silencio, un clic o una respiración (Whisper escribiría «Gracias.»).
    public var minVoicedRunS = 0.20
    /// SOLO PARA EL CONTROL − DEL BANCO: corta cada tantos segundos a lo bruto, sin mirar si hay una pausa. El banco de exactitud
    /// tiene que dar peor con esto, o no mide nada. Nunca se activa en la app.
    public var brutalEveryS: Double? = nil
    /// Mismo umbral de voz que `SpeechGate` y el ayudante.
    public var voicedDbfs = -40.0
    /// Cuánto del texto ya dicho viaja como contexto al siguiente trozo (`condition_on_previous_text`).
    public var contextMaxChars = 600
    public init() {}
}

/// Un trozo de audio (muestras de 16 kHz dentro del archivo vivo) listo para transcribir.
public struct ChunkSpan: Equatable, Sendable {
    public var startSample: Int
    public var endSample: Int
    public var voicedS: Double
    public var voicedRunS: Double
    public var kind: Kind
    /// Solo en la cola: hasta dónde llega una transcripción especulativa todavía válida (no hubo voz después), o `nil`.
    public var speculativeEnd: Int?
    public enum Kind: Equatable, Sendable { case cut, speculative, tail }
    public var isTail: Bool { kind == .tail }
    public var count: Int { endSample - startSample }
    public var durationS: Double { Double(count) / LiveChunker.sampleRate }
}

/// Mira el audio según llega (tramas de 20 ms) y dice dónde cortar. Lógica pura, sin motor ni micrófono: la usa el controlador y se prueba aparte.
/// También lleva las señales de energía del dictado entero (las mismas que calcula el ayudante), para la puerta de voz.
public final class LiveChunker {
    public static let sampleRate = 16_000.0
    static let frame = 320                                           // 20 ms
    static let frameS = 0.02

    private let cfg: StreamingConfig
    private var carry: [Float] = []
    private var db: [Double] = []                                    // nivel de las tramas del trozo actual
    private var chunkStartFrame = 0
    private var frame = 0
    private var silenceRun = 0
    private var silenceStart = 0
    private var chunkVoiced = 0, chunkRun = 0, chunkBestRun = 0
    private var emitted = 0
    private var hist = [Int](repeating: 0, count: 121)
    private var histCount = 0
    private var thr = -40.0
    private var specEnd: Int?                                        // fin (en tramas) de la especulación vigente del trozo actual
    // dictado entero
    private var totalSamples = 0
    private var voicedFrames = 0, run = 0, bestRun = 0
    private var sumSq = 0.0
    private var peak: Float = 0

    public init(config: StreamingConfig = StreamingConfig()) { cfg = config }

    public var chunksEmitted: Int { emitted }

    /// Entrega audio nuevo; devuelve los trozos que quedaron cerrados (normalmente ninguno, a veces uno).
    public func feed(_ samples: [Float]) -> [ChunkSpan] {
        guard !samples.isEmpty else { return [] }
        totalSamples += samples.count
        var out: [ChunkSpan] = []
        var buf = carry; buf.append(contentsOf: samples)
        var i = 0
        while i + LiveChunker.frame <= buf.count {
            var s = 0.0
            for j in i..<(i + LiveChunker.frame) {
                let x = buf[j]; s += Double(x * x); let a = abs(x); if a > peak { peak = a }
            }
            sumSq += s
            if let span = process(frameDb: 20 * log10(max((s / Double(LiveChunker.frame)).squareRoot(), 1e-9))) { out.append(span) }
            i += LiveChunker.frame
        }
        carry = Array(buf[i...])                                      // el resto de una trama se completa con el audio siguiente
        return out
    }

    /// Umbral de voz para decidir cortes y colas: el de la puerta (−40 dBFS) o, si la voz y el ruido de sala de esta grabación son más bajos, 10 dB por
    /// encima del ruido de sala (percentil 10 de las tramas vistas). Medido con 60 dictados reales largos: con voz a −45 dBFS, un umbral fijo de −40
    /// tomaba la voz por silencio, cortaba en mitad de una frase y tiraba la cola («…para ver cuál puedes utilizar…» salía «…para ver»).
    private func updateThreshold(_ v: Double) {
        hist[min(120, max(0, Int(v.rounded()) + 100))] += 1; histCount += 1
        guard histCount >= 50, histCount % 25 == 0 else { return }
        var acc = 0, floorDb = -100.0
        for (i, c) in hist.enumerated() { acc += c; if Double(acc) >= Double(histCount) * 0.10 { floorDb = Double(i - 100); break } }
        thr = max(-75, min(cfg.voicedDbfs, floorDb + 10))
    }

    private func process(frameDb v: Double) -> ChunkSpan? {
        updateThreshold(v)
        let voiced = v > thr
        db.append(v)
        if v > cfg.voicedDbfs { voicedFrames += 1; run += 1; bestRun = max(bestRun, run) } else { run = 0 }     // la energía del dictado (puerta de voz) sigue con −40
        if voiced {
            specEnd = nil                                            // volvió la voz: lo especulado ya no es la cola
            chunkVoiced += 1; chunkRun += 1; chunkBestRun = max(chunkBestRun, chunkRun); silenceRun = 0
        } else {
            chunkRun = 0
            if silenceRun == 0 { silenceStart = frame }
            silenceRun += 1
        }
        frame += 1
        let chunkFrames = frame - chunkStartFrame
        if let every = cfg.brutalEveryS {
            return Double(chunkFrames) * LiveChunker.frameS >= every ? cutChunk(at: frame) : nil
        }
        let needVoiced = emitted == 0 ? cfg.firstChunkVoicedS : cfg.chunkVoicedS
        if !voiced, Double(silenceRun) * LiveChunker.frameS >= cfg.minPauseS - 1e-9,
           Double(chunkFrames) * LiveChunker.frameS >= cfg.minChunkS,
           Double(chunkVoiced) * LiveChunker.frameS >= needVoiced {
            // Se corta en mitad de la pausa mínima: el trozo que se va conserva un respiro de silencio y el siguiente empieza en silencio.
            let cut = silenceStart + max(1, Int(cfg.minPauseS / LiveChunker.frameS / 2))
            return cutChunk(at: min(cut, frame))
        }
        if cfg.speculate, !voiced, specEnd == nil, Double(silenceRun) * LiveChunker.frameS >= cfg.speculatePauseS - 1e-9,
           Double(chunkVoiced) * LiveChunker.frameS >= cfg.speculateVoicedS {
            let end = min(silenceStart + max(1, Int(cfg.minPauseS / LiveChunker.frameS / 2)), frame)
            specEnd = end
            let (v, best) = LiveChunker.stats(Array(db[0..<(end - chunkStartFrame)]), thr)
            if Double(best) * LiveChunker.frameS >= cfg.minVoicedRunS {
                return ChunkSpan(startSample: chunkStartFrame * LiveChunker.frame, endSample: end * LiveChunker.frame,
                                 voicedS: Double(v) * LiveChunker.frameS, voicedRunS: Double(best) * LiveChunker.frameS, kind: .speculative,
                                 speculativeEnd: nil)
            }
        }
        if Double(chunkFrames) * LiveChunker.frameS >= cfg.maxChunkS {
            let from = max(0, Int(cfg.forcedSearchFromS / LiveChunker.frameS))
            var best = from, bestDb = Double.infinity
            for k in from..<db.count where db[k] < bestDb { bestDb = db[k]; best = k }
            return cutChunk(at: chunkStartFrame + max(1, best))
        }
        return nil
    }

    private func cutChunk(at cutFrame: Int) -> ChunkSpan? {
        let n = cutFrame - chunkStartFrame
        guard n > 0, n <= db.count else { return nil }
        let head = Array(db[0..<n])
        let (voiced, best) = LiveChunker.stats(head, thr)
        let span = ChunkSpan(startSample: chunkStartFrame * LiveChunker.frame, endSample: cutFrame * LiveChunker.frame,
                             voicedS: Double(voiced) * LiveChunker.frameS, voicedRunS: Double(best) * LiveChunker.frameS, kind: .cut, speculativeEnd: nil)
        db = Array(db[n...])
        chunkStartFrame = cutFrame
        specEnd = nil
        // Estado del trozo nuevo con las tramas que ya tenía dentro.
        chunkVoiced = 0; chunkRun = 0; chunkBestRun = 0; silenceRun = 0; silenceStart = chunkStartFrame
        for (k, d) in db.enumerated() {
            if d > thr { chunkVoiced += 1; chunkRun += 1; chunkBestRun = max(chunkBestRun, chunkRun); silenceRun = 0 }
            else { chunkRun = 0; if silenceRun == 0 { silenceStart = chunkStartFrame + k }; silenceRun += 1 }
        }
        let keep = (span.voicedRunS >= cfg.minVoicedRunS)
        if keep { emitted += 1 }
        return keep ? span : nil                                    // un trozo sin voz no se manda al motor
    }

    static func stats(_ frames: [Double], _ thr: Double) -> (voiced: Int, bestRun: Int) {
        var v = 0, r = 0, b = 0
        for d in frames { if d > thr { v += 1; r += 1; b = max(b, r) } else { r = 0 } }
        return (v, b)
    }

    /// La cola: lo que queda desde el último corte hasta el final de la grabación. `nil` si en ella no hubo voz (nada que transcribir).
    public func finish() -> ChunkSpan? {
        guard Double(chunkBestRun) * LiveChunker.frameS >= cfg.minVoicedRunS else { return nil }
        let end = totalSamples
        let start = chunkStartFrame * LiveChunker.frame
        guard end > start else { return nil }
        return ChunkSpan(startSample: start, endSample: end, voicedS: Double(chunkVoiced) * LiveChunker.frameS,
                         voicedRunS: Double(chunkBestRun) * LiveChunker.frameS, kind: .tail, speculativeEnd: specEnd.map { $0 * LiveChunker.frame })
    }

    /// Señales de energía del dictado entero (sin segmentos ni idioma: esas las pone el motor).
    public var energy: SpeechSignals {
        let n = totalSamples
        let frames = max(1, n / LiveChunker.frame)
        let rms = (sumSq / Double(frames * LiveChunker.frame)).squareRoot()
        let voicedS = Double(voicedFrames * LiveChunker.frame) / LiveChunker.sampleRate
        return SpeechSignals(segments: [], durationS: Double(n) / LiveChunker.sampleRate, voicedS: voicedS,
                             voicedFrac: Double(voicedFrames) / Double(frames),
                             voicedRunS: Double(bestRun * LiveChunker.frame) / LiveChunker.sampleRate,
                             rmsDbfs: 20 * log10(max(rms, 1e-9)), peakDbfs: 20 * Double(log10(max(peak, 1e-9))))
    }
}
