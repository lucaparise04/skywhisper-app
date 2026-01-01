import Foundation

/// ¿Es una palabra corriente de castellano, italiano o inglés (o un nombre propio común)? La respuesta real sale del corrector ortográfico
/// del sistema (`SpellLexicon`, en Platform); las pruebas ponen una lista.
public protocol WordLexicon: AnyObject, Sendable {
    /// Conocida tal cual, en minúsculas o con inicial mayúscula (incluye nombres propios como «Marl»). Protege contra los cambios aproximados.
    func isCommonWord(_ word: String) -> Bool
    /// Conocida **en minúsculas**: una palabra corriente («skill», «cuota»), no un nombre propio ni una marca («LinkedIn»).
    /// Protege contra el cambio de caja y contra unir palabras. Por omisión, igual que `isCommonWord`.
    func isOrdinaryWord(_ word: String) -> Bool
}

public extension WordLexicon { func isOrdinaryWord(_ word: String) -> Bool { isCommonWord(word) } }

/// Un cambio de nombre: lo que se oyó y lo que se escribió.
public struct NameFix: Equatable, Sendable {
    public var from: String
    public var to: String
    /// 0 si solo cambia la caja o el espacio; si no, la distancia de oído a la que estaba el candidato (informativo, para el banco).
    public var distance: Double
    /// El candidato salió de la lista base (no del diccionario del usuario).
    public var fromBase: Bool
    public init(from: String, to: String, distance: Double = 0, fromBase: Bool = false) {
        self.from = from; self.to = to; self.distance = distance; self.fromBase = fromBase
    }
}

/// Nombres bien escritos. Entre sustituciones y limpieza: si una palabra (o dos o tres seguidas que juntas forman el nombre)
/// suena y se escribe casi igual que **un solo** candidato del diccionario, se pone la grafía del candidato.
///
/// Reglas que mandan, en este orden:
///  1. **Una palabra que existe no se cambia nunca** (`lexicon`): «skill» no pasa a «Skool», «a tener» no pasa a «Atenex», «Marl» se queda.
///     Si el candidato mismo es una palabra corriente («Cuota»), tampoco se toca su caja ni se une nada.
///  2. Si las letras coinciden y solo cambia la caja o el espacio («Brisamontes», «Deep Seek»), se pone la grafía del candidato.
///  3. Si no coinciden, solo se corrige cuando el candidato tiene ≥ 5 letras, la distancia de oído es corta y el segundo mejor candidato
///     queda a ≥ 1 de distancia (margen). Con duda, no se toca.
///  4. Nunca se toca lo que forma parte de una dirección, un archivo o un identificador (`@ / _ \ # -` pegados, `.` seguido de letra).
///  5. Las excepciones del usuario («No corregir esto») se respetan siempre.
public final class NameCorrector: @unchecked Sendable {
    public struct Config: Sendable {
        /// `false` solo para el control negativo del banco (sin la protección de palabras corrientes salen cientos de cambios malos).
        public var protection = true
        public var maxWindow = 3
        public var minFuzzyLetters = 5
        /// Distancia máxima: `min(tope, parte × letras)` (más estricta para la lista base que para los términos del usuario).
        public var maxDistance = 1.2
        /// Para los candidatos de la lista base (nombres públicos genéricos) el tope es más estricto que para los términos del usuario.
        public var maxDistanceBase = 1.0
        public var distanceShare = 0.2
        public var distanceShareBase = 0.16
        /// El segundo candidato debe quedar al menos a tanto más lejos que el primero.
        public var margin = 0.35
        public init() {}
    }

    struct Candidate {
        let text: String
        var isBase = false
        let foldedTokens: [String]
        let key: String
        let sound: [Character]
        var isSingleToken: Bool { foldedTokens.count == 1 }
    }
    private struct Group { let key: String; let sound: [Character]; let members: [Candidate] }
    private struct Tok { let start: Int; let end: Int; let text: String; let folded: String }

    public let config: Config
    private let lexicon: WordLexicon
    private let exceptions: Set<String>
    /// Palabras corrientes que el usuario dice mucho: un trozo raro más cercano a una de ellas que al candidato no se corrige.
    private let frequent: FrequentWords?
    private let groups: [String: Group]
    private let buckets: [Int: [Group]]
    private let lock = NSLock()
    private var commonCache: [String: Bool] = [:]
    private var ordinaryCache: [String: Bool] = [:]
    public let candidateCount: Int

