import Foundation
import Combine

public enum DictionaryTab: String, CaseIterable, Sendable { case words, replacements, voice }

/// Por qué no se pudo añadir o guardar algo. `message` es el texto que se enseña, en castellano.
public enum DictionaryError: Equatable, Sendable {
    case emptyWord, emptyOriginal, emptyReplacement
    case duplicate(String)
    case saveFailed
    public var message: String {
        switch self {
        case .emptyWord: return L("dictionary.error.emptyWord")
        case .emptyOriginal: return L("dictionary.error.emptyOriginal")
        case .emptyReplacement: return L("dictionary.error.emptyReplacement")
        case .duplicate(let t): return L("dictionary.error.duplicate", t)
        case .saveFailed: return L("common.saveFailed")
        }
    }
}

/// El cupo del sesgo de vocabulario: lo que cabe en el motor y lo que queda fuera.
public struct DictionaryQuota: Equatable, Sendable {
    public var used: Int          // piezas de palabra que usa la lista entera
    public var limit: Int
    public var outside: [String]  // términos que no caben (los que menos se dicen)
    public var overflows: Bool { !outside.isEmpty }
    public var fraction: Double { limit > 0 ? min(1, Double(used) / Double(limit)) : 0 }
    public var sentence: String {
        overflows ? L("dictionary.quota.over", outside.count, limit, used) : L("dictionary.quota.fits", used, limit)
    }
}

/// Diccionario del usuario: palabras y reemplazos. Escribe solo a través de `SettingsAccess` (nunca toca `settings.json` por su cuenta).
/// Pensado para el hilo principal: es lo que observa la vista.
public final class DictionaryModel: ObservableObject {
    @Published public private(set) var vocabulary: [String] = []
    @Published public private(set) var replacements: [Replacement] = []
    /// Lo que la app aprendió sola: marca en la lista, filtro y «quitar» con un clic.
    @Published public private(set) var learned: [LearnedEntry] = []
    /// Solo las aprendidas (un filtro de la lista que se está viendo).
    @Published public var onlyLearned = false
    @Published public private(set) var warnings: [String] = []
    @Published public private(set) var quota: DictionaryQuota?
    @Published public private(set) var undoMessage: String?
    @Published public var tab: DictionaryTab = .words
    @Published public var search = ""

    private let settings: SettingsAccess
    private let loadIssues: () -> [SettingsIssue]
    private var undoStack: [Undo] = []
    private var bannerWork: DispatchWorkItem?
    private let bannerSeconds: TimeInterval
    private var quotaWork: DispatchWorkItem?
    private let quotaQueue = DispatchQueue(label: "skywhisper.dictionary.quota", qos: .utility)

    private enum Undo {
        case word(String, index: Int)
        case replacement(Replacement, index: Int)
        case learned(Settings.Unlearned)
    }

    /// `historyURL` y `countTokens` solo hacen falta para el cupo; sin ellos no se enseña la barra.
    private let historyURL: URL?
    private let countTokens: ((String) throws -> Int)?
    private let maxTokens: Int

    public init(settings: SettingsAccess, issues: @escaping () -> [SettingsIssue] = { [] }, historyURL: URL? = nil,
                countTokens: ((String) throws -> Int)? = nil, maxTokens: Int = BiasBuilder.defaultMaxTokens, bannerSeconds: TimeInterval = 6) {
        self.settings = settings; self.loadIssues = issues; self.historyURL = historyURL; self.countTokens = countTokens
        self.maxTokens = maxTokens; self.bannerSeconds = bannerSeconds
        reload()
    }

    /// Vuelve a leer los ajustes (los llama la vista cuando el controlador avisa de un cambio).
    public func reload() {
        let s = settings.read()
        vocabulary = s.vocabulary; replacements = s.replacements; learned = s.learned
        warnings = loadIssues().compactMap(Self.warning(for:))
        scheduleQuota()
    }

    // MARK: lo que se enseña

    public var counts: String {
        L("dictionary.counts", Lcount("dictionary.words", vocabulary.count), Lcount("dictionary.replacements", replacements.count))
    }

    /// Palabras por orden alfabético (sin distinguir mayúsculas ni acentos), filtradas por la búsqueda.
    public var visibleWords: [String] {
        let q = wordKey(search)
        return vocabulary.filter { (q.isEmpty || wordKey($0).contains(q)) && (!onlyLearned || isLearned($0)) }
            .sorted { wordKey($0).localizedStandardCompare(wordKey($1)) == .orderedAscending }
    }

    /// Reemplazos en el orden de la lista (los nuevos, arriba), filtrados por la búsqueda.
    public var visibleReplacements: [Replacement] {
        let q = wordKey(search)
        return replacements.filter { (q.isEmpty || wordKey($0.original + " " + $0.with).contains(q)) && (!onlyLearned || isLearnedReplacement($0.id)) }
    }

    // MARK: lo aprendido

    /// ¿La palabra la añadió la app al aprender (y sigue en la lista)?
    public func isLearned(_ word: String) -> Bool {
        let k = wordKey(word)
        return learned.contains { $0.addedWord && wordKey($0.word) == k }
    }

