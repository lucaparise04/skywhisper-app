import Foundation

/// «Lo que dijiste»: el texto crudo con las palabras que la limpieza quitó marcadas. Se compara por palabras normalizadas (sin
/// mayúsculas, acentos ni signos) con `CollectionDifference`; solo cuentan las que **desaparecen**, no las que cambian de puntuación.
public enum LibraryDiff {
    /// «La limpieza quitó 1.234 palabras.»: el recuento agrupa los miles en el idioma; con 0, «La limpieza no cambió nada.».
    public static func cleanedNote(removed: Int) -> String { removed == 0 ? L("library.cleaned.none") : Lcount("library.cleaned.n", removed) }

    public struct Token: Equatable, Sendable { public var text: String; public var removed: Bool }
    public struct Result: Equatable, Sendable {
        public var tokens: [Token]
        public var removedCount: Int
    }

    /// Los tramos para dibujar «Lo que dijiste»: las palabras quitadas seguidas forman UN tramo («o sea,» y no «o» «sea,» con cajas sueltas), y los
    /// espacios que separan tramos van dentro de los tramos sin marcar, para que la raya no toque la palabra de al lado.
    public static func runs(_ tokens: [Token]) -> [Token] {
        var groups: [Token] = []
        for t in tokens {
            if var last = groups.last, last.removed == t.removed { last.text += " " + t.text; groups[groups.count - 1] = last }
            else { groups.append(t) }
        }
        return groups.enumerated().map { i, g in
            guard !g.removed else { return g }
            return Token(text: (i > 0 ? " " : "") + g.text + (i < groups.count - 1 ? " " : ""), removed: false)
        }
    }

    static func normalize(_ w: String) -> String {
        let folded = w.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es"))
        return folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    public static func compare(raw: String, final: String) -> Result {
        let rawWords = raw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        // Solo entran a la comparación las palabras con letras o cifras; un signo suelto no cuenta como palabra quitada.
        let rawKeys = rawWords.enumerated().compactMap { i, w -> (Int, String)? in let n = normalize(w); return n.isEmpty ? nil : (i, n) }
        let finalKeys = final.split(whereSeparator: { $0.isWhitespace }).map { normalize(String($0)) }.filter { !$0.isEmpty }
        let diff = rawKeys.map(\.1).difference(from: finalKeys)    // de lo final a lo crudo: las «inserciones» son lo que se quitó
        var removedAt = Set<Int>()
        for change in diff { if case .insert(let offset, _, _) = change { removedAt.insert(rawKeys[offset].0) } }
        let tokens = rawWords.enumerated().map { Token(text: $1, removed: removedAt.contains($0)) }
        return Result(tokens: tokens, removedCount: removedAt.count)
    }
}