    /// `terms` en orden de prioridad (cuando dos escrituras tienen las mismas letras gana la primera).
    /// `baseTerms`: la lista base (genérica); llevan un tope de distancia más estricto.
    public init(terms: [String], baseTerms: [String] = [], exceptions: [String] = [], lexicon: WordLexicon, config: Config = Config(),
                frequent: FrequentWords? = nil) {
        self.config = config; self.lexicon = lexicon; self.frequent = frequent
        self.exceptions = Set(exceptions.map { NameCorrector.heardKey($0) }.filter { !$0.isEmpty })
        var seen = Set<String>(), ordered: [Candidate] = []
        for (raw, isBase) in terms.map({ ($0, false) }) + baseTerms.map({ ($0, true) }) {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, t.count <= 40, seen.insert(t).inserted else { continue }
            let toks = NameCorrector.tokenize(Array(t))
            let key = toks.map(\.folded).joined()
            guard !toks.isEmpty, toks.count <= 5, key.contains(where: { $0.isLetter }) else { continue }
            var cand = Candidate(text: t, foldedTokens: toks.map(\.folded), key: key, sound: NameSound.sound(key))
            cand.isBase = isBase
            ordered.append(cand)
        }
        candidateCount = ordered.count
        var byKey: [String: [Candidate]] = [:], order: [String] = []
        for c in ordered { if byKey[c.key] == nil { order.append(c.key) }; byKey[c.key, default: []].append(c) }
        var g: [String: Group] = [:], b: [Int: [Group]] = [:]
        for k in order {
            let grp = Group(key: k, sound: byKey[k]![0].sound, members: byKey[k]!)
            g[k] = grp
            if k.count >= config.minFuzzyLetters { b[k.count, default: []].append(grp) }
        }
        groups = g; buckets = b
    }

    /// Clave de una excepción: lo oído, en minúsculas, sin tildes y con un espacio entre palabras.
    public static func heardKey(_ s: String) -> String {
        tokenize(Array(s)).map(\.folded).joined(separator: " ")
    }

    // MARK: API

    public func apply(_ text: String) -> (text: String, fixes: [NameFix]) {
        let chars = Array(text)
        let toks = NameCorrector.tokenize(chars)
        guard !toks.isEmpty else { return (text, []) }
        var out = "", cursor = 0, fixes: [NameFix] = []
        var i = 0
        while i < toks.count {
            var advanced = false
            for len in stride(from: min(config.maxWindow, toks.count - i), through: 1, by: -1) {
                guard let window = window(toks, chars, i, len) else { continue }
                switch decide(window, chars) {
                case .keep: i += len; advanced = true
                case .fix(let to, let d, let base):
                    out += String(chars[cursor..<window.start]); out += to
                    fixes.append(NameFix(from: String(chars[window.start..<window.end]), to: to, distance: d, fromBase: base))
                    cursor = window.end; i += len; advanced = true
                case .none: continue
                }
                if advanced { break }
            }
            if !advanced { i += 1 }
        }
        out += String(chars[cursor...])
        return (out, fixes)
    }

    // MARK: ventanas

    private struct Window { let toks: [Tok]; let start: Int; let end: Int; let key: String; let heard: String; let seps: Set<Character> }

    private func window(_ toks: [Tok], _ chars: [Character], _ i: Int, _ len: Int) -> Window? {
        let ws = Array(toks[i..<(i + len)])
        for k in 0..<(len - 1) where !NameCorrector.joinable(chars, ws[k].end, ws[k + 1].start) { return nil }
        let start = ws[0].start, end = ws[len - 1].end
        if start > 0, "@/_\\#.-".contains(chars[start - 1]) { return nil }
        if end < chars.count {
            let n = chars[end]
            if "@/_\\#-".contains(n) { return nil }
            if n == ".", end + 1 < chars.count, chars[end + 1].isLetter || chars[end + 1].isNumber { return nil }
        }
        let key = ws.map(\.folded).joined()
        guard key.contains(where: { $0.isLetter }) else { return nil }
        var seps = Set<Character>()
        for k in 0..<(len - 1) { for c in chars[ws[k].end..<ws[k + 1].start] where c == "-" || c == "." { seps.insert(c) } }
        return Window(toks: ws, start: start, end: end, key: key, heard: ws.map(\.folded).joined(separator: " "), seps: seps)
    }

    /// Lo que puede haber entre dos palabras de un mismo nombre: espacios, o un solo «-» o «.» pegado.
    private static func joinable(_ chars: [Character], _ from: Int, _ to: Int) -> Bool {
        let gap = chars[from..<to]
        if gap.isEmpty { return false }
        if gap.count == 1, let g = gap.first, g == "-" || g == "." { return true }
        return gap.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\u{00A0}" }
    }

    private static func tokenize(_ chars: [Character]) -> [Tok] {
        var toks: [Tok] = [], i = 0
        while i < chars.count {
            if chars[i].isLetter || chars[i].isNumber {
                var j = i
                while j < chars.count, chars[j].isLetter || chars[j].isNumber { j += 1 }
                let text = String(chars[i..<j])
                toks.append(Tok(start: i, end: j, text: text, folded: NameSound.key(text)))
                i = j
            } else { i += 1 }
        }
        return toks
    }

    // MARK: decisión

    private enum Decision { case keep, fix(String, Double, Bool), none }

    private func common(_ word: String) -> Bool {
        guard config.protection else { return false }
        if word.contains(where: { $0.isNumber }) { return false }
        lock.lock(); if let c = commonCache[word] { lock.unlock(); return c }; lock.unlock()
        let r = lexicon.isCommonWord(word)
        lock.lock(); commonCache[word] = r; lock.unlock()
        return r
    }

    private static func digits(_ s: String) -> String { String(s.filter { $0.isNumber }) }