    public func isLearnedReplacement(_ id: String) -> Bool { learned.contains { $0.replacementId == id } && replacements.contains { $0.id == id } }

    /// Cuántas de la lista que se ve: palabras aprendidas y reemplazos aprendidos.
    public var learnedWordCount: Int { vocabulary.filter { isLearned($0) }.count }
    public var learnedReplacementCount: Int { replacements.filter { isLearnedReplacement($0.id) }.count }
    public var learnedCount: Int { tab == .words ? learnedWordCount : learnedReplacementCount }

    /// La frase de la marca: cuándo y de qué se aprendió («Aprendida el 16 dic. de «esca las»»).
    public func learnedNote(word: String) -> String? {
        let k = wordKey(word)
        guard let e = learned.first(where: { $0.addedWord && wordKey($0.word) == k }) else { return nil }
        return Self.note(e)
    }

    public func learnedNote(replacementId id: String) -> String? { learned.first { $0.replacementId == id }.map(Self.note) }

    private static func note(_ e: LearnedEntry) -> String {
        let when = L10n.date(e.date, es: "d MMM", en: "MMM d")
        if let from = e.from { return L("dictionary.note.learnedFrom", when, from) }
        return L("dictionary.note.learned", when)
    }

    /// Quita una palabra aprendida (y su reemplazo): no se vuelve a aprender sola. Se puede deshacer.
    public func unlearnWord(_ word: String) {
        var got: Settings.Unlearned?
        if commit({ got = $0.unlearn(word: word) }) == nil, let u = got { pushUndo(.learned(u), L("dictionary.undo.unlearnedWord", word)) }
    }

    public func unlearnReplacement(id: String) {
        var got: Settings.Unlearned?
        let name = replacements.first { $0.id == id }?.original ?? ""
        if commit({ got = $0.unlearn(replacementId: id) }) == nil, let u = got { pushUndo(.learned(u), L("dictionary.undo.unlearnedReplacement", name)) }
    }

    public func isOutsideBias(_ word: String) -> Bool {
        guard let q = quota else { return false }
        let k = wordKey(word)
        return q.outside.contains { wordKey($0) == k }
    }

    /// Aviso de lectura de `settings.json` (3.5): posición y motivo, nunca el contenido.
    static func warning(for issue: SettingsIssue) -> String? {
        switch issue {
        case .replacementDropped(let index, let reason):
            let why: String
            switch reason {
            case "missing_id": why = L("dictionary.warn.reason.missingId")
            case "missing_original": why = L("dictionary.warn.reason.missingOriginal")
            case "missing_with": why = L("dictionary.warn.reason.missingWith")
            case "not_object": why = L("dictionary.warn.reason.notObject")
            default: why = L("dictionary.warn.reason.unknown")
            }
            return L("dictionary.warn.replacement", index + 1, why)
        case .vocabularyEntryDropped(let index):
            return L("dictionary.warn.word", index + 1)
        default: return nil
        }
    }

    // MARK: palabras

    /// Añade arriba. Devuelve el error si lo hay (la vista lo enseña junto al rótulo).
    @discardableResult
    public func addWord(_ raw: String) -> DictionaryError? {
        let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if word.isEmpty { return .emptyWord }
        if vocabulary.contains(where: { wordKey($0) == wordKey(word) }) { return .duplicate(word) }
        return commit { $0.vocabulary.insert(word, at: 0) }
    }

    /// Cambia una palabra en su sitio. Vacía = no cambia nada (como la maqueta); repetida = error.
    @discardableResult
    public func editWord(_ old: String, to raw: String) -> DictionaryError? {
        let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = vocabulary.firstIndex(of: old) else { return nil }
        if word.isEmpty || word == old { return nil }
        if vocabulary.enumerated().contains(where: { $0.offset != i && wordKey($0.element) == wordKey(word) }) { return .duplicate(word) }
        return commit { $0.vocabulary[i] = word }
    }

    public func deleteWord(_ word: String) {
        guard let i = vocabulary.firstIndex(of: word) else { return }
        if isLearned(word) { unlearnWord(word); return }          // lo aprendido se quita como aprendido: no vuelve solo
        if commit({ $0.vocabulary.remove(at: i) }) == nil { pushUndo(.word(word, index: i), L("dictionary.undo.deleted", word)) }
    }

    // MARK: reemplazos

    @discardableResult
    public func addReplacement(original raw: String, with rawWith: String) -> DictionaryError? {
        let original = raw.trimmingCharacters(in: .whitespacesAndNewlines), with = rawWith.trimmingCharacters(in: .whitespacesAndNewlines)
        if original.isEmpty { return .emptyOriginal }
        if with.isEmpty { return .emptyReplacement }
        if replacements.contains(where: { ReplacementApplier.key($0.original) == ReplacementApplier.key(original) }) { return .duplicate(original) }
        return commit { $0.replacements.insert(Replacement(original: original, with: with), at: 0) }
    }

