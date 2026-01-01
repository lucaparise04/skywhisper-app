import Foundation

/// Las palabras corrientes que el usuario dice mucho (sacadas de su propio historial), para dos cosas:
///  · el corrector de nombres no manda un trozo raro a un nombre cuando se parece **más** a una de estas palabras («Skiil» y «esquil» son
///    «skill» mal oídas, no «Skool»; «proxys» es «proxy» en plural, no «Praxus»);
///  · el detector de la segunda escucha no desconfía de una palabra que el usuario dice a diario.
/// Solo entran palabras que el corrector ortográfico del sistema da por buenas en minúsculas: nunca un nombre ni una mala transcripción.
public final class FrequentWords: @unchecked Sendable {
    public let count: Int
    private let keys: Set<String>
    private let bySize: [Int: [[Character]]]

    /// `words` ya filtradas (frecuentes y corrientes). Se guardan por su clave de oído (`NameSound.key`).
    public init(words: [String]) {
        var ks = Set<String>(), by: [Int: [[Character]]] = [:]
        for w in words {
            let k = NameSound.key(w)
            guard k.count >= 3, k.contains(where: { $0.isLetter }), ks.insert(k).inserted else { continue }
            let s = NameSound.sound(k)
            by[s.count, default: []].append(s)
        }
        keys = ks; bySize = by; count = ks.count
    }

    /// Cuenta las palabras de `texts` (los dictados reales) y se queda con las que salen al menos `minCount` veces y son corrientes.
    public static func build(from texts: [String], lexicon: WordLexicon, minCount: Int = 4) -> FrequentWords {
        var counts: [String: Int] = [:]
        for t in texts {
            for w in WordMatch.normalize(t) where w.count >= 3 && !w.contains(where: { $0.isNumber }) { counts[w, default: 0] += 1 }
        }
        return FrequentWords(words: counts.filter { $0.value >= minCount }.keys.filter { lexicon.isOrdinaryWord($0) })
    }

    /// ¿La clave es una palabra frecuente, o su plural regular («proxy» → «proxys», «proxies» no hace falta: ya es palabra)?
    public func isKnownForm(_ key: String) -> Bool {
        if keys.contains(key) { return true }
        if key.hasSuffix("s"), keys.contains(String(key.dropLast())) { return true }
        if key.hasSuffix("es"), keys.contains(String(key.dropLast(2))) { return true }
        return false
    }

    /// ¿Hay una palabra frecuente (distinta de la propia clave) a menos distancia de oído que `d`? Solo se llama cuando ya hay un candidato.
    public func hasCloser(than d: Double, to sound: [Character]) -> Bool {
        guard d > 0 else { return false }
        for size in max(1, sound.count - 2)...(sound.count + 2) {
            for s in bySize[size] ?? [] where NameSound.distance(sound, s, cap: d) < d { return true }
        }
        return false
    }
}
