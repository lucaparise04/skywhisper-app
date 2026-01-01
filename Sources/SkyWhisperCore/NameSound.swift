import Foundation

/// Cómo suena una palabra y cuánto se parece a otra: la mitad «oído» del corrector de nombres.
///
/// Dos piezas, ambas propias y sin red: `key` (minúsculas, sin tildes ni signos) y `sound` (esa clave con las grafías que suenan igual
/// fundidas: «ph»→f, «c» suave→s, «z»→s, «v»→b, «y»→i, «h» muda, dobles letras en una…). La distancia es de edición con coste
/// reducido para las confusiones típicas de un reconocedor de voz (vocal por vocal, b/p, d/t, g/k, m/n).
public enum NameSound {
    /// Minúsculas, sin tildes y solo letras y cifras.
    public static func key(_ s: String) -> String {
        let f = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return String(f.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    static let vowels: Set<Character> = ["a", "e", "i", "o", "u"]

    public static func sound(_ key: String) -> [Character] {
        var c = Array(key)
        // «Estripe» por «Stripe»: la «e» de apoyo ante «s» + consonante no cuenta (la pone el oído hispanohablante).
        if c.count > 3, c[0] == "e", c[1] == "s", !vowels.contains(c[2]) { c.removeFirst() }
        var out: [Character] = []
        var i = 0
        func push(_ ch: Character) { if out.last != ch { out.append(ch) } }
        while i < c.count {
            let ch = c[i], next: Character? = i + 1 < c.count ? c[i + 1] : nil
            switch ch {
            case "p" where next == "h": push("f"); i += 2; continue
            case "c" where next == "k": push("k"); i += 2; continue
            case "q": push("k"); i += (next == "u" ? 2 : 1); continue
            case "c": push(next == "e" || next == "i" ? "s" : "k")
            case "z": push("s")
            case "v": push("b")
            case "y": push("i")
            case "h": break                                   // muda (o casi): no suena
            case "x": push("k"); push("s")
            default: push(ch)
            }
            i += 1
        }
        return out
    }

    private static let voicing: [Set<Character>] = [["b", "p"], ["d", "t"], ["g", "k"], ["m", "n"]]

    @inline(__always) static func sub(_ a: Character, _ b: Character) -> Double {
        if a == b { return 0 }
        if vowels.contains(a), vowels.contains(b) { return 0.6 }
        for pair in voicing where pair.contains(a) && pair.contains(b) { return 0.5 }
        return 1
    }
    @inline(__always) static func indel(_ a: Character) -> Double { vowels.contains(a) ? 0.8 : 1 }

    /// Distancia de edición ponderada (con transposición). Devuelve `cap` si es mayor o igual (corta pronto).
    public static func distance(_ a: [Character], _ b: [Character], cap: Double) -> Double {
        if a.isEmpty || b.isEmpty { return min(cap, Double(max(a.count, b.count))) }
        var prev2 = [Double](repeating: 0, count: b.count + 1)
        var prev = [Double](repeating: 0, count: b.count + 1)
        var cur = [Double](repeating: 0, count: b.count + 1)
        for j in 1...b.count { prev[j] = prev[j - 1] + indel(b[j - 1]) }
        for i in 1...a.count {
            cur[0] = prev[0] + indel(a[i - 1])
            var rowMin = cur[0]
            for j in 1...b.count {
                var d = min(prev[j] + indel(a[i - 1]), cur[j - 1] + indel(b[j - 1]), prev[j - 1] + sub(a[i - 1], b[j - 1]))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { d = min(d, prev2[j - 2] + 1) }
                cur[j] = d
                if d < rowMin { rowMin = d }
            }
            if rowMin >= cap { return cap }
            swap(&prev2, &prev); swap(&prev, &cur)
        }
        return min(cap, prev[b.count])
    }
}
