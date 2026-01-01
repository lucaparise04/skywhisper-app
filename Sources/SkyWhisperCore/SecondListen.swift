import Foundation
// i18n:no-archivo prompts de la segunda escucha, en el idioma del dictado (no el de la interfaz)

/// Por qué la segunda escucha no cambió nada (o que sí). Solo códigos: para el banco y el registro, nunca texto.
public enum SecondListenVerdict: String, Sendable {
    case noSuspects            // el detector no vio nada raro: no se escuchó otra vez
    case accepted              // al menos un nombre confirmado
    case engineFailed          // la segunda escucha falló o tardó: se queda lo primero
    case unchanged             // la segunda escucha dio lo mismo (o nada que se parezca a un nombre propuesto)
    case noNameInSecond        // cambió algo, pero ningún nombre propuesto salió escrito
    case restDiffers           // el nombre salió, pero el resto de la frase no quedó igual: la duda deja lo primero
    case notAtSuspect          // el nombre salió en otro sitio, no donde el detector sospechaba
    case tooLong               // dictado demasiado largo para alinear
}

public struct SecondListenOutcome: Sendable {
    public var text: String
    public var fixes: [NameFix]
    public var verdict: SecondListenVerdict
    public var spans: [SuspectSpan]
    public var bias: String?
    /// Lo que dijo la segunda escucha (ya normalizado igual que la primera); solo para el banco.
    public var second: String?
    public var listenMs: Int
    public init(text: String, fixes: [NameFix], verdict: SecondListenVerdict, spans: [SuspectSpan], bias: String?, second: String?, listenMs: Int) {
        self.text = text; self.fixes = fixes; self.verdict = verdict; self.spans = spans; self.bias = bias; self.second = second; self.listenMs = listenMs
    }
}

/// La segunda escucha: cuando el motor **oye otra palabra** («su pavase» por Supabase) no hay letras que corregir. Si el detector
/// (`SuspectFinder`) ve un trozo que suena a un nombre conocido o no es una palabra, el motor vuelve a escuchar el mismo audio con **esos pocos
/// nombres** como pista (no los 223 de siempre). El nombre entra solo si la segunda escucha lo escribe, justo donde se sospechaba, y el resto
/// de la frase queda igual. La duda deja lo primero.
public final class SecondListener: @unchecked Sendable {
    /// Cómo se le dan los nombres al motor. Medido sobre los bancos de audio (frases «Hablamos de A, B.» 18/19, lista «A, B» 14/19).
    public enum BiasStyle: String, Sendable { case list, glossary, sentence }

    public struct Config: Sendable {
        /// Nombres como mucho en la pista.
        public var maxNames = 6
        /// Palabras que pueden cambiar fuera de los nombres confirmados sin que se rechace todo (0 = el resto tiene que ser idéntico).
        public var maxDrift = 0
        /// Para el control negativo del banco: no se comprueba nada, se acepta lo que escriba la segunda escucha donde sea.
        public var verify = true
        /// Plazo de la segunda escucha, en segundos (el controlador lo recorta con el del motor).
        public var timeout: TimeInterval = 4
        public var style: BiasStyle = .sentence
        public init() {}
    }

    public let finder: SuspectFinder
    public let config: Config
    public init(finder: SuspectFinder, config: Config = Config()) { self.finder = finder; self.config = config }

    /// `listen(bias)` vuelve a escuchar el audio con esa pista y devuelve el texto **ya normalizado como la primera escucha**
    /// (sustituciones y nombres), o lanza si el motor falla.
    public func refine(_ text: String, language: String? = nil, listen: (_ bias: String) throws -> String) -> SecondListenOutcome {
        let spans = finder.find(in: text)
        guard !spans.isEmpty else { return SecondListenOutcome(text: text, fixes: [], verdict: .noSuspects, spans: [], bias: nil, second: nil, listenMs: 0) }
        let bias = Self.bias(for: spans, maxNames: config.maxNames, style: config.style, language: language)
        let t0 = DispatchTime.now()
        let second: String
        do { second = try listen(bias) } catch {
            return SecondListenOutcome(text: text, fixes: [], verdict: .engineFailed, spans: spans, bias: bias, second: nil, listenMs: Self.ms(since: t0))
        }
        let ms = Self.ms(since: t0)
        let v = Self.verify(first: text, second: second, spans: spans, maxDrift: config.maxDrift, strict: config.verify)
        return SecondListenOutcome(text: v.text, fixes: v.fixes, verdict: v.verdict, spans: spans, bias: bias, second: second, listenMs: ms)
    }

