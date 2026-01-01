import Foundation
// i18n:no-archivo frases que Whisper alucina con el silencio (en varios idiomas): datos del motor, no salen en pantalla

// Puerta de voz. Lógica pura: decide si lo que devolvió el motor es un dictado
// o «no te escuché», con las señales que el ayudante saca de Whisper y del audio. No depende de AppKit ni del motor.
//
// Lo medido (banco sintético de silencios) que fija el diseño:
//  · Con silencio, ruido de sala, respiración o un clic Whisper (large-v3-turbo) NO devuelve texto vacío: escribe «Thank you.»,
//    «Gracias.», «Yeah.» con avg_logprob de −0,2 a −0,7 (¡con mucha confianza!). Por eso ninguna señal de Whisper basta sola.
//  · `no_speech_prob` de este modelo vale ≈ 1e-10 siempre (turbo no entrena el token de «sin voz»): la regla existe por si cambia
//    el modelo, pero aquí no decide nada.
//  · La señal que separa es la energía: la RACHA continua más larga de tramas de 20 ms por encima de −40 dBFS (`voicedRunS`).
//    Clics, teclado y fragmentos de sílaba dan 0,02-0,16 s; la palabra suelta más corta del banco («ok») da 0,24 s.

public struct SegmentSignal: Equatable, Sendable {
    public var start: Double, end: Double
    public var noSpeechProb: Double, avgLogprob: Double, compressionRatio: Double
    public init(start: Double = 0, end: Double = 0, noSpeechProb: Double, avgLogprob: Double, compressionRatio: Double = 0) {
        self.start = start; self.end = end
        self.noSpeechProb = noSpeechProb; self.avgLogprob = avgLogprob; self.compressionRatio = compressionRatio
    }
}

/// Señales de un dictado: las de Whisper por segmento y las de energía del audio. Nunca llevan texto.
public struct SpeechSignals: Equatable, Sendable {
    public var segments: [SegmentSignal]
    public var durationS: Double
    /// Segundos de tramas de 20 ms por encima de −40 dBFS, y su fracción del total.
    public var voicedS: Double
    public var voicedFrac: Double
    /// La racha continua más larga de tramas con voz (en segundos).
    public var voicedRunS: Double
    public var rmsDbfs: Double, peakDbfs: Double
    /// Probabilidad del idioma elegido entre los permitidos (es, it, en) y el idioma más probable entre TODOS.
    public var languageProb: Double?
    public var languageTop: String?
    public var languageTopProb: Double?

    public init(segments: [SegmentSignal] = [], durationS: Double, voicedS: Double, voicedFrac: Double, voicedRunS: Double,
                rmsDbfs: Double = -120, peakDbfs: Double = -120, languageProb: Double? = nil, languageTop: String? = nil,
                languageTopProb: Double? = nil) {
        self.segments = segments; self.durationS = durationS; self.voicedS = voicedS; self.voicedFrac = voicedFrac
        self.voicedRunS = voicedRunS; self.rmsDbfs = rmsDbfs; self.peakDbfs = peakDbfs
        self.languageProb = languageProb; self.languageTop = languageTop; self.languageTopProb = languageTopProb
    }

    /// Desde el objeto `signals` que devuelve el ayudante (`nil` si falta lo mínimo).
    public init?(json o: [String: Any]) {
        func d(_ k: String) -> Double? { (o[k] as? NSNumber)?.doubleValue }
        guard let dur = d("duration_s"), let vs = d("voiced_s"), let run = d("voiced_run_s") else { return nil }
        let segs: [SegmentSignal] = (o["segments"] as? [[String: Any]] ?? []).compactMap { g in
            guard let nsp = (g["no_speech_prob"] as? NSNumber)?.doubleValue, let alp = (g["avg_logprob"] as? NSNumber)?.doubleValue else { return nil }
            return SegmentSignal(start: (g["start"] as? NSNumber)?.doubleValue ?? 0, end: (g["end"] as? NSNumber)?.doubleValue ?? 0,
                                 noSpeechProb: nsp, avgLogprob: alp, compressionRatio: (g["compression_ratio"] as? NSNumber)?.doubleValue ?? 0)
        }
        self.init(segments: segs, durationS: dur, voicedS: vs, voicedFrac: d("voiced_frac") ?? (dur > 0 ? vs / dur : 0), voicedRunS: run,
                  rmsDbfs: d("rms_dbfs") ?? -120, peakDbfs: d("peak_dbfs") ?? -120, languageProb: d("language_prob"),
                  languageTop: o["language_top"] as? String, languageTopProb: d("language_top_prob"))
    }

