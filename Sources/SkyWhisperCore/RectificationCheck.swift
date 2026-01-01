import Foundation

/// Comprobación en código de que la limpieza con modelo solo quitó **la parte rectificada**: cuando el texto trae una marca de
/// rectificación («no», «perdón», «mejor», «quiero decir»…) el modelo puede acortar la frase, y la guarda general (`CleanupGuard`) la
/// rechazaría por recortada. Esta comprobación la deja pasar solo si las palabras quitadas (salvo muletillas y repeticiones) forman
/// **un único bloque que termina en una marca** y no hay palabras nuevas ni cambiadas.
public enum RectificationCheck {
    private static let fillers: Set<String> = ["eh", "ehm", "em", "mmm", "mm", "hmm", "uh", "um", "uhm", "este", "pues", "bueno", "eeh", "ehh",
                                               "allora", "cioe", "boh", "like"]
    private static let fillerPairs: [(String, String)] = [("o", "sea"), ("a", "ver"), ("you", "know"), ("sai", "e")]

    public static func containsMarker(_ text: String) -> Bool { !SelfCorrector.markerPositions(in: text).isEmpty }

    public static func onlyRectifiedRemoved(input: String, output: String) -> Bool {
        let inWords = WordMatch.normalize(input).map { NameSound.key($0) }
        let ops = WordMatch.align(reference: input, hypothesis: output)
        var idx = 0
        var missing: [Int] = []
        for op in ops {
            switch op {
            case .same: idx += 1
            case .substituted(let r, let h):
                if !CleanupGuard.related(NameSound.key(r), NameSound.key(h)) { return false }
                idx += 1
            case .missing: missing.append(idx); idx += 1
            case .extra: return false
            }
        }
        // Lo quitado que no es muletilla ni repetición.
        let real = missing.filter { i in
            let w = inWords[i]
            if fillers.contains(w) { return false }
            if i > 0, inWords[i - 1] == w { return false }
            if i + 1 < inWords.count, inWords[i + 1] == w { return false }
            for (a, b) in fillerPairs where (w == a && i + 1 < inWords.count && inWords[i + 1] == b) || (w == b && i > 0 && inWords[i - 1] == a) { return false }
            return true
        }
        if real.isEmpty { return true }
        // Un solo bloque: entre dos palabras quitadas solo puede haber otras quitadas (muletillas incluidas).
        guard let lo = real.first, let hi = real.last else { return true }
        let gone = Set(missing)
        for i in lo...hi where !gone.contains(i) { return false }
        // Lo quitado termina en la marca: se va lo rectificado y su marca, nunca lo que viene después (la versión final).
        return SelfCorrector.markerPositions(in: input).contains(hi)
    }
}