    private static func ms(since t0: DispatchTime) -> Int { Int(Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e6) }

    /// La pista: los nombres propuestos, los del trozo más claro primero, sin repetir.
    public static func bias(for spans: [SuspectSpan], maxNames: Int, style: BiasStyle = .sentence, language: String? = nil) -> String {
        var names: [String] = []
        let rounds = spans.map(\.candidates.count).max() ?? 0
        for r in 0..<rounds {
            for s in spans.sorted(by: { $0.distance < $1.distance }) where r < s.candidates.count {
                let n = s.candidates[r]
                if names.count < maxNames, !names.contains(n) { names.append(n) }
            }
        }
        let list = names.joined(separator: ", ")
        switch style {
        case .list: return list
        case .glossary: return "Glosario: \(list)."
        case .sentence:
            switch language ?? "es" {
            case "en": return "We talk about \(list)."
            case "it": return "Parliamo di \(list)."
            default: return "Hablamos de \(list)."
            }
        }
    }

    // MARK: comprobación

    struct Verified { var text: String; var fixes: [NameFix]; var verdict: SecondListenVerdict }

    /// Compara la primera y la segunda escucha palabra a palabra. Un nombre se acepta cuando, al ponerlo en el trozo sospechoso, el dictado se
    /// parece **más** a lo que dijo la segunda escucha (o sea, ella lo escribe justo ahí) y, con todos los nombres puestos, el resto de la frase queda
    /// igual (a menos de `maxDrift` palabras). Si no, se queda la primera, letra a letra. `strict == false` solo para el control negativo del banco:
    /// no se mira el resto de la frase.
    static func verify(first: String, second: String, spans: [SuspectSpan], maxDrift: Int, strict: Bool) -> Verified {
        let a = Array(first), b = Array(second)
        let ta = SLTokens.tokenize(a), tb = SLTokens.tokenize(b)
        guard !tb.isEmpty else { return Verified(text: first, fixes: [], verdict: .unchanged) }
        guard ta.count <= 400, tb.count <= 400 else { return Verified(text: first, fixes: [], verdict: .tooLong) }
        let fa = ta.map(\.folded), fb = tb.map(\.folded)
        let d0 = tokenDistance(fa, fb)
        var accepted: [(span: SuspectSpan, name: String, range: Range<Int>)] = []
        var matched: [Int: Int]?
        for sp in spans {
            // Las letras ya coinciden y solo falla la forma («SalesForce»): se mira la palabra emparejada de la segunda escucha.
            if sp.form, sp.end - sp.start == 1, let c = sp.candidates.first {
                if matched == nil { matched = diff(fa, fb).matched }
                if let j = matched?[sp.start], String(b[tb[j].start..<tb[j].end]) == c { accepted.append((sp, c, sp.start..<sp.end)) }
                continue
            }
            // Si se pone el nombre en el trozo (entero, o solo en sus palabras raras), ¿el dictado se acerca a la segunda escucha?
            var ranges = [sp.start..<sp.end]
            if let core = sp.core, core != sp.start..<sp.end { ranges.append(core) }
            var best: (name: String, range: Range<Int>, d: Int)?
            for c in sp.candidates {
                let cf = SLTokens.tokenize(Array(c)).map(\.folded)
                for r in ranges {
                    let d1 = tokenDistance(Array(fa[0..<r.lowerBound]) + cf + Array(fa[r.upperBound...]), fb)
                    if d1 < d0, best == nil || d1 < best!.d { best = (c, r, d1) }
                }
            }
            if let best { accepted.append((sp, best.name, best.range)) }
        }
        if accepted.isEmpty {
            if d0 == 0 { return Verified(text: first, fixes: [], verdict: .unchanged) }
            // ¿Salió algún nombre propuesto, entero, en otro sitio de la segunda escucha?
            let elsewhere = spans.flatMap(\.candidates).contains { c in
                let ct = SLTokens.tokenize(Array(c)).map(\.folded)
                return !ct.isEmpty && fb.count >= ct.count && (0...(fb.count - ct.count)).contains { Array(fb[$0..<($0 + ct.count)]) == ct }
            }
            return Verified(text: first, fixes: [], verdict: elsewhere ? .notAtSuspect : .noNameInSecond)
        }
        let v = apply(accepted.map { ($0.span, $0.name, $0.range) }, tokens: ta, chars: a, original: first)
        if strict {
            let drift = tokenDistance(SLTokens.tokenize(Array(v.text)).map(\.folded), fb)
            if drift > maxDrift { return Verified(text: first, fixes: [], verdict: .restDiffers) }
        }
        return v
    }

