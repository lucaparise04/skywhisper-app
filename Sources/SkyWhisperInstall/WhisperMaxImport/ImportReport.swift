import Foundation

/// Qué se trae. Cada parte es atómica: entra entera o no entra.
public struct ImportOptions: Equatable, Sendable {
    public var dictionary = true
    public var cleanupPrompt = true
    public var history = true
    /// Los audios van aparte: pesan, y entran solo si la persona lo pide y hay disco.
    public var audios = false
    public init(dictionary: Bool = true, cleanupPrompt: Bool = true, history: Bool = true, audios: Bool = false) {
        self.dictionary = dictionary; self.cleanupPrompt = cleanupPrompt; self.history = history; self.audios = audios
    }
}

/// Resultado de una parte. Los códigos son identificadores cortos (`[a-z0-9-]`): nunca texto de un dictado ni del diccionario.
public enum PartOutcome: Equatable, Sendable {
    case done
    case skipped(String)
    case rejected(String)
    case failed(String)
    public var code: String {
        switch self {
        case .done: return "done"
        case .skipped(let c): return "skipped:\(c)"
        case .rejected(let c): return "rejected:\(c)"
        case .failed(let c): return "failed:\(c)"
        }
    }
}

/// Lo que se ve al mirar, sin escribir nada. Solo cifras.
public struct ImportPreview: Equatable, Sendable {
    public var replacements = 0, vocabulary = 0                 // claves únicas del origen
    public var newReplacements = 0, newVocabulary = 0, replacementConflicts = 0
    public var cleanupPromptOffered = false
    public var historyRows = 0, historyNew = 0
    public var audiosLinked = 0, audioBytes: Int64 = 0          // enlazadas con coherencia de duración
    public var audiosInWindow = 0, audiosOutsideWindow = 0, audiosToCopy = 0
    public var audiosToCopyBytes: Int64 = 0
    public var audiosIncoherent = 0
    public var unfinishedDictations = 0                         // audio sin fila: no se transcribe ni se trae
    public var freeBytes: Int64 = 0
    public var diskEnough = true
    public var diskMissingBytes: Int64 = 0
    public init() {}
}

/// Lo que pasó al traer. **Solo cifras y códigos**: ni una palabra dictada ni del diccionario.
public struct ImportReport: Equatable, Sendable, CustomStringConvertible {
    public var dictionary = PartOutcome.skipped("not-requested")
    public var cleanupPrompt = PartOutcome.skipped("not-requested")
    public var history = PartOutcome.skipped("not-requested")
    public var audios = PartOutcome.skipped("not-requested")

    public var addedReplacements = 0, skippedReplacements = 0, replacementConflicts = 0
    public var addedVocabulary = 0, skippedVocabulary = 0
    public var cleanupPromptSaved = false

    public var historyInserted = 0, historyAlreadyThere = 0, historyKeptDifferent = 0
    public var durationsCorrected = 0, durationsKept = 0        // duración real (del WAV) frente a la de WhisperMax
    public var backedUp = false

    public var audiosCopied = 0, audiosAlreadyThere = 0, audiosBytes = 0, audiosLinkedRows = 0
    public var audiosOutsideWindow = 0, audiosIncoherent = 0, audiosRowsMissing = 0, audiosMismatched = 0
    public var audiosMissingBytes: Int64 = 0

    public var stableCopyAttempts = 0
    public init() {}

    public var description: String {
        [("dictionary", dictionary.code), ("cleanupPrompt", cleanupPrompt.code), ("history", history.code), ("audios", audios.code)]
            .map { "\($0.0)=\($0.1)" }.joined(separator: " ")
        + " addedReplacements=\(addedReplacements) skippedReplacements=\(skippedReplacements) conflicts=\(replacementConflicts)"
        + " addedVocabulary=\(addedVocabulary) skippedVocabulary=\(skippedVocabulary) cleanupPromptSaved=\(cleanupPromptSaved)"
        + " rowsInserted=\(historyInserted) rowsAlreadyThere=\(historyAlreadyThere) rowsKeptDifferent=\(historyKeptDifferent)"
        + " durationsCorrected=\(durationsCorrected) durationsKept=\(durationsKept) backedUp=\(backedUp)"
        + " audiosCopied=\(audiosCopied) audiosAlreadyThere=\(audiosAlreadyThere) audiosBytes=\(audiosBytes) audiosLinkedRows=\(audiosLinkedRows)"
        + " audiosOutsideWindow=\(audiosOutsideWindow) audiosIncoherent=\(audiosIncoherent) audiosMismatched=\(audiosMismatched)"
        + " stableCopyAttempts=\(stableCopyAttempts)"
    }
}

/// Por qué no se trae nada. El código es un identificador corto; el texto para la persona lo pone la pantalla.
public enum ImportError: Error, Equatable, Sendable, CustomStringConvertible {
    /// No existe la carpeta de WhisperMax o no tiene nada que traer.
    case nothingToImport
    /// Una ruta cae dentro de la carpeta de WhisperMax (solo lectura).
    case refused(String)
    /// WhisperMax escribió mientras se copiaba y no se estabilizó en los intentos permitidos.
    case unstable
    /// Formato que esta versión no reconoce: no se tocó nada. `foundVersion` solo si el problema es la versión de `settings.json`.
    case unknownFormat(reason: String, foundVersion: Int?)

    public var code: String {
        switch self {
        case .nothingToImport: return "nothing-to-import"
        case .refused(let w): return "refused:\(w)"
        case .unstable: return "origin-unstable"
        case .unknownFormat(let r, _): return "unknown-format:\(r)"
        }
    }
    public var description: String { code }
}
