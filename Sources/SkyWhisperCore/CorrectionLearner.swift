import Foundation

/// Una cosa que enseña una corrección: la forma que salió mal y la que el usuario dejó bien.
public struct Lesson: Equatable, Sendable {
    public var from: String
    public var to: String
    public init(from: String, to: String) { self.from = from; self.to = to }
}

/// Decide qué es una corrección que enseña. Compara lo que se pegó con lo que el usuario dejó y saca las palabras sustituidas.
///
/// Solo enseña un cambio si cumple las cuatro a la vez:
///  1. **Es una sustitución** de 1 a 3 palabras por 1 a 3 palabras, en medio de un texto que por lo demás sigue igual (se alinea palabra a
///     palabra; mayúsculas, tildes y puntuación no cuentan como cambio). Reescribir la frase, borrar, añadir o cambiar de idea no enseña.
///  2. **La nueva es un nombre o un término:** alguna de sus palabras no existe en castellano, italiano ni inglés (`WordLexicon`), o lleva
///     mayúsculas propias («BrisaMontes», «iPhone»).
///  3. **Se parece a la vieja** en letras o en sonido (`NameSound`): el reconocedor oyó mal; el usuario no escribió otra cosa.
///  4. **Sin cifras:** un cambio de número u hora no es un nombre.
/// Como mucho `maxLessons` por corrección; si más de la mitad del texto cambió (o no queda ni una palabra igual), no enseña nada.
public enum CorrectionLearner {
    public struct Config: Sendable {
        public var maxLessons = 4
        /// Palabras que puede tener cada lado de una sustitución.
        public var maxSpan = 3
        /// `false` solo para el control negativo del banco (sin esta regla aprende nombres que no se parecen a lo oído).
        public var requireSimilarity = true
        /// Textos más largos no se comparan (no es una corrección de un nombre).
        public var maxTokens = 1500
        public init() {}
    }

    struct Tok { let start: Int; let end: Int; let text: String; let key: String }

    public static func lessons(pasted: String, corrected: String, lexicon: WordLexicon, config: Config = Config()) -> [Lesson] {
        let a = Array(pasted), b = Array(corrected)
        let ta = tokenize(a), tb = tokenize(b)
        guard !ta.isEmpty, !tb.isEmpty, ta.count <= config.maxTokens, tb.count <= config.maxTokens else { return [] }

        let blocks = align(ta, tb)
        // Una mayúscula o una tilde corregida no es reescribir: solo cuentan los tramos con palabras distintas.
        let real = blocks.filter { !$0.isSameWords }
        let matched = ta.count - real.reduce(0) { $0 + $1.old.count }
        // Reescribió la frase si no queda ni una palabra igual o si hay demasiados tramos distintos…
        guard matched > 0, real.count < 6 else { return [] }

        var found: [Lesson] = []
        var unexplained = 0
        for block in blocks {
            if let l = lesson(block, a, b, lexicon, config) { if !found.contains(l) { found.append(l) } }
            else if !block.isSameWords { unexplained += block.old.count }
        }
        // …o si cambió mucho más de lo que se explica por nombres corregidos (más de la mitad, con un mínimo de 3 para las frases cortas):
        // entonces un acierto suelto sería casualidad. Corregir 3 nombres a la vez sí enseña: todo lo que cambió son lecciones.
        guard unexplained <= max(3, ta.count / 2) else { return [] }
        return Array(found.prefix(config.maxLessons))
    }

    // MARK: alineación

    /// Un tramo que cambió: las palabras de antes y las de ahora (una de las dos puede estar vacía).
    struct Block {
        var old: [Tok]; var new: [Tok]
        /// Las mismas palabras escritas distinto (solo caja o tilde).
        var isSameWords: Bool { old.count == 1 && new.count == 1 && old[0].key == new[0].key }
    }

