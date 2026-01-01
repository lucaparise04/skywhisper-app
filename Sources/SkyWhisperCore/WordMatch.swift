import Foundation

/// Coincidencia de palabras = 1 − WER sobre texto normalizado, acotada a [0, 1]. La misma del banco de pruebas
/// (`bench/lib.py`): minúsculas, sin puntuación, conserva tildes y dígitos.
public enum WordMatch {
    public static func normalize(_ text: String) -> [String] {
        let folded = text.precomposedStringWithCanonicalMapping.lowercased()
        var out = ""
        out.reserveCapacity(folded.count)
        for ch in folded.unicodeScalars {
            // \w de Python: letras, dígitos y «_»; `_` se trata como separador igual que en el banco.
            if CharacterSet.letters.contains(ch) || CharacterSet.decimalDigits.contains(ch)
                || CharacterSet.nonBaseCharacters.contains(ch) {
                out.unicodeScalars.append(ch)
            } else {
                out.append(" ")
            }
        }
        return out.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).map(String.init)
    }

    static func editDistance(_ a: [String], _ b: [String]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var cur = [i + 1]
            for (j, y) in b.enumerated() {
                cur.append(min(prev[j + 1] + 1, cur[j] + 1, prev[j] + (x == y ? 0 : 1)))
            }
            prev = cur
        }
        return prev[b.count]
    }

    /// `reference` = texto de referencia (el texto de referencia del historial); `hypothesis` = lo que dio el motor.
    public static func score(reference: String, hypothesis: String) -> Double {
        let r = normalize(reference), h = normalize(hypothesis)
        if r.isEmpty { return h.isEmpty ? 1 : 0 }
        return max(0, 1 - Double(editDistance(r, h)) / Double(r.count))
    }

    // MARK: alineación (informe de diferencias de la fase 3)

    public enum Op: Equatable, Sendable {
        case same(String)
        case substituted(reference: String, hypothesis: String)
        case missing(String)        // está en la referencia y el motor no lo dijo
        case extra(String)          // el motor lo dijo y no está en la referencia
    }

    /// Alinea palabra a palabra (mismas palabras normalizadas que `score`): el número de operaciones que no son `.same`
    /// es exactamente la distancia de edición de `score`.
    public static func align(reference: String, hypothesis: String) -> [Op] {
        let a = normalize(reference), b = normalize(hypothesis)
        var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        if !a.isEmpty && !b.isEmpty {
            for i in 1...a.count { for j in 1...b.count {
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            } }
        }
        var ops: [Op] = [], i = a.count, j = b.count
        while i > 0 || j > 0 {
            if i > 0, j > 0, d[i][j] == d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1) {
                ops.append(a[i - 1] == b[j - 1] ? .same(a[i - 1]) : .substituted(reference: a[i - 1], hypothesis: b[j - 1])); i -= 1; j -= 1
            } else if i > 0, d[i][j] == d[i - 1][j] + 1 { ops.append(.missing(a[i - 1])); i -= 1 }
            else { ops.append(.extra(b[j - 1])); j -= 1 }
        }
        return ops.reversed()
    }
}
