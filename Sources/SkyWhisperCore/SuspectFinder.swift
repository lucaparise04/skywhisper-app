import Foundation

/// Un trozo del dictado que suena a un nombre conocido, o que no es una palabra, y que la segunda escucha puede confirmar.
public struct SuspectSpan: Equatable, Sendable {
    /// Rango de palabras `[start, end)` del dictado y su texto tal como está escrito.
    public var start: Int
    public var end: Int
    public var from: String
    /// Los nombres que podría ser, el más cercano primero.
    public var candidates: [String]
    /// Distancia de oído al primero.
    public var distance: Double
    /// El trozo lleva alguna palabra que no existe (más desconfianza); si no, son palabras corrientes que suenan como un nombre.
    public var nonWord: Bool
    /// Las letras ya coinciden con el nombre y solo falla la forma («SalesForce», «re-tool»): hay que confirmar la forma, no las letras.
    public var form = false
    /// Las palabras que no existen dentro del trozo (rango de palabras del dictado): lo que la segunda escucha tiene que cambiar sí o sí.
    public var core: Range<Int>? = nil
}

/// Una palabra del dictado con su posición en el texto.
struct SLToken: Equatable {
    var start: Int
    var end: Int
    var text: String
    var folded: String
}

enum SLTokens {
    /// Palabras (letras y cifras) con sus posiciones en `chars`.
    static func tokenize(_ chars: [Character]) -> [SLToken] {
        var toks: [SLToken] = [], i = 0
        while i < chars.count {
            if chars[i].isLetter || chars[i].isNumber {
                var j = i
                while j < chars.count, chars[j].isLetter || chars[j].isNumber { j += 1 }
                let text = String(chars[i..<j])
                toks.append(SLToken(start: i, end: j, text: text, folded: NameSound.key(text)))
                i = j
            } else { i += 1 }
        }
        return toks
    }
}

/// El detector de la segunda escucha: **más suelto** que `NameCorrector`. Busca, en el texto ya transcrito, trozos de 1 a 3 palabras que
/// suenan como un nombre del diccionario o la lista base aunque lo que se oyó no sea una palabra («su pavase» → Supabase, «Tayuskal» →
/// Tailscale), y también palabras corrientes que suenan casi igual que un nombre («versal» ↔ Vercel). No cambia nada: solo propone qué nombres
/// merece la pena volver a escuchar. Quien decide es la segunda escucha (`SecondListener`).
public final class SuspectFinder: @unchecked Sendable {
    public struct Config: Sendable {
        public var maxWindow = 3
        /// Letras mínimas del nombre (sin espacios ni signos) y del trozo.
        public var minLetters = 5
        public var minWindowLetters = 4
        /// Trozos con alguna palabra que no existe: distancia máxima `min(tope, parte × letras del nombre)`.
        public var looseCap = 2.0
        public var looseShare = 0.30
        /// Trozos de palabras corrientes: mucho más estricto (si no, casi todo dictado dispararía la segunda escucha).
        public var weakCap = 0.8
        public var weakShare = 0.12
        /// Apagado de fábrica (medido, 16-dic-2026): con trozos de palabras corrientes activados, el motor, con la pista «Hablamos de Telegram.»,
        /// escribió «Telegram» y «Gemini» sobre «telegrama» y «Géminis» dichas de verdad, y la comprobación del resto de la frase las dejó pasar
        /// (2 de 40 frases seguras). Una palabra que existe no se ofrece nunca a la segunda escucha.
        public var weakEnabled = false
        /// «Palabra que no existe» = no sale en el diccionario **en minúsculas** (así «Vitus» o «Roku», que el corrector acepta como nombres propios,
        /// también cuentan). Con `false`, solo lo que el corrector no acepta de ninguna forma.
        public var properNounsAreRare = true
        /// Confirmar también la forma de un nombre cuyas letras ya coinciden («SalesForce» → Salesforce). Con un nombre que es una palabra
        /// corriente («cursor», «intercom») solo si `formOrdinary`: es el caso más peligroso, porque la palabra existe de verdad.
        public var formEnabled = true
        public var formOrdinary = false
        public var maxSpans = 3
        /// Un trozo corto con el mismo candidato gana al largo si no está más lejos que esto (el largo solo añadía una palabra suelta).
        public var shortWins = 0.5
        public var maxCandidatesPerSpan = 3
        public var maxTokens = 400
        /// Cuánto cuesta no acertar la primera letra: se admite que falte (Rafana ↔ Grafana) con este recargo.
        public var firstLetterPenalty = 0.9
        public init() {}
    }

    struct Cand {
        let text: String
        let key: String
        let sound: [Character]
        let isBase: Bool
        let ordinary: Bool
    }
    private struct Match { let cand: Int; let d: Double }
    private struct Eval { let matches: [Match]; let nonWord: Bool; let core: Range<Int>? }

    public let config: Config
    private let lexicon: WordLexicon
    private let exceptions: Set<String>
    private let frequent: FrequentWords?
    private let cands: [Cand]
    private let keys: Set<String>
    private let byKey: [String: Int]
    private let buckets: [Int: [Int]]
    private let lock = NSLock()
    private var evalCache: [String: Eval] = [:]
    private var commonCache: [String: Bool] = [:]
    private var ordinaryCache: [String: Bool] = [:]
    public let candidateCount: Int