    /// Media de avg_logprob ponderada por la duración de cada segmento (media simple si no hay duraciones).
    public var avgLogprob: Double? {
        guard !segments.isEmpty else { return nil }
        let total = segments.reduce(0) { $0 + max(0, $1.end - $1.start) }
        if total > 0 { return segments.reduce(0) { $0 + $1.avgLogprob * max(0, $1.end - $1.start) } / total }
        return segments.reduce(0) { $0 + $1.avgLogprob } / Double(segments.count)
    }
    public var minNoSpeechProb: Double? { segments.map(\.noSpeechProb).min() }
}

public enum GateReason: String, Equatable, Sendable {
    case empty              // el motor no devolvió texto
    case shortVoice         // la racha de voz más larga no llega al mínimo (clic, teclado, fragmento de sílaba, respiración suelta)
    case noSpeechProb       // Whisper dice «sin voz» y además duda de su texto (su propia regla)
    case lowLogprob         // texto sin confianza (galimatías: teclado, ruido)
    case hallucination      // frase típica de alucinación con poca evidencia de voz
    case foreignLanguage    // dictado corto con un idioma que no es del usuario y casi sin voz
}

public enum GateVerdict: Equatable, Sendable {
    case paste
    case noSpeech(GateReason)
    public var isPaste: Bool { self == .paste }
}

/// Umbrales de la puerta. Cada uno lleva su medida (banco de 20 silencios + 20 frases + 9 palabras sueltas).
public struct SpeechGateConfig: Equatable, Sendable {
    /// Apagada = pega todo lo que traiga texto (control − del banco).
    public var enabled = true
    /// Racha de voz mínima. Banco: silencios ≤ 0,16 s (salvo respiración/ventilador, que cae por `hallucination`); palabras reales ≥ 0,22 s.
    public var minVoicedRunS = 0.20
    /// Regla propia de Whisper (no_speech_threshold 0,6 y logprob −1,0). En turbo no_speech_prob ≈ 1e-10: no decide nada aquí.
    public var noSpeechProb = 0.6
    public var noSpeechLogprob = -1.0
    /// Galimatías: avg_logprob ponderado por debajo de esto. Banco: teclado −6,8 a −7,1; la peor frase real −0,92.
    public var minAvgLogprob = -1.2
    /// Una frase de alucinación pasa si hay voz sostenida (racha ≥ esto) o el idioma está claro (≥ `hallucinationLangProb`).
    /// Banco: respiración/ventilador con «Thank you.»: racha ≤ 0,56 y idioma 0,84-0,92; un «Thank you.» real dicho: racha 0,60 e idioma 0,97.
    public var hallucinationMinRunS = 0.40
    public var hallucinationLangProb = 0.95
    /// Las frases de créditos de subtítulos no se dicen en menos de esto (6 palabras o más): con menos voz, siempre son alucinación.
    public var creditsMinVoicedS = 3.0
    /// Idioma ajeno: dictado corto, racha corta y Whisper muy seguro (≥ `foreignMinTopProb`) de que el audio es de otro idioma.
    /// APAGADA por omisión (`foreignEnabled`): medido, un «vale» real sale como francés con 0,77 y la regla se lo comía (un caso medido: lo
    /// dice mucha gente), mientras que en los 20 silencios nunca dispara (todos salen en/es). El motor ya acota el idioma a es/it/en, que es
    /// lo que evita el ruso o el japonés en un silencio; esto queda como red por si se mide un caso que lo necesite.
    public var foreignEnabled = false
    public var shortDurationS = 3.0
    public var foreignMaxRunS = 0.50
    public var foreignMinTopProb = 0.70
    public var allowedLanguages: Set<String> = ["es", "it", "en"]
    public init() {}
    public static let standard = SpeechGateConfig()
}