    @discardableResult
    public func editReplacement(id: String, original raw: String, with rawWith: String) -> DictionaryError? {
        let original = raw.trimmingCharacters(in: .whitespacesAndNewlines), with = rawWith.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = replacements.firstIndex(where: { $0.id == id }) else { return nil }
        if original.isEmpty { return .emptyOriginal }
        if with.isEmpty { return .emptyReplacement }
        if replacements.enumerated().contains(where: { $0.offset != i && ReplacementApplier.key($0.element.original) == ReplacementApplier.key(original) }) {
            return .duplicate(original)
        }
        return commit { $0.replacements[i].original = original; $0.replacements[i].with = with }
    }

    public func deleteReplacement(id: String) {
        guard let i = replacements.firstIndex(where: { $0.id == id }) else { return }
        if isLearnedReplacement(id) { unlearnReplacement(id: id); return }
        let r = replacements[i]
        if commit({ $0.replacements.remove(at: i) }) == nil { pushUndo(.replacement(r, index: i), L("dictionary.undo.deleted", r.original)) }
    }

    // MARK: deshacer (⌘Z y la franja de 6 s)

    public var canUndo: Bool { !undoStack.isEmpty }

    /// Devuelve el error si lo borrado no se puede devolver porque su frase ya se repuso: entonces no se duplica, se avisa en la franja
    /// y lo borrado se conserva (como `VoiceShortcuts.undoDelete`).
    @discardableResult
    public func undo() -> DictionaryError? {
        guard let u = undoStack.popLast() else { return nil }
        switch u {
        case .word(let w, let i):
            if vocabulary.contains(where: { Spanish.fold($0) == Spanish.fold(w) }) { return refuseUndo(u, w) }
            _ = commit { $0.vocabulary.insert(w, at: min(i, $0.vocabulary.count)) }
            tab = .words
        case .replacement(let r, let i):
            if replacements.contains(where: { ReplacementApplier.key($0.original) == ReplacementApplier.key(r.original) }) { return refuseUndo(u, r.original) }
            _ = commit { $0.replacements.insert(r, at: min(i, $0.replacements.count)) }
            tab = .replacements
        case .learned(let u):
            _ = commit { $0.restore(u) }
            tab = u.word != nil ? .words : .replacements
        }
        dismissBanner()
        return nil
    }

    private func refuseUndo(_ u: Undo, _ text: String) -> DictionaryError {
        let e = DictionaryError.duplicate(text)
        pushUndo(u, e.message, onTop: false)       // Lo rechazado se queda al fondo; encima de los demás taparía los borrados anteriores
        return e
    }

    /// Clave de comparación de una palabra del Diccionario: la de siempre (sin mayúsculas ni acentos) y con el mismo apóstrofo que el aplicador:
    /// «dell’anno» (el campo de texto de macOS) y «dell'anno» (Whisper) son la misma palabra.
    private func wordKey(_ s: String) -> String { Spanish.fold(ReplacementApplier.canon(s)) }

    public func dismissBanner() { bannerWork?.cancel(); bannerWork = nil; undoMessage = nil }

    private func pushUndo(_ u: Undo, _ message: String, onTop: Bool = true) {
        if onTop { undoStack.append(u); if undoStack.count > 20 { undoStack.removeFirst() } } else { undoStack.insert(u, at: 0) }
        undoMessage = message
        bannerWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.undoMessage = nil }
        bannerWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + bannerSeconds, execute: w)
    }

    // MARK: escritura

    /// Guarda y vuelve a leer: lo que se enseña es siempre lo que quedó escrito.
    private func commit(_ change: (inout Settings) -> Void) -> DictionaryError? {
        do { try settings.update(change) } catch { reload(); return .saveFailed }
        reload()
        return nil
    }

    // MARK: cupo del sesgo

    /// Cálculo del cupo, síncrono (las pruebas lo llaman directo). `nil` si no hay motor para contar piezas.
    public func computeQuota() -> DictionaryQuota? {
        guard let countTokens, !vocabulary.isEmpty else { return nil }
        let terms = vocabulary
        guard let result = try? DictionaryBias.build(vocabulary: terms, historyURL: historyURL, maxTokens: maxTokens, countTokens: countTokens) else { return nil }
        let used = result.truncated ? ((try? countTokens(terms.joined(separator: ", "))) ?? result.tokens) : result.tokens
        return DictionaryQuota(used: used, limit: maxTokens, outside: result.dropped)
    }

    /// Calcula el cupo ahora mismo y lo publica (las capturas sin pantalla lo piden antes de dibujar, para que la página no cambie de forma a mitad).
    public func refreshQuotaNow() { quotaWork?.cancel(); quota = computeQuota() }

    private func scheduleQuota() {
        guard countTokens != nil else { quota = nil; return }
        quotaWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let q = self.computeQuota()
            DispatchQueue.main.async { self.quota = q }
        }
        quotaWork = w
        quotaQueue.asyncAfter(deadline: .now() + 0.4, execute: w)
    }
}