    /// Distancia de edición entre dos listas de palabras.
    static func tokenDistance(_ x: [String], _ y: [String]) -> Int {
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count), cur = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            cur[0] = i
            for j in 1...y.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)) }
            swap(&prev, &cur)
        }
        return prev[y.count]
    }

    private static func apply(_ hits: [(SuspectSpan, String, Range<Int>)], tokens ta: [SLToken], chars a: [Character], original: String) -> Verified {
        var out = "", cursor = 0, fixes: [NameFix] = []
        for (s, name, r) in hits.sorted(by: { $0.2.lowerBound < $1.2.lowerBound }) {
            let from = ta[r.lowerBound].start, to = ta[r.upperBound - 1].end
            out += String(a[cursor..<from]) + name
            fixes.append(NameFix(from: String(a[from..<to]), to: name, distance: s.distance, fromBase: false))
            cursor = to
        }
        out += String(a[cursor...])
        return Verified(text: out, fixes: fixes, verdict: .accepted)
    }

    // MARK: diferencias entre dos listas de palabras

    struct Hunk: Equatable { var a: Range<Int>; var b: Range<Int> }

    /// Tramos donde las dos listas difieren (LCS clásico; los dictados son cortos).
    static func diff(_ x: [String], _ y: [String]) -> (hunks: [Hunk], matched: [Int: Int]) {
        let n = x.count, m = y.count
        var l = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        if n > 0, m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    l[i][j] = x[i] == y[j] ? l[i + 1][j + 1] + 1 : max(l[i + 1][j], l[i][j + 1])
                }
            }
        }
        var hunks: [Hunk] = [], i = 0, j = 0, matched: [Int: Int] = [:]
        var open: (Int, Int)?
        func close() { if let o = open { hunks.append(Hunk(a: o.0..<i, b: o.1..<j)); open = nil } }
        while i < n || j < m {
            if i < n, j < m, x[i] == y[j] { close(); matched[i] = j; i += 1; j += 1; continue }
            if open == nil { open = (i, j) }
            if j >= m || (i < n && l[i + 1][j] >= l[i][j + 1]) { i += 1 } else { j += 1 }
        }
        close()
        return (hunks, matched)
    }
}

public extension SecondListener {
    /// La segunda escucha de los ajustes: sus términos (vocabulario y «escribe» de las sustituciones) y la lista base, como el corrector de nombres.
    /// `nil` si «Escribir bien los nombres» está apagado.
    static func make(settings s: Settings, lexicon: WordLexicon, frequent: FrequentWords? = nil,
                     finder: SuspectFinder.Config = SuspectFinder.Config(), config: Config = Config()) -> SecondListener? {
        guard s.fixNames else { return nil }
        let f = SuspectFinder(terms: s.vocabulary + s.replacements.map(\.with), baseTerms: BaseNames.all, exceptions: s.nameExceptions,
                              lexicon: lexicon, config: finder, frequent: frequent)
        return SecondListener(finder: f, config: config)
    }
}
