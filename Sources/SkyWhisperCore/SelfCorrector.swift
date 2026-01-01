import Foundation

/// Rectificarse hablando, la parte de **reglas en código**: «a las seis, no, a las siete» → «a las siete».
/// Castellano, italiano e inglés. Solo quita palabras (nunca añade ni cambia nada) y solo cuando la forma es clara:
///
///  · una **marca** de rectificación («no», «perdón», «mejor», «quiero decir», «scusa», «anzi», «sorry», «I mean»…);
///  · lo rectificado es la **cola paralela** de lo anterior: empieza en la misma palabra con la que empieza lo nuevo («a las seis» /
///    «a las siete»), o, sin esa palabra, son números, días, meses o nombres propios de la misma clase («Marta» / «Lucía»);
///  · «X, no se escribe así, se escribe Y» sustituye X por Y.
/// Una marca de las ambiguas («no», «mejor», «sorry»…) solo cuenta si va tras una coma. Si hay duda, no se toca; lo demás lo decide el
/// modelo de limpieza con su instrucción y la comprobación de `RectificationCheck`.
public enum SelfCorrector {
    public struct Result: Equatable, Sendable {
        public var text: String
        /// Lo que se quitó, en el orden en que se quitó (la parte rectificada y su marca).
        public var removed: [String]
    }

    // MARK: léxico

    /// Marcas (claves sin tildes). `needsComma`: ambigua, solo vale tras una coma.
    private struct Marker { let words: [String]; let needsComma: Bool; let needsAnyComma: Bool; var bothCommas = false }
    private static let markers: [Marker] = [
        Marker(words: ["no"], needsComma: true, needsAnyComma: false, bothCommas: true),
        Marker(words: ["mejor", "dicho"], needsComma: false, needsAnyComma: false),
        Marker(words: ["mejor"], needsComma: true, needsAnyComma: false),
        Marker(words: ["perdon"], needsComma: false, needsAnyComma: true),
        Marker(words: ["perdona"], needsComma: false, needsAnyComma: true),
        Marker(words: ["perdone"], needsComma: false, needsAnyComma: true),
        Marker(words: ["quiero", "decir"], needsComma: false, needsAnyComma: false),
        Marker(words: ["queria", "decir"], needsComma: false, needsAnyComma: false),
        Marker(words: ["me", "equivoque"], needsComma: false, needsAnyComma: true),
        Marker(words: ["anzi"], needsComma: false, needsAnyComma: false),
        Marker(words: ["scusa"], needsComma: false, needsAnyComma: true),
        Marker(words: ["scusami"], needsComma: false, needsAnyComma: true),
        Marker(words: ["volevo", "dire"], needsComma: false, needsAnyComma: false),
        Marker(words: ["meglio"], needsComma: true, needsAnyComma: false),
        Marker(words: ["sorry"], needsComma: false, needsAnyComma: true),
        Marker(words: ["pardon"], needsComma: false, needsAnyComma: true),
        Marker(words: ["i", "mean"], needsComma: true, needsAnyComma: false),
        Marker(words: ["or", "rather"], needsComma: false, needsAnyComma: false),
        Marker(words: ["make", "that"], needsComma: false, needsAnyComma: false),
        Marker(words: ["actually"], needsComma: true, needsAnyComma: false),
        Marker(words: ["rather"], needsComma: true, needsAnyComma: false),
    ]

    /// «No se escribe así, se escribe …» (y sus equivalentes): sustituye lo anterior por lo que se deletrea.
    private static let spellMarkers: [[String]] = [
        ["no", "se", "escribe", "asi", "se", "escribe"], ["no", "se", "escribe", "asi", "sino"], ["no", "se", "escribe", "asi", "es"],
        ["no", "se", "escribe", "asi"],
        ["non", "si", "scrive", "cosi", "si", "scrive"], ["non", "si", "scrive", "cosi"],
        ["not", "spelled", "like", "that", "its", "spelled"], ["not", "spelled", "like", "that"], ["its", "not", "spelled", "like", "that", "its", "spelled"],
        ["thats", "not", "how", "you", "spell", "it", "its", "spelled"], ["thats", "not", "how", "you", "spell", "it"],
    ]
    private static let negations: Set<String> = ["no", "non", "not", "nunca", "mai", "never", "nada", "niente", "nothing", "ni", "nope",
                                                 "dont", "didnt", "cant", "wont", "isnt", "arent"]
    private static let numberWords: Set<String> = [
        "cero", "uno", "una", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez", "once", "doce", "trece", "catorce",
        "quince", "veinte", "treinta", "cuarenta", "cincuenta", "sesenta", "setenta", "ochenta", "noventa", "cien", "ciento", "mil",
        "due", "tre", "quattro", "cinque", "sei", "sette", "otto", "nove", "dieci", "undici", "dodici", "venti", "trenta", "quaranta", "cento",
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "twenty", "thirty",
        "forty", "fifty", "hundred", "thousand",
    ]
    private static let days: Set<String> = [
        "lunes", "martes", "miercoles", "jueves", "viernes", "sabado", "domingo", "hoy", "manana", "ayer",
        "oggi", "domani", "ieri", "today", "tomorrow", "yesterday",
        "lunedi", "martedi", "mercoledi", "giovedi", "venerdi", "sabato", "domenica",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
    ]
    private static let months: Set<String> = [
        "enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "setiembre", "octubre", "noviembre", "diciembre",
        "gennaio", "febbraio", "aprile", "maggio", "giugno", "luglio", "settembre", "ottobre", "dicembre",
        "january", "february", "march", "april", "june", "july", "august", "september", "october", "november", "december",
    ]
    private enum WordClass { case number, day, month, name }

