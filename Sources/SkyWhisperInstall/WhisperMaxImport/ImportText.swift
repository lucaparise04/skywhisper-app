import Foundation
import SkyWhisperCore

/// Los textos de «Traer mis datos de WhisperMax» armados con cifras (la pantalla solo los coloca). Ni una palabra dictada: solo números y claves.
public enum ImportText {
    public enum Part: String, CaseIterable, Sendable { case dictionary, cleanup, history, audios }

    public static func partTitle(_ p: Part) -> String { L("import.part.\(p.rawValue)") }

    /// El valor de la fila de cada parte en la vista previa. `nil` en `value` no ocurre: sin nada que traer la fila lo dice.
    public struct Row: Equatable {
        public var part: Part
        public var value: String
        /// ¿Hay algo que traer en esta parte? Si no, la casilla no se puede marcar.
        public var enabled: Bool
        /// Una segunda línea (el espacio libre, o por qué no caben los audios).
        public var detail: String?
    }

    public static func rows(_ p: ImportPreview) -> [Row] {
        let words = [p.newReplacements > 0 ? Lcount("import.count.replacements", p.newReplacements) : nil,
                     p.newVocabulary > 0 ? Lcount("import.count.words", p.newVocabulary) : nil].compactMap { $0 }
        let dictionary = Row(part: .dictionary, value: words.isEmpty ? L("import.preview.nothingNew") : words.joined(separator: " · "), enabled: !words.isEmpty)
        let cleanup = Row(part: .cleanup, value: p.cleanupPromptOffered ? L("import.preview.cleanupOffered") : L("import.preview.nothingToBring"), enabled: p.cleanupPromptOffered)
        let history: Row
        if p.historyRows == 0 { history = Row(part: .history, value: L("import.preview.nothingToBring"), enabled: false) }
        else if p.historyNew == 0 { history = Row(part: .history, value: L("import.preview.nothingNew"), enabled: false) }
        else { history = Row(part: .history, value: Lcount("import.count.dictations", p.historyNew), enabled: true) }
        let audios: Row
        if p.audiosToCopy == 0 {
            audios = Row(part: .audios, value: p.audiosLinked > 0 && p.audiosInWindow > 0 ? L("import.preview.nothingNew") : L("import.preview.nothingToBring"), enabled: false)
        } else if !p.diskEnough {
            audios = Row(part: .audios, value: Lcount("import.count.audios", p.audiosToCopy) + " · " + UninstallFormat.size(p.audiosToCopyBytes), enabled: false,
                         detail: L("import.preview.diskShort", UninstallFormat.size(p.diskMissingBytes)))
        } else {
            audios = Row(part: .audios, value: Lcount("import.count.audios", p.audiosToCopy) + " · " + UninstallFormat.size(p.audiosToCopyBytes), enabled: true,
                         detail: L("import.preview.diskFree", UninstallFormat.size(p.freeBytes)))
        }
        return [dictionary, cleanup, history, audios]
    }

    /// Una línea honesta y sin alarmar: lo que no se trae. `nil` si no hay nada que decir.
    public static func leftOut(_ p: ImportPreview) -> String? {
        let audios = p.audiosIncoherent + p.audiosOutsideWindow
        guard p.unfinishedDictations > 0 || audios > 0 else { return nil }
        return L("import.preview.leftOut", L10n.number(p.unfinishedDictations), L10n.number(audios))
    }

    // MARK: lo que pasó

    /// Las líneas del resultado, en orden. Cada una sale solo si hay algo que decir.
    public static func doneLines(_ r: ImportReport) -> [String] {
        var out: [String] = []
        if r.dictionary == .done {
            let parts = [r.addedReplacements > 0 ? Lcount("import.count.replacements", r.addedReplacements) : nil,
                         r.addedVocabulary > 0 ? Lcount("import.count.words", r.addedVocabulary) : nil].compactMap { $0 }
            if !parts.isEmpty { out.append(L("import.done.dictionary", parts.joined(separator: " · "))) }
            if r.replacementConflicts > 0 { out.append(L("import.done.conflicts", r.replacementConflicts)) }
        }
        if r.cleanupPromptSaved { out.append(L("import.done.cleanupSaved")) }
        if r.history == .done {
            if r.historyInserted > 0 { out.append(L("import.done.history", Lcount("import.count.dictations", r.historyInserted))) }
            if r.historyAlreadyThere > 0 { out.append(L("import.done.alreadyThere", Lcount("import.count.dictations", r.historyAlreadyThere))) }
            if r.durationsCorrected > 0 { out.append(r.durationsKept > 0 ? L("import.done.durationsSome", L10n.number(r.durationsCorrected)) : L("import.done.durationsAll")) }
        }
        if r.audios == .done {
            if r.audiosCopied > 0 { out.append(L("import.done.audios", Lcount("import.count.audios", r.audiosCopied) + " · " + UninstallFormat.size(Int64(r.audiosBytes)))) }
            if r.audiosOutsideWindow > 0 { out.append(L("import.done.audiosOutside", Lcount("import.count.audios", r.audiosOutsideWindow))) }
        }
        if case .rejected = r.audios { out.append(L("import.done.audiosDisk", UninstallFormat.size(r.audiosMissingBytes))) }
        for (part, outcome) in [(Part.dictionary, r.dictionary), (.cleanup, r.cleanupPrompt), (.history, r.history), (.audios, r.audios)] {
            if case .failed = outcome { out.append(L("import.done.failed", partTitle(part))) }
        }
        if out.isEmpty { out.append(L("import.done.nothingNew")) }
        return out
    }

    /// Lo último que se le dice: WhisperMax sigue abierta (o no) y qué hacer con la tecla y con Ítems de inicio.
    public static func whisperMaxNote(open: Bool, sameKey: Bool) -> [String] {
        let key = HotkeySetting.rightCommand.displayName
        switch (open, sameKey) {
        case (true, true): return [L("import.done.open.same", key), L("import.done.open.login")]
        case (true, false): return [L("import.done.open.other", key), L("import.done.open.login")]
        case (false, true): return [L("import.done.closed.same", key)]
        case (false, false): return [L("import.done.closed.other")]
        }
    }

    public static func rejectedText(_ r: ImportRejection) -> String {
        switch r {
        case .format: return L("import.rejected.format")
        case .unstable: return L("import.rejected.unstable")
        case .nothing: return L("import.rejected.nothing")
        case .other: return L("import.rejected.other")
        }
    }
}