public enum SpeechGate {
    /// Decide con el texto del motor y sus señales. Sin señales (motor antiguo, falso) solo se mira que haya texto.
    public static func decide(text: String, signals: SpeechSignals?, config: SpeechGateConfig = .standard) -> GateVerdict {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .noSpeech(.empty) }
        guard config.enabled, let s = signals else { return .paste }

        if s.voicedRunS < config.minVoicedRunS { return .noSpeech(.shortVoice) }
        if let nsp = s.minNoSpeechProb, let alp = s.avgLogprob, nsp > config.noSpeechProb, alp < config.noSpeechLogprob {
            return .noSpeech(.noSpeechProb)
        }
        if let alp = s.avgLogprob, alp < config.minAvgLogprob { return .noSpeech(.lowLogprob) }
        switch Hallucinations.classify(text) {
        case .credits where s.voicedS < config.creditsMinVoicedS: return .noSpeech(.hallucination)
        case .common:
            let clearLanguage = (s.languageProb ?? 0) >= config.hallucinationLangProb
            if s.voicedRunS < config.hallucinationMinRunS || !clearLanguage { return .noSpeech(.hallucination) }
        default: break
        }
        if config.foreignEnabled, s.durationS < config.shortDurationS, s.voicedRunS < config.foreignMaxRunS,
           let top = s.languageTop, !config.allowedLanguages.contains(top), (s.languageTopProb ?? 0) >= config.foreignMinTopProb {
            return .noSpeech(.foreignLanguage)
        }
        return .paste
    }

    public static func decide(_ r: TranscriptionResult, config: SpeechGateConfig = .standard) -> GateVerdict {
        decide(text: r.text, signals: r.signals, config: config)
    }

    /// EL ENGANCHE del controlador (una llamada): devuelve el mismo resultado con el texto vacío si la puerta dice `noSpeech`.
    /// El camino de texto vacío del controlador ya hace lo correcto: no pega, no crea fila, avisa «No te escuché».
    public static func filtered(_ r: TranscriptionResult, config: SpeechGateConfig = .standard) -> TranscriptionResult {
        decide(r, config: config).isPaste ? r : TranscriptionResult(text: "", language: r.language, engineMs: r.engineMs,
                                                                      biasTokens: r.biasTokens, biasTruncated: r.biasTruncated,
                                                                      signals: r.signals)
    }
}

/// Frases típicas de alucinación de Whisper con silencio o ruido. Lista INVENTADA y documentada aquí (no copiada de ninguna fuente):
/// salen de lo que medimos en el banco («Thank you.», «Gracias.», «Bye.») y de los créditos de subtítulos que Whisper aprendió de
/// vídeos subtitulados. Se comparan sobre el texto normalizado (minúsculas, sin puntuación). No es una lista de «frases prohibidas»:
/// solo cuentan cuando además hay poca evidencia de voz (ver `SpeechGateConfig`).
public enum Hallucinations {
    public enum Kind: Equatable, Sendable { case none, common, credits }

    /// Frases enteras, de despedida o de agradecimiento (lo que Whisper «aprendió» al final de los vídeos).
    static let common: Set<String> = [
        "thank you", "thank you very much", "thanks", "thanks for watching", "thank you for watching", "thank you for watching this video",
        "please subscribe", "like and subscribe", "see you next time", "bye", "bye bye", "you",
        "gracias por ver", "gracias por ver el video", "gracias por ver el vídeo", "gracias por su atención", "suscríbete",
        "hasta la próxima", "nos vemos en el próximo video", "nos vemos en el próximo vídeo",
        "grazie a tutti", "grazie per la visione", "grazie per aver guardato", "iscriviti al canale", "alla prossima",
    ]
    /// Créditos de subtítulos: empiezan así o mencionan estos sitios.
    static let creditPrefixes = ["subtítulos", "subtitulos", "sottotitoli", "subtitles by", "subtitled by"]
    static let creditContains = ["amara org", "qtss", "comunidad de amara"]

    public static func classify(_ text: String) -> Kind {
        let words = WordMatch.normalize(text)
        guard !words.isEmpty else { return .none }
        let joined = words.joined(separator: " ")
        if creditPrefixes.contains(where: { joined.hasPrefix($0) }) || creditContains.contains(where: { joined.contains($0) }) { return .credits }
        return common.contains(joined) ? .common : .none
    }
}