    public init(terms: [String], baseTerms: [String] = [], exceptions: [String] = [], lexicon: WordLexicon,
                config: Config = Config(), frequent: FrequentWords? = nil) {
        self.config = config; self.lexicon = lexicon; self.frequent = frequent
        self.exceptions = Set(exceptions.map { NameCorrector.heardKey($0) }.filter { !$0.isEmpty })
        var seen = Set<String>(), list: [Cand] = [], ks = Set<String>(), bk: [String: Int] = [:]
        for (raw, isBase) in terms.map({ ($0, false) }) + baseTerms.map({ ($0, true) }) {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, t.count <= 40, seen.insert(t).inserted else { continue }
            let key = SLTokens.tokenize(Array(t)).map(\.folded).joined()
            guard key.contains(where: { $0.isLetter }), ks.insert(key).inserted else { continue }
            bk[key] = list.count
            list.append(Cand(text: t, key: key, sound: NameSound.sound(key), isBase: isBase,
                             ordinary: !key.contains(where: { $0.isNumber }) && lexicon.isOrdinaryWord(t)))
        }
        cands = list; keys = ks; byKey = bk; candidateCount = list.count
        var b: [Int: [Int]] = [:]
        for (i, c) in list.enumerated() where c.key.count >= config.minLetters { b[c.key.count, default: []].append(i) }
        buckets = b
    }

    // MARK: API

    /// Los trozos sospechosos del dictado, sin solaparse, los más claros primero (como mucho `maxSpans`).
    public func find(in text: String) -> [SuspectSpan] {
        let chars = Array(text)
        let toks = SLTokens.tokenize(chars)
        guard !toks.isEmpty, toks.count <= config.maxTokens else { return [] }
        var all: [SuspectSpan] = []
        var blocked: [Range<Int>] = []                       // trozos que el usuario pidió no corregir («No corregir esto»)
        for i in toks.indices {
            for len in 1...min(config.maxWindow, toks.count - i) {
                let ws = Array(toks[i..<(i + len)])
                guard window(ws, chars) else { continue }
                let heard = ws.map(\.folded).joined(separator: " ")
                if exceptions.contains(heard) { blocked.append(i..<(i + len)); continue }
                let written = String(chars[ws[0].start..<ws[len - 1].end])
                let key = ws.map(\.folded).joined()
                if let ci = byKey[key] {
                    // Las letras ya coinciden con un nombre: si ya está escrito igual, nada; si no, solo la forma está en duda.
                    let c = cands[ci]
                    guard config.formEnabled, written != c.text, !key.contains(where: { $0.isNumber }) else { continue }
                    // Un nombre en mayúsculas («CLAUDE») es una sigla escrita a propósito. Y un guion o un punto que el nombre no lleva («Scalas-AI», «ana.vera»)
                    // es de una carpeta o un correo: lo respeta el corrector y aquí también, salvo en un nombre de la lista base, donde es el oído el que lo parte.
                    if written.count > 1, written == written.uppercased() { continue }
                    let seps = Set(written.filter { $0 == "-" || $0 == "." })
                    if !c.isBase, !seps.allSatisfy({ c.text.contains($0) }) { continue }
                    // Un nombre que también es palabra corriente («cursor», «intercom», «retool») solo se confirma si su forma ya no es la de una palabra:
                    // una mayúscula en medio («SalesForce») o unido con guion o punto («re-tool»). Con `formOrdinary`, siempre.
                    let oddForm = written.dropFirst().contains(where: { $0.isUppercase }) || written.contains("-") || written.contains(".")
                    if c.ordinary, !config.formOrdinary, !oddForm { continue }
                    all.append(SuspectSpan(start: i, end: i + len, from: written, candidates: [c.text], distance: 0, nonWord: false, form: true))
                    continue
                }
                // Un nombre ya escrito dentro del trozo («a Vercel», «Terraform y»): el trozo no es sospechoso, ese nombre ya está.
                if len > 1, hasWholeName(ws) { continue }
                let e = evaluate(ws, heard)
                guard !e.matches.isEmpty else { continue }
                all.append(SuspectSpan(start: i, end: i + len, from: written, candidates: e.matches.map { cands[$0.cand].text }, distance: e.matches[0].d,
                                       nonWord: e.nonWord, core: e.core.map { (i + $0.lowerBound)..<(i + $0.upperBound) }))
            }
        }
        all.removeAll { s in blocked.contains { $0.lowerBound < s.end && s.start < $0.upperBound } }
        // Un trozo largo que solo añade una palabra suelta a otro más corto con el mismo candidato («a Vercel», «Tayuskal y») no vale: gana el corto.
        all = all.filter { w in
            !all.contains { s in
                s.start >= w.start && s.end <= w.end && (s.end - s.start) < (w.end - w.start) && s.candidates.first == w.candidates.first
                    && s.distance <= w.distance + config.shortWins
            }
        }
        // Los más claros primero (menor distancia; a igualdad, el trozo más largo); sin solapes.
        all.sort { $0.distance != $1.distance ? $0.distance < $1.distance : ($0.end - $0.start) > ($1.end - $1.start) }
        var taken: [SuspectSpan] = []
        for s in all where taken.count < config.maxSpans && !taken.contains(where: { $0.start < s.end && s.start < $0.end }) { taken.append(s) }
        return taken.sorted { $0.start < $1.start }
    }

