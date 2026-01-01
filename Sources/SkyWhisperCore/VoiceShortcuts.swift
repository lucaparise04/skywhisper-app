import Foundation

/// Un atajo de voz (5.3): lo que se dice («mi firma») y lo que se escribe en su lugar (puede ser largo y de varias líneas).
public struct VoiceShortcut: Equatable, Sendable {
    public var id: String
    public var trigger: String
    public var expansion: String
    public init(id: String = UUID().uuidString, trigger: String, expansion: String) {
        self.id = id; self.trigger = trigger; self.expansion = expansion
    }
}

/// Sustituye un atajo de voz por su expansión. Reglas (medidas contra el texto que sale del motor, con su mayúscula inicial y su punto final):
///  · palabra entera y en orden, sin distinguir mayúsculas ni acentos: «mi firma» casa con «Mi firma.» pero no con «mi firmar» ni «mi firme»;
///  · entre las palabras del atajo valen espacios y comas (el motor pone una coma en «buenos días, equipo»); un punto en medio ya es otra frase;
///  · dicho **solo** (con su punto o su coma de remate) se pega la expansión tal cual, sin el punto que añade el motor;
///  · dentro de una frase se sustituye en su sitio y no se duplica el signo si la expansión ya acaba en uno;
///  · gana el atajo con más palabras («mi firma completa» antes que «mi firma»).
public enum VoiceShortcutApplier {
    public struct Result: Equatable, Sendable {
        public var text: String
        /// Los `id` de los atajos que se usaron, por orden de aparición.
        public var used: [String]
    }

    private static let closing: Set<Character> = [".", ",", ";", ":", "!", "?", "¡", "¿", "…"]      // i18n:no signos de puntuación
    private static let sentenceEnd: Set<Character> = [".", "!", "?", "…"]

    private struct Word { var folded: String; var range: Range<String.Index> }

    public static func apply(_ text: String, shortcuts: [VoiceShortcut]) -> Result {
        let triggers: [(words: [String], shortcut: VoiceShortcut)] = shortcuts.compactMap { s in
            let w = words(in: s.trigger).map(\.folded)
            return w.isEmpty ? nil : (w, s)
        }.sorted { $0.words.count > $1.words.count }
        guard !triggers.isEmpty, !text.isEmpty else { return Result(text: text, used: []) }
        let ws = words(in: text)
        var hits: [(range: Range<String.Index>, shortcut: VoiceShortcut)] = []
        var i = 0
        outer: while i < ws.count {
            for t in triggers where i + t.words.count <= ws.count {
                var ok = true
                for k in 0..<t.words.count {
                    if ws[i + k].folded != t.words[k] { ok = false; break }
                    if k > 0, !onlyGap(text[ws[i + k - 1].range.upperBound..<ws[i + k].range.lowerBound]) { ok = false; break }
                }
                if ok {
                    hits.append((ws[i].range.lowerBound..<ws[i + t.words.count - 1].range.upperBound, t.shortcut))
                    i += t.words.count
                    continue outer
                }
            }
            i += 1
        }
        guard !hits.isEmpty else { return Result(text: text, used: []) }
        // Solo el atajo, con su remate de puntuación: se pega la expansión sola.
        if hits.count == 1, let h = hits.first, onlyOpening(text[text.startIndex..<h.range.lowerBound]),
           text[h.range.upperBound...].allSatisfy({ $0.isWhitespace || closing.contains($0) }) {
            return Result(text: h.shortcut.expansion, used: [h.shortcut.id])
        }
        var out = text
        for h in hits.reversed() {
            var end = h.range.upperBound
            if let last = h.shortcut.expansion.last, sentenceEnd.contains(last), end < out.endIndex, out[end] == last { end = out.index(after: end) }
            out.replaceSubrange(h.range.lowerBound..<end, with: h.shortcut.expansion)
        }
        return Result(text: out, used: hits.map(\.shortcut.id))
    }

    /// Lo que puede haber antes del atajo dicho solo: espacios y signos de apertura («¿Mi firma?»).
    private static func onlyOpening(_ s: Substring) -> Bool { s.allSatisfy { $0.isWhitespace || $0 == "¿" || $0 == "¡" } }
    /// Clave de comparación de una palabra del atajo: sin mayúsculas ni acentos, pero **«ñ» no es «n»** y `’` es `'`.
    private static func key(_ w: String) -> String {
        let t = w.precomposedStringWithCanonicalMapping.lowercased()
            .replacingOccurrences(of: "ñ", with: "\u{E000}").replacingOccurrences(of: "\u{2019}", with: "'")
        return Spanish.fold(t)
    }
    private static let joiners: Set<Character> = ["'", "\u{2019}", "-"]
    /// Lo que puede haber entre dos palabras de un mismo atajo: espacios y, como mucho, comas.
    private static func onlyGap(_ s: Substring) -> Bool { !s.isEmpty && s.allSatisfy { $0.isWhitespace || $0 == "," } && s.contains { $0.isWhitespace } }

