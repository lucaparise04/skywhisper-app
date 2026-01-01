import AppKit
import SkyWhisperCore

/// «¿Existe esta palabra en castellano, italiano o inglés?» con el corrector ortográfico del sistema (`NSSpellChecker`, local, sin red).
/// Una palabra vale si alguno de los tres idiomas la da por buena tal cual, en minúsculas o con inicial mayúscula. Cada respuesta se guarda
/// (el segundo dictado no vuelve a preguntar) y las consultas van de una en una: el corrector no es de uso concurrente.
public final class SpellLexicon: DictionaryLexicon, @unchecked Sendable {
    public static let languages = ["es", "it", "en", "en_GB"]
    private let lock = NSLock()
    private var cache: [String: Bool] = [:]
    private var dictionaryCache: [String: Bool] = [:]
    private let tag = NSSpellChecker.uniqueSpellDocumentTag()

    public init() {}

    public func isCommonWord(_ word: String) -> Bool { check(word, variants: [word, word.lowercased(), word.capitalized], key: "c:" + word) }

    /// Solo en minúsculas: «skill» sí; «LinkedIn», «Marl» no (son nombres que el corrector conoce con su mayúscula).
    public func isOrdinaryWord(_ word: String) -> Bool { check(word, variants: [word.lowercased()], key: "o:" + word) }

    private func check(_ word: String, variants: [String], key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[key] { return c }
        let checker = NSSpellChecker.shared
        var known = false
        search: for v in Set(variants) {
            for l in Self.languages where
                checker.checkSpelling(of: v, startingAt: 0, language: l, wrap: false, inSpellDocumentWithTag: tag, wordCount: nil).location == NSNotFound {
                known = true; break search
            }
        }
        cache[key] = known
        return known
    }

    /// Para aprender: ¿es una palabra de diccionario? Solo vale la forma en minúsculas: los nombres propios que el corrector acepta
    /// únicamente con inicial mayúscula («Kubernetes», «Calderoli») no cuentan como palabras. Misma cerradura que `isCommonWord`.
    public func isDictionaryWord(_ word: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let key = word.lowercased()
        if let c = dictionaryCache[key] { return c }
        let checker = NSSpellChecker.shared
        let known = Self.languages.contains {
            checker.checkSpelling(of: key, startingAt: 0, language: $0, wrap: false, inSpellDocumentWithTag: tag, wordCount: nil).location == NSNotFound
        }
        dictionaryCache[key] = known
        return known
    }

    /// Carga los diccionarios ahora (la primera consulta de cada idioma tarda decenas de ms) para que el primer dictado no la pague.
    public func warmUp() { for w in ["hola", "ciao", "hello", "skywhisper"] { _ = isCommonWord(w); _ = isOrdinaryWord(w) } }
}
