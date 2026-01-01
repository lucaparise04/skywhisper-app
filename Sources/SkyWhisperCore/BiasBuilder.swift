import Foundation

/// Resultado de armar el sesgo de vocabulario (texto inicial del modelo).
public struct BiasResult: Equatable, Sendable {
    public var text: String
    public var kept: [String]
    public var dropped: [String]
    public var tokens: Int
    public var maxTokens: Int
    /// Hubo que recortar: se anota (log y reporte), nunca en silencio.
    public var truncated: Bool { !dropped.isEmpty }
}

/// Arma el sesgo de vocabulario (términos unidos con «, ») respetando el tope del modelo.
///
/// Whisper conserva solo los últimos `n_ctx/2 − 1 = 223` tokens del texto inicial y recorta **por delante**
/// (`mlx_whisper/decoding.py:502`): un vocabulario largo perdería sus primeros términos sin avisar. Aquí, si no cabe, se
/// quitan los términos MENOS frecuentes (frecuencia de aparición en el historial) hasta que quepa, conservando el orden
/// original de los que quedan, y se devuelve la lista de lo quitado para anotarlo.
public enum BiasBuilder {
    public static let defaultMaxTokens = 223

    public static func build(vocabulary: [String], frequencies: [String: Int] = [:], maxTokens: Int = defaultMaxTokens,
                             countTokens: (String) throws -> Int) rethrows -> BiasResult {
        // Sin vacíos ni repetidos (sin distinguir mayúsculas ni espacios laterales); gana la primera grafía.
        var seen = Set<String>(), terms: [String] = []
        for raw in vocabulary {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty || !seen.insert(t.lowercased()).inserted { continue }
            terms.append(t)
        }
        func join(_ idx: [Int]) -> String { idx.map { terms[$0] }.joined(separator: ", ") }
        let all = Array(terms.indices)
        let full = try countTokens(join(all))
        if full <= maxTokens || terms.isEmpty {
            return BiasResult(text: join(all), kept: terms, dropped: [], tokens: full, maxTokens: maxTokens)
        }
        // Por frecuencia descendente (empate: el que iba antes en la lista).
        let ranked = all.sorted { a, b in
            let fa = frequencies[terms[a].lowercased()] ?? 0, fb = frequencies[terms[b].lowercased()] ?? 0
            return fa != fb ? fa > fb : a < b
        }
        func candidate(_ k: Int) -> [Int] { Array(ranked.prefix(k)).sorted() }   // los k más frecuentes, en su orden original
        var lo = 0, hi = terms.count - 1          // mayor k que cabe: lo siempre cabe (0 términos), hi + 1 = todos no caben
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if try countTokens(join(candidate(mid))) <= maxTokens { lo = mid } else { hi = mid - 1 }
        }
        let keptIdx = candidate(lo)
        let keptSet = Set(keptIdx)
        let tokens = lo == 0 ? 0 : try countTokens(join(keptIdx))
        return BiasResult(text: join(keptIdx), kept: keptIdx.map { terms[$0] },
                          dropped: all.filter { !keptSet.contains($0) }.map { terms[$0] }, tokens: tokens, maxTokens: maxTokens)
    }
}
