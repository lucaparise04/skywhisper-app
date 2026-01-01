import Foundation

/// Medida: de un dictado con muletillas, repeticiones y arranques en falso, ¿cuántas quitó la limpieza y cuánto contenido añadió?
///
/// Cada línea del banco trae el texto «sucio» y su versión limpia de referencia (inventadas). Las muletillas de la línea son las palabras que
/// sobran en el sucio respecto de la limpia (diferencia de multiconjuntos de palabras normalizadas). Una muletilla cuenta como **quitada** si la
/// salida tiene menos apariciones de esa palabra que el sucio, hasta el número de veces que la palabra era muletilla (si «si» aparece dos veces
/// en el sucio y una era repetición, basta con que la salida tenga una).
public enum FillerScore {
    public struct Result: Equatable, Sendable {
        public var fillers: Int            // muletillas de la línea
        public var removed: Int            // cuántas quitó la salida
        public var newContent: [String]    // palabras de contenido nuevas (misma definición que 2.2: `CleanupGuard.newContentWords`)
        public var newAnyWord: Int         // cualquier palabra de la salida que no está en el sucio (informativo; más estricto que `newContent`)
        public var keptMatch: Double       // coincidencia de la salida con la referencia limpia (que no se haya perdido contenido)
    }

    public static func fillers(dirty: String, clean: String) -> [String: Int] {
        var diff = count(WordMatch.normalize(dirty))
        for (w, k) in count(WordMatch.normalize(clean)) { diff[w] = (diff[w] ?? 0) - k }
        return diff.filter { $0.value > 0 }
    }

    public static func evaluate(dirty: String, clean: String, output: String, guardian: CleanupGuard = CleanupGuard()) -> Result {
        let fl = fillers(dirty: dirty, clean: clean)
        let inDirty = count(WordMatch.normalize(dirty)), inOut = count(WordMatch.normalize(output))
        var removed = 0
        for (w, k) in fl { removed += min(k, max(0, (inDirty[w] ?? 0) - (inOut[w] ?? 0))) }
        let known = Set(inDirty.keys)
        let any = WordMatch.normalize(output).filter { !known.contains($0) }.count
        return Result(fillers: fl.values.reduce(0, +), removed: removed,
                      newContent: guardian.newContentWords(input: dirty, output: output), newAnyWord: any,
                      keptMatch: WordMatch.score(reference: clean, hypothesis: output))
    }

    private static func count(_ words: [String]) -> [String: Int] {
        var c: [String: Int] = [:]
        for w in words { c[w, default: 0] += 1 }
        return c
    }
}