    /// Alinea por palabras (la clave ignora mayúsculas y tildes) con la subsecuencia común más larga y agrupa lo que no coincide.
    /// Un par que coincide pero se escribe distinto («skool» → «Skool») sale como un tramo de una palabra por lado.
    static func align(_ a: [Tok], _ b: [Tok]) -> [Block] {
        let n = a.count, m = b.count
        var d = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        if n > 0, m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    d[i][j] = a[i].key == b[j].key ? d[i + 1][j + 1] + 1 : max(d[i + 1][j], d[i][j + 1])
                }
            }
        }
        var blocks: [Block] = [], cur = Block(old: [], new: [])
        func flush() { if !cur.old.isEmpty || !cur.new.isEmpty { blocks.append(cur); cur = Block(old: [], new: []) } }
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[i].key == b[j].key {
                flush()
                if a[i].text != b[j].text { blocks.append(Block(old: [a[i]], new: [b[j]])) }
                i += 1; j += 1
            } else if j >= m || (i < n && d[i + 1][j] >= d[i][j + 1]) { cur.old.append(a[i]); i += 1 }
            else { cur.new.append(b[j]); j += 1 }
        }
        flush()
        return blocks.filter { !($0.old.isEmpty && $0.new.isEmpty) }
    }

    // MARK: una sustitución

    private static func lesson(_ blk: Block, _ a: [Character], _ b: [Character], _ lexicon: WordLexicon, _ c: Config) -> Lesson? {
        guard (1...c.maxSpan).contains(blk.old.count), (1...c.maxSpan).contains(blk.new.count) else { return nil }
        guard !(blk.old + blk.new).contains(where: { hasDigit($0.text) }) else { return nil }       // regla 4
        let oldKey = blk.old.map(\.key).joined(), newKey = blk.new.map(\.key).joined()
        guard oldKey.count >= 2, newKey.count >= 3 else { return nil }
        let newWords = blk.new.map(\.text)

        let mixed = newWords.contains(where: hasOwnCaps)
        if oldKey == newKey {
            // Mismas letras: solo cambia la caja, la tilde o los espacios. Enseña si es un nombre con mayúsculas propias («BrisaMontes»),
            // o si junta o separa palabras («Deep Seek» → «Deepseek») y lo nuevo no es una palabra corriente.
            let sameCount = blk.old.count == blk.new.count
            if sameCount ? !mixed : !(mixed || !newWords.allSatisfy { exists($0, lexicon) }) { return nil }
        } else {
            // Regla 2: un nombre o término.
            guard mixed || !newWords.allSatisfy({ exists($0, lexicon) }) else { return nil }
            // Regla 3: se parece en letras o en sonido.
            if c.requireSimilarity, !similar(oldKey, newKey) { return nil }
        }
        let from = String(a[blk.old[0].start..<blk.old[blk.old.count - 1].end])
        let to = String(b[blk.new[0].start..<blk.new[blk.new.count - 1].end])
        guard from != to else { return nil }
        return Lesson(from: from, to: to)
    }

    static func hasDigit(_ w: String) -> Bool { w.contains(where: \.isNumber) }

    /// Mayúscula en medio de la palabra y minúsculas también: «BrisaMontes», «iPhone», «DeepSeek» (no «SQL» ni «Marta»).
    static func hasOwnCaps(_ w: String) -> Bool {
        let cs = Array(w)
        return cs.dropFirst().contains(where: \.isUppercase) && cs.contains(where: \.isLowercase)
    }

    /// ¿Se parecen en letras o en sonido? Letras: distancia de edición ≤ el 40 % de la palabra más larga. Sonido: distancia de oído
    /// (`NameSound`) ≤ el 35 %. Siempre con al menos 1 de margen.
    static func similar(_ x: String, _ y: String) -> Bool {
        let longest = Double(max(x.count, y.count))
        if Double(levenshtein(Array(x), Array(y))) <= max(1, (0.4 * longest).rounded(.down)) { return true }
        return NameSound.distance(NameSound.sound(x), NameSound.sound(y), cap: 20) <= max(1, 0.35 * longest)
    }

    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i]
            for j in 1...b.count { cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))) }
            prev = cur
        }
        return prev[b.count]
    }

    static func tokenize(_ chars: [Character]) -> [Tok] {
        var toks: [Tok] = [], i = 0
        while i < chars.count {
            if chars[i].isLetter || chars[i].isNumber {
                var j = i
                while j < chars.count, chars[j].isLetter || chars[j].isNumber { j += 1 }
                let text = String(chars[i..<j])
                toks.append(Tok(start: i, end: j, text: text, key: NameSound.key(text)))
                i = j
            } else { i += 1 }
        }
        return toks.filter { !$0.key.isEmpty }
    }
}

/// Un léxico que además distingue **palabra de diccionario** de **nombre propio conocido**. `isCommonWord` (el del corrector de nombres) da
/// por buenos también los nombres propios que el corrector del sistema acepta con inicial mayúscula («Scalas», «Kubernetes», «Zoltan»):
/// para no tocar nunca una palabra que existe, eso es lo prudente. Para **aprender** hace falta lo contrario: «Kubernetes» no es una
/// palabra de ningún diccionario, es justo lo que hay que enseñar. `isDictionaryWord` solo da `true` si la forma en minúsculas es una
/// palabra de castellano, italiano o inglés. Un léxico que no lo implementa (las pruebas con una lista) usa `isCommonWord`.
public protocol DictionaryLexicon: WordLexicon {
    func isDictionaryWord(_ word: String) -> Bool
}

extension CorrectionLearner {
    /// «¿Existe esta palabra?» a efectos de aprender.
    static func exists(_ word: String, _ lexicon: WordLexicon) -> Bool {
        (lexicon as? DictionaryLexicon)?.isDictionaryWord(word) ?? lexicon.isCommonWord(word)
    }
}
