import Foundation

// Las fronteras: nada de Core conoce AppKit. Las fases 2-4 los implementan en Platform o en Core.

/// Entrega muestras de 16 kHz mono (Float32 en [-1, 1]).
public protocol AudioSource: AnyObject {
    var sampleRate: Double { get }
    func start() throws
    func stop()
    /// Muestras entregadas por trozos; `nil` cuando se acaba.
    func nextChunk() -> [Float]?
}

public struct TranscriptionResult: Equatable, Sendable {
    public var text: String
    public var language: String?
    public var engineMs: Int
    /// Tokens que ocupó el sesgo de vocabulario y si el modelo lo habría recortado por delante (solo informa el motor real).
    public var biasTokens: Int?
    public var biasTruncated: Bool
    /// Señales de la puerta de voz (`SpeechGate`); `nil` si el motor no las manda (ayudante falso o antiguo).
    public var signals: SpeechSignals?
    public init(text: String, language: String?, engineMs: Int, biasTokens: Int? = nil, biasTruncated: Bool = false,
                signals: SpeechSignals? = nil) {
        self.text = text; self.language = language; self.engineMs = engineMs
        self.biasTokens = biasTokens; self.biasTruncated = biasTruncated; self.signals = signals
    }
}

public protocol Transcriber: AnyObject {
    func transcribe(wav: URL, language: String?, bias: String?, timeout: TimeInterval) throws -> TranscriptionResult
}

/// Lo que devuelve el motor al transcribir un TRAMO del archivo vivo.
public struct RangeTranscription: Equatable, Sendable {
    public var result: TranscriptionResult
    /// Probabilidad de cada idioma permitido (normalizada) en ESTE tramo; con idioma fijo, vacío.
    public var languageProbs: [String: Double]
    public var encodeMs: Int
    public var decodeMs: Int
    public init(result: TranscriptionResult, languageProbs: [String: Double] = [:], encodeMs: Int = 0, decodeMs: Int = 0) {
        self.result = result; self.languageProbs = languageProbs; self.encodeMs = encodeMs; self.decodeMs = decodeMs
    }
}

/// Un motor que sabe transcribir un tramo de un audio que se está grabando todavía (transcribir mientras se habla).
/// `startSample`/`sampleCount` son muestras de 16 kHz; `context` es el texto ya dicho; `languagePrior` suma la detección de idioma de los tramos anteriores.
public protocol RangeTranscriber: Transcriber {
    func transcribeRange(wav: URL, startSample: Int, sampleCount: Int, language: String?, bias: String?, context: String?,
                         languagePrior: [String: Double], weight: Double, timeout: TimeInterval) throws -> RangeTranscription
}

/// Dónde acaba el texto (fase 2: pegado). `Paster` lo implementa en Platform y devuelve cómo salió (`pasteOutcome`).
public protocol TextSink: AnyObject {
    func insert(_ text: String) -> PasteOutcome
}

/// Un error que sabe decirle algo útil al usuario (la píldora lo muestra tal cual).
public protocol UserFacingError: Error { var userMessage: String { get } }