    private func ordinary(_ word: String) -> Bool {
        guard config.protection else { return false }
        if word.contains(where: { $0.isNumber }) { return false }
        lock.lock(); if let c = ordinaryCache[word] { lock.unlock(); return c }; lock.unlock()
        let r = lexicon.isOrdinaryWord(word)
        lock.lock(); ordinaryCache[word] = r; lock.unlock()
        return r
    }

    private func decide(_ w: Window, _ chars: [Character]) -> Decision {
        let written = String(chars[w.start..<w.end])
        // Ya está escrito como un candidato: no se toca, y se consume la ventana entera (si no, «Sonnet 5.5» se miraría por partes).
        if let g = groups[w.key], g.members.contains(where: { $0.text == written }) { return .keep }
        if exceptions.contains(w.heard) { return .keep }

        // Letras iguales: solo cambia la caja o el espacio.
        if let g = groups[w.key] {
            let cand = g.members.first { $0.foldedTokens.count == w.toks.count } ?? g.members[0]
            if cand.isSingleToken, ordinary(cand.text) { return .none }            // «Cuota», «Gruta»: el candidato es una palabra corriente
            // «Scalas-AI» o «ana.vera» son nombres de carpeta o de correo: un «-» o un «.» solo se acepta si el candidato también lo lleva.
            if !w.seps.allSatisfy({ cand.text.contains($0) }) { return .none }
            if w.toks.count == 1 { return ordinary(w.toks[0].text) ? .none : .fix(cand.text, 0, cand.isBase) }
            // Varias palabras: unir o separar («Deep Seek» → «Deepseek») vale; solo cambiar la caja de palabras corrientes, no.
            if cand.foldedTokens.count == w.toks.count, w.toks.allSatisfy({ ordinary($0.text) }) { return .none }
            // «de no» no es «Deno»: unir palabras corrientes exige un nombre de ≥ 6 letras.
            if w.toks.allSatisfy({ ordinary($0.text) }), w.key.count < 6 { return .none }
            return .fix(cand.text, 0, cand.isBase)
        }

        // Aproximado.
        guard w.key.count >= 3 else { return .none }
        let ws = NameSound.sound(w.key)
        var best: (g: Group, d: Double)?, second = Double.infinity
        for len in max(config.minFuzzyLetters, w.key.count - 2)...(w.key.count + 2) {
            for g in buckets[len] ?? [] {
                // Un reconocedor casi nunca falla la primera letra: la inicial (por el oído) tiene que coincidir.
                guard let f = ws.first, let gf = g.sound.first, NameSound.sub(f, gf) < 1 else { continue }
                let d = NameSound.distance(ws, g.sound, cap: config.maxDistance + config.margin)
                if best == nil || d < best!.d { if let b = best { second = min(second, b.d) }; best = (g, d) }
                else { second = min(second, d) }
            }
        }
        guard let b = best else { return .none }
        let cand = b.g.members[0]
        guard NameCorrector.digits(w.key) == NameCorrector.digits(b.g.key), w.seps.allSatisfy({ cand.text.contains($0) }) else { return .none }
        let limit = cand.isBase ? min(config.maxDistanceBase, config.distanceShareBase * Double(b.g.key.count))
                              : min(config.maxDistance, config.distanceShare * Double(b.g.key.count))
        guard b.d <= limit, second - b.d >= config.margin else { return .none }
        // «Skiil» y «esquil» son «skill» mal oídas y «proxys» es el plural de «proxy»: si el trozo raro es una palabra corriente que el
        // usuario dice mucho (o su plural) o se parece más a una de ellas que al candidato, no va a un nombre.
        if config.protection, let fw = frequent, w.toks.count == 1, fw.isKnownForm(w.key) || fw.hasCloser(than: b.d, to: ws) { return .none }
        // Palabras corrientes de la ventana: no se pueden cambiar. Solo valen si ya son una pieza intacta del candidato.
        let ownTokens = Set(cand.foldedTokens)
        for t in w.toks where common(t.text) { if !ownTokens.contains(t.folded) { return .none } }
        return .fix(cand.text, b.d, cand.isBase)
    }
}

public extension NameCorrector {
    /// El corrector de los ajustes: su vocabulario, los textos «escribe» de sus sustituciones y la lista base, en ese orden de prioridad.
    /// `nil` si «Escribir bien los nombres» está apagado.
    static func make(settings s: Settings, lexicon: WordLexicon, config: Config = Config(), frequent: FrequentWords? = nil) -> NameCorrector? {
        guard s.fixNames else { return nil }
        return NameCorrector(terms: s.vocabulary + s.replacements.map(\.with), baseTerms: BaseNames.all, exceptions: s.nameExceptions,
                             lexicon: lexicon, config: config, frequent: frequent)
    }
}

public extension Settings {
    /// «No corregir esto»: lo que se oyó pasa a la lista de excepciones (sin repetir). Vale desde el siguiente dictado.
    mutating func addNameException(heard: String) {
        let key = NameCorrector.heardKey(heard)
        guard !key.isEmpty, !nameExceptions.contains(where: { NameCorrector.heardKey($0) == key }) else { return }
        nameExceptions.append(heard.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