    // MARK: palabras

    private struct W {
        var raw: String
        var core: String
        var start: Int
        var end: Int
        var endsClause: Bool       // termina en . ? ! … ;
        var endsComma: Bool
    }

    private static func words(_ chars: [Character]) -> [W] {
        var out: [W] = [], i = 0
        while i < chars.count {
            if chars[i].isWhitespace { i += 1; continue }
            var j = i
            while j < chars.count, !chars[j].isWhitespace { j += 1 }
            let raw = String(chars[i..<j])
            let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"')»”’)"))
            let last = trimmed.last
            out.append(W(raw: raw, core: NameSound.key(raw.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")),
                         start: i, end: j, endsClause: last.map { ".?!…;".contains($0) } ?? false, endsComma: last == ","))
            i = j
        }
        return out.filter { !$0.core.isEmpty || $0.endsClause }
    }

    private static func wordClass(_ w: W, atClauseStart: Bool) -> WordClass? {
        if w.raw.first(where: { $0.isLetter || $0.isNumber })?.isNumber == true { return .number }
        if numberWords.contains(w.core) { return .number }
        if days.contains(w.core) { return .day }
        if months.contains(w.core) { return .month }
        if !atClauseStart, let f = w.raw.first(where: { $0.isLetter }), f.isUppercase { return .name }
        return nil
    }

    // MARK: API

    /// Posiciones (en `WordMatch.normalize`, sin tildes) de las palabras del texto que forman parte de una marca de rectificación, con o
    /// sin comas: lo usa `RectificationCheck` para saber si el texto pide cuidado y dónde está la marca.
    public static func markerPositions(in text: String) -> Set<Int> {
        let f = WordMatch.normalize(text).map { NameSound.key($0) }
        var out = Set<Int>()
        for p in spellMarkers + markers.map(\.words) where f.count >= p.count {
            for k in 0...(f.count - p.count) where Array(f[k..<(k + p.count)]) == p { for o in 0..<p.count { out.insert(k + o) } }
        }
        return out
    }

    public static func apply(_ text: String) -> Result {
        var current = text
        var removed: [String] = []
        for _ in 0..<4 {
            guard let step = applyOnce(current) else { break }
            current = step.text; removed.append(step.removed)
        }
        return Result(text: current, removed: removed)
    }

    private static func applyOnce(_ text: String) -> (text: String, removed: String)? {
        let chars = Array(text)
        let ws = words(chars)
        guard ws.count >= 3 else { return nil }

        // 1. «X, no se escribe así, se escribe Y»
        for k in 1..<ws.count {
            for pattern in spellMarkers where matches(ws, at: k, pattern) {
                if let r = spelled(chars, ws, k: k, markerLen: pattern.count) { return r }
            }
        }
        // 2. Marcas de rectificación.
        for k in 1..<ws.count {
            for m in markers where matches(ws, at: k, m.words) {
                if let r = rectify(chars, ws, k: k, marker: m) { return r }
            }
        }
        return nil
    }

    private static func matches(_ ws: [W], at k: Int, _ pattern: [String]) -> Bool {
        guard k + pattern.count <= ws.count else { return false }
        for (o, p) in pattern.enumerated() where ws[k + o].core != p { return false }
        // El resto de la marca no puede cerrar la frase antes de tiempo («no. Se escribe…» no es la marca).
        for o in 0..<(pattern.count - 1) where ws[k + o].endsClause { return false }
        return true
    }

    /// Inicio de la cláusula a la que pertenece la palabra `k`.
    private static func clauseStart(_ ws: [W], before k: Int) -> Int {
        var s = k
        while s > 0, !ws[s - 1].endsClause { s -= 1 }
        return s
    }

    private static func rectify(_ chars: [Character], _ ws: [W], k: Int, marker m: Marker) -> (String, String)? {
        let y = k + m.words.count
        guard y < ws.count else { return nil }
        let cs = clauseStart(ws, before: k)
        guard k > cs else { return nil }                                   // nada antes de la marca en su frase
        let commaBefore = ws[k - 1].endsComma
        let commaAfter = ws[y - 1].endsComma
        if m.needsComma, !commaBefore { return nil }
        // «no» es demasiado común: solo rectifica con coma a los dos lados («a las seis, no, a las siete»); «para la agencia, no para la app» contrasta.
        if m.bothCommas, !commaAfter { return nil }
        if m.needsAnyComma, !(commaBefore || commaAfter) { return nil }
        if ws[y - 1].endsClause { return nil }                             // «…perdón.»: no hay nada después

        // Lo nuevo: hasta la coma o el final de la frase, sin negaciones.
        var yEnd = y
        while yEnd < ws.count {
            if ws[yEnd].endsClause || ws[yEnd].endsComma { break }
            yEnd += 1
        }
        yEnd = min(yEnd, ws.count - 1)
        let newWords = Array(ws[y...yEnd])
        // Una marca ambigua («no», «mejor»…) exige que lo nuevo sea corto y casi tan largo como lo rectificado; una explícita admite más.
        let maxNew = m.needsComma ? 5 : 8, tolerance = m.needsComma ? 2 : 4
        guard newWords.count <= maxNew else { return nil }
        if newWords.contains(where: { negations.contains($0.core) }) { return nil }

        // Cola paralela: la última palabra anterior igual a la primera nueva, a ≤ 5 palabras de la marca.
        let first = ws[y].core
        var anchor: Int?
        var j = k - 1
        while j >= cs, k - j <= 5 {
            if ws[j].core == first, !first.isEmpty { anchor = j; break }
            j -= 1
        }
        var xStart: Int?
        if let a = anchor {
            let n = k - a
            if abs(newWords.count - n) <= tolerance, !ws[a..<k].contains(where: { negations.contains($0.core) }) { xStart = a }
        } else if newWords.count <= 3, k - newWords.count >= cs {
            // Sin palabra común: solo si son de la misma clase (números, días, meses, nombres propios).
            let x = Array(ws[(k - newWords.count)..<k])
            var same = true
            for (idx, nw) in newWords.enumerated() {
                let xi = k - newWords.count + idx
                if x[idx].core == nw.core { continue }                         // la misma palabra en el mismo sitio («diez euros» / «veinte euros»)
                guard let cx = wordClass(x[idx], atClauseStart: xi == cs), let cn = wordClass(nw, atClauseStart: false), cx == cn else { same = false; break }
            }
            // Al menos un par tiene que ser de la misma clase (no basta con que todo sea igual).
            if same, !newWords.enumerated().contains(where: { x[$0.offset].core != $0.element.core }) { same = false }
            if same { xStart = k - newWords.count }
        }
        guard let xs = xStart else { return nil }
        return cut(chars, ws, from: xs, to: ws[y].start, markerEnd: ws[y - 1].end, sentenceStart: xs == cs)
    }

    private static func spelled(_ chars: [Character], _ ws: [W], k: Int, markerLen: Int) -> (String, String)? {
        let y = k + markerLen
        guard y < ws.count, !ws[y - 1].endsClause else { return nil }
        var yEnd = y
        while yEnd < ws.count - 1, !ws[yEnd].endsClause, !ws[yEnd].endsComma, yEnd - y < 2 { yEnd += 1 }
        let n = yEnd - y + 1
        let cs = clauseStart(ws, before: k)
        guard k - n >= cs, n >= 1 else { return nil }
        let xs = k - n
        return cut(chars, ws, from: xs, to: ws[y].start, markerEnd: ws[y - 1].end, sentenceStart: xs == cs)
    }

    /// Quita `[ws[from].start, to)`; si lo quitado abría frase con mayúscula, lo nuevo la hereda.
    private static func cut(_ chars: [Character], _ ws: [W], from: Int, to: Int, markerEnd: Int, sentenceStart: Bool) -> (String, String) {
        let s = ws[from].start
        var tail = Array(chars[to...])
        if sentenceStart, let f = chars[s...].first(where: { $0.isLetter }), f.isUppercase,
           let i = tail.firstIndex(where: { $0.isLetter }) {
            tail.replaceSubrange(i...i, with: Array(String(tail[i]).uppercased()))
        }
        let removed = String(chars[s..<markerEnd]).trimmingCharacters(in: .whitespaces)
        return (String(chars[..<s]) + String(tail), removed)
    }
}
