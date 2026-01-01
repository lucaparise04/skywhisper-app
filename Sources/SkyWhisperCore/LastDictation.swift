import Foundation

/// Resumen del último dictado para la ventana «SkyWhisper»: hora, cuánto duró la grabación y si se pegó. Solo vive en memoria y
/// NUNCA lleva el texto dictado (nada del contenido va a disco ni a la ventana).
public struct LastDictation: Equatable, Sendable {
    public enum Result: Equatable, Sendable { case pasted, pastedClipboardChanged, noSpeech, secureInput, failed }
    public var finishedAt: Date
    public var recordingSeconds: Double?
    public var result: Result
    public init(finishedAt: Date, recordingSeconds: Double?, result: Result) {
        self.finishedAt = finishedAt; self.recordingSeconds = recordingSeconds; self.result = result
    }
    public var wasPasted: Bool { result == .pasted || result == .pastedClipboardChanged }
}

/// Convierte la secuencia de estados del dictado en resúmenes: la grabación dura desde el primer `listening` hasta `processing`.
public struct LastDictationTracker: Sendable {
    private var listeningSince: Date?
    private var recordingSeconds: Double?
    public private(set) var last: LastDictation?
    public init() {}

    /// Devuelve el resumen cuando `state` cierra un dictado; `nil` en los estados intermedios.
    @discardableResult
    public mutating func observe(_ state: DictationState, at now: Date) -> LastDictation? {
        switch state {
        case .idle: return nil
        case .listening:
            if listeningSince == nil { listeningSince = now }
            return nil
        case .processing:
            if let s = listeningSince { recordingSeconds = max(0, now.timeIntervalSince(s)); listeningSince = nil }
            return nil
        case .pasted: return finish(.pasted, now)
        case .clipboardChanged: return finish(.pastedClipboardChanged, now)
        case .noSpeech: return finish(.noSpeech, now)
        case .secureInput: return finish(.secureInput, now)
        case .error: return finish(.failed, now)
        }
    }

    private mutating func finish(_ r: LastDictation.Result, _ now: Date) -> LastDictation {
        let d = LastDictation(finishedAt: now, recordingSeconds: recordingSeconds, result: r)
        recordingSeconds = nil; listeningSince = nil; last = d
        return d
    }
}