    /// La clave con la que el aplicador distingue dos atajos (la misma que usa el Diccionario para detectar repetidos): «año» y «ano» son distintos.
    public static func triggerKey(_ trigger: String) -> String {
        let k = words(in: trigger).map(\.folded).joined(separator: " ")
        return k.isEmpty ? Spanish.fold(trigger) : k          // un atajo sin letras (solo signos) no se compara como vacío
    }
    private static func words(in s: String) -> [Word] {
        var out: [Word] = []
        var start: String.Index?
        var i = s.startIndex
        func close(at end: String.Index) {
            if let st = start { out.append(Word(folded: key(String(s[st..<end])), range: st..<end)); start = nil }
        }
        while i < s.endIndex {
            let c = s[i]
            if c.isLetter || c.isNumber || c == "_" { if start == nil { start = i } }
            else if joiners.contains(c), start != nil, i > s.startIndex, s.index(after: i) < s.endIndex,
                    s[s.index(after: i)].isLetter || s[s.index(after: i)].isNumber { /* apóstrofo o guion entre letras: sigue la misma palabra */ }
            else { close(at: i) }
            i = s.index(after: i)
        }
        close(at: s.endIndex)
        return out
    }
}

/// Lo que el Diccionario hace con la lista de atajos de voz: añadir, editar y borrar, con el mismo cuidado que los reemplazos
/// (nada vacío, nada repetido sin distinguir mayúsculas ni acentos). Escribe solo por `SettingsAccess`.
public final class VoiceShortcutsModel: ObservableObject {
    public enum Failure: Equatable, Sendable {
        case emptyTrigger, emptyExpansion, duplicate(String), saveFailed
        public var message: String {
            switch self {
            case .emptyTrigger: return VoiceShortcutsText.emptyTrigger
            case .emptyExpansion: return VoiceShortcutsText.emptyExpansion
            case .duplicate(let t): return VoiceShortcutsText.duplicate(t)
            case .saveFailed: return VoiceShortcutsText.saveFailed
            }
        }
    }

    @Published public private(set) var shortcuts: [VoiceShortcut] = []
    /// Lo último que se borró, para devolverlo (un texto largo no se rehace de memoria).
    @Published public private(set) var lastDeleted: (shortcut: VoiceShortcut, index: Int)?
    private let settings: SettingsAccess
    public init(settings: SettingsAccess) { self.settings = settings; reload() }

    public func reload() { shortcuts = settings.read().voiceShortcuts }

    public var count: Int { shortcuts.count }

    private func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func validate(trigger: String, expansion: String, ignoring id: String?) -> Failure? {
        let t = clean(trigger)
        if t.isEmpty { return .emptyTrigger }
        if clean(expansion).isEmpty { return .emptyExpansion }
        let key = VoiceShortcutApplier.triggerKey(t)
        if settings.read().voiceShortcuts.contains(where: { $0.id != id && VoiceShortcutApplier.triggerKey($0.trigger) == key }) { return .duplicate(t) }
        return nil
    }

    @discardableResult
    public func add(trigger: String, expansion: String) -> Failure? {
        if let f = validate(trigger: trigger, expansion: expansion, ignoring: nil) { return f }
        let s = VoiceShortcut(trigger: clean(trigger), expansion: expansion.trimmingCharacters(in: .newlines))
        do { try settings.update { $0.voiceShortcuts.insert(s, at: 0) } } catch { return .saveFailed }
        reload(); return nil
    }

    @discardableResult
    public func edit(id: String, trigger: String, expansion: String) -> Failure? {
        if let f = validate(trigger: trigger, expansion: expansion, ignoring: id) { return f }
        do {
            try settings.update { s in
                if let i = s.voiceShortcuts.firstIndex(where: { $0.id == id }) {
                    s.voiceShortcuts[i].trigger = clean(trigger); s.voiceShortcuts[i].expansion = expansion.trimmingCharacters(in: .newlines)
                }
            }
        } catch { return .saveFailed }
        reload(); return nil
    }

    @discardableResult
    public func delete(id: String) -> Failure? {
        let old = settings.read().voiceShortcuts
        guard let i = old.firstIndex(where: { $0.id == id }) else { return nil }
        do { try settings.update { $0.voiceShortcuts.removeAll { $0.id == id } } } catch { return .saveFailed }
        lastDeleted = (old[i], i)
        reload(); return nil
    }

    public static func deletedMessage(_ s: VoiceShortcut) -> String { VoiceShortcutsText.deleted(s.trigger) }

    /// Devuelve el último atajo borrado a su sitio. Si su frase ya está en la lista (se repuso otra), no la duplica ni pierde el texto en silencio:
    /// devuelve `.duplicate` y conserva lo borrado para poder deshacer cuando la frase quede libre.
    @discardableResult
    public func undoDelete() -> Failure? {
        guard let (s, i) = lastDeleted else { return nil }
        var taken = false
        do {
            try settings.update { cur in
                guard !cur.voiceShortcuts.contains(where: { VoiceShortcutApplier.triggerKey($0.trigger) == VoiceShortcutApplier.triggerKey(s.trigger) }) else { taken = true; return }
                cur.voiceShortcuts.insert(s, at: min(i, cur.voiceShortcuts.count))
            }
        } catch { return .saveFailed }
        if taken { return .duplicate(s.trigger) }
        lastDeleted = nil
        reload(); return nil
    }
}