    // MARK: ventanas

    /// Mismas guardas de borde que el corrector: solo espacios entre palabras y nada de direcciones, archivos o identificadores.
    private func window(_ ws: [SLToken], _ chars: [Character]) -> Bool {
        for k in 0..<(ws.count - 1) {
            let gap = chars[ws[k].end..<ws[k + 1].start]
            if gap.isEmpty { return false }
            if gap.count == 1, let g = gap.first, g == "-" || g == "." { continue }
            if !gap.allSatisfy({ $0 == " " || $0 == "\t" || $0 == "\u{00A0}" }) { return false }
        }
        let start = ws[0].start, end = ws[ws.count - 1].end
        if start > 0, "@/_\\#.-".contains(chars[start - 1]) { return false }
        if end < chars.count {
            let n = chars[end]
            if "@/_\\#-".contains(n) { return false }
            if n == ".", end + 1 < chars.count, chars[end + 1].isLetter || chars[end + 1].isNumber { return false }
        }
        let key = ws.map(\.folded).joined()
        return key.count >= config.minWindowLetters && key.contains(where: { $0.isLetter })
    }

    /// ¿Alguna palabra suelta o grupo de palabras seguidas del trozo ya es, entero, un nombre del diccionario?
    private func hasWholeName(_ ws: [SLToken]) -> Bool {
        for len in 1..<ws.count {
            for i in 0...(ws.count - len) {
                let k = ws[i..<(i + len)].map(\.folded).joined()
                if k.count >= 4, keys.contains(k) { return true }
            }
        }
        return false
    }

    private func common(_ word: String) -> Bool {
        lock.lock(); if let c = commonCache[word] { lock.unlock(); return c }; lock.unlock()
        let r = lexicon.isCommonWord(word)
        lock.lock(); commonCache[word] = r; lock.unlock()
        return r
    }

    private func ordinary(_ word: String) -> Bool {
        lock.lock(); if let c = ordinaryCache[word] { lock.unlock(); return c }; lock.unlock()
        let r = lexicon.isOrdinaryWord(word)
        lock.lock(); ordinaryCache[word] = r; lock.unlock()
        return r
    }

    private func evaluate(_ ws: [SLToken], _ heard: String) -> Eval {
        lock.lock(); if let e = evalCache[heard] { lock.unlock(); return e }; lock.unlock()
        let e = compute(ws)
        lock.lock(); evalCache[heard] = e; lock.unlock()
        return e
    }

    private func compute(_ ws: [SLToken]) -> Eval {
        let none = Eval(matches: [], nonWord: false, core: nil)
        let key = ws.map(\.folded).joined()
        if keys.contains(key) { return none }                       // ya es un nombre (o una palabra corriente igual que uno): no se toca
        if key.contains(where: { $0.isNumber }) { return none }
        let rare = ws.indices.filter { ws[$0].text.count >= 3 && !(config.properNounsAreRare ? ordinary(ws[$0].text) : common(ws[$0].text)) }
        let nonWord = !rare.isEmpty
        let core: Range<Int>? = nonWord ? rare.first!..<(rare.last! + 1) : nil
        // Una palabra corriente que el usuario dice mucho (o su plural: «proxys») es suya: no desconfía de ella.
        if ws.count == 1, let fw = frequent, fw.isKnownForm(key) { return none }
        if !nonWord { guard config.weakEnabled else { return none } }
        let sound = NameSound.sound(key)
        var found: [Match] = []
        for size in max(config.minLetters, key.count - 2)...(key.count + 2) {
            for ci in buckets[size] ?? [] {
                let c = cands[ci]
                let limit = nonWord ? min(config.looseCap, config.looseShare * Double(c.key.count))
                                    : min(config.weakCap, config.weakShare * Double(c.key.count))
                var d = NameSound.distance(sound, c.sound, cap: limit + 0.001)
                if nonWord, d > limit, c.sound.count >= 6, !NameSound.vowels.contains(c.sound[0]) {
                    d = min(d, NameSound.distance(sound, Array(c.sound.dropFirst()), cap: limit + 0.001) + config.firstLetterPenalty)
                }
                if d <= limit { found.append(Match(cand: ci, d: d)) }
            }
        }
        // Una palabra corriente que el usuario dice más y que suena más parecido que el nombre: no es sospechosa.
        found.sort { $0.d != $1.d ? $0.d < $1.d : cands[$0.cand].isBase == false && cands[$1.cand].isBase }
        if let best = found.first, ws.count == 1, let fw = frequent, fw.hasCloser(than: best.d, to: sound) { return none }
        return Eval(matches: Array(found.prefix(config.maxCandidatesPerSpan)), nonWord: nonWord, core: core)
    }
}
