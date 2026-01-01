import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
// i18n:no-archivo listas de frases que detectan respuestas de modelo en 3 idiomas: datos del motor, no salen en pantalla
#endif

/// Red de seguridad de la limpieza (reglas propias): decide si lo que
/// devolvió el modelo es el MISMO texto limpiado o es otra cosa (una respuesta, un rechazo, una nota, una traducción, un
/// recorte). Si no lo es, el que llama usa la versión por reglas. Solo mira palabras e idioma; nunca escribe nada.
public enum GuardVerdict: Equatable, Sendable {
    case accept(String)
    case reject(Reason)

    public enum Reason: String, Equatable, Sendable {
        case empty, tooLong, tooShort, lowMatch, newContent, refusalOrNote, languageChanged, rectification
    }
    public var isAccept: Bool { if case .accept = self { return true } else { return false } }
}

public struct CleanupGuard: Sendable {
    /// Constantes con su origen (anti-patrón: valores sueltos). Ajustadas con la muestra de la fase 4 (ver el reporte).
    public struct Limits: Sendable {
        /// Salida / entrada en palabras: por encima, el modelo está añadiendo (comentarios, respuestas).
        public var maxLengthRatio = 1.6
        public var maxLengthSlackWords = 6
        /// Por debajo, el modelo recortó o resumió. Solo con entradas de ≥ `minWordsForRatios` palabras.
        public var minLengthRatio = 0.45
        public var minWordsForRatios = 6
        /// Coincidencia de palabras (1 − WER) con la entrada: la limpieza quita muletillas y corrige, pero no cambia de tema.
        public var minMatch = 0.60
        /// Palabras nuevas de contenido (≥ `contentMinLength` letras, ausentes de la entrada) en proporción a las de la salida.
        public var maxNewContentShare = 0.30
        public var newContentMinCount = 3
        public var contentMinLength = 4
        /// Detección de idioma: confianza mínima y mínimo de palabras de la entrada para fiarse de ella.
        public var languageConfidence = 0.70
        public var languageMinWords = 4
        public init() {}
    }

    public var limits: Limits
    public init(limits: Limits = Limits()) { self.limits = limits }

    /// Arranques típicos de un rechazo, de una nota o de una respuesta (multilingüe). Solo cuentan si la ENTRADA no empieza igual.
    static let refusalOpeners: [String] = [
        "lo siento", "no puedo", "no me es posible", "como modelo", "como asistente", "como ia", "como inteligencia artificial",
        "claro,", "claro:", "claro que", "por supuesto", "aquí tienes", "aquí está", "aqui tienes", "esta es la versión", "este es el texto",
        "texto limpio:", "versión limpia", "texto limpiado", "respuesta:", "nota:", "(nota",
        "i'm sorry", "i am sorry", "i cannot", "i can't", "i can not", "sorry,", "as an ai", "as a language model", "sure,", "sure!", "certainly",
        "here is", "here's", "here are", "cleaned text", "cleaned version", "note:", "(note",
        "mi dispiace", "non posso", "certo,", "ecco", "testo pulito",
    ]

    /// Quita lo que un modelo suele envolver alrededor de la respuesta: marcadores `<<<` y `>>>` y bloques `<think>`.
    public static func stripWrappers(_ output: String) -> String {
        var s = output
        s = s.replacingOccurrences(of: "<think>[\\s\\S]*?</think>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "<<<", with: "").replacingOccurrences(of: ">>>", with: "")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `expectedLanguage` = idioma que informó el transcriptor (si lo hay): la salida no puede estar en otro.
    public func check(input: String, output rawOutput: String, expectedLanguage: String? = nil) -> GuardVerdict {
        let output = CleanupGuard.stripWrappers(rawOutput)
        let inWords = WordMatch.normalize(input), outWords = WordMatch.normalize(output)
        if outWords.isEmpty { return .reject(.empty) }
        if inWords.isEmpty { return .reject(.lowMatch) }

        // 1. Rechazo, nota o «aquí tienes…»: solo si la entrada no empieza igual (alguien puede dictar «claro, …»).
        let lowOut = output.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let lowIn = input.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for p in CleanupGuard.refusalOpeners where lowOut.hasPrefix(p) && !lowIn.hasPrefix(p) { return .reject(.refusalOrNote) }
        if lowOut.contains("(nota") && !lowIn.contains("nota") { return .reject(.refusalOrNote) }

        // 2. Longitud.
        if inWords.count >= limits.minWordsForRatios,
           Double(outWords.count) < limits.minLengthRatio * Double(inWords.count) { return .reject(.tooShort) }
        if Double(outWords.count) > limits.maxLengthRatio * Double(inWords.count) + Double(limits.maxLengthSlackWords) { return .reject(.tooLong) }

        // 3. Coincidencia con la entrada.
        if WordMatch.score(reference: input, hypothesis: output) < limits.minMatch { return .reject(.lowMatch) }

        // 4. Contenido nuevo: palabras largas de la salida que no estaban en la entrada (una respuesta las trae; una limpieza casi no).
        let fresh = newContentWords(input: input, output: output)
        if fresh.count >= limits.newContentMinCount, Double(fresh.count) / Double(outWords.count) > limits.maxNewContentShare {
            return .reject(.newContent)
        }

        // 5. Idioma.
        if let verdict = languageVerdict(input: input, output: output, inWords: inWords.count, expected: expectedLanguage) { return verdict }
        return .accept(output)
    }

    /// Palabras de contenido nuevas de `output` respecto de `input` (misma definición que usa la guarda; la usa el banco de 2.2).
    /// «Nueva» = larga (≥ `contentMinLength` letras), ausente de la entrada **y sin parentesco con ninguna palabra de ella**: una forma
    /// corregida o conjugada de lo dictado («llego»→«llegué», «explícame»→«explica») es la misma palabra, no contenido nuevo; el
    /// parentesco es compartir ≥ 4 letras iniciales o estar a ≤ 2 letras de distancia.
    public func newContentWords(input: String, output: String) -> [String] {
        let known = Set(WordMatch.normalize(input))
        return WordMatch.normalize(output).filter { w in
            w.count >= limits.contentMinLength && !known.contains(w) && !known.contains(where: { CleanupGuard.related(w, $0) })
        }
    }

    static func related(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        var k = 0
        while k < x.count, k < y.count, x[k] == y[k] { k += 1 }
        if k >= 4 { return true }
        if abs(x.count - y.count) > 2 { return false }
        var prev = Array(0...y.count)
        for i in 1...max(x.count, 1) where !x.isEmpty {
            var cur = [i]
            for j in 1...max(y.count, 1) where !y.isEmpty { cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))) }
            prev = cur
        }
        return prev[y.count] <= 2
    }

    // MARK: idioma

    /// Idioma dominante del texto y su confianza (`NLLanguageRecognizer`, local). `nil` si no hay marco.
    public static func dominantLanguage(_ text: String) -> (code: String, confidence: Double)? {
        #if canImport(NaturalLanguage)
        let r = NLLanguageRecognizer()
        r.processString(text)
        guard let lang = r.dominantLanguage else { return nil }
        let p = r.languageHypotheses(withMaximum: 1)[lang] ?? 0
        return (lang.rawValue, p)
        #else
        return nil
        #endif
    }

    private func languageVerdict(input: String, output: String, inWords: Int, expected: String?) -> GuardVerdict? {
        guard inWords >= limits.languageMinWords, let out = CleanupGuard.dominantLanguage(output),
              out.confidence >= limits.languageConfidence else { return nil }
        let outCode = CleanupGuard.base(out.code)
        // «es+it» es un dictado mezclado: el texto limpio puede ir en cualquiera de sus idiomas (y de ellos solo).
        let spoken = (expected ?? "").split(separator: "+").map { CleanupGuard.base(String($0)) }
        if let expected, !expected.isEmpty, expected != "auto", !spoken.contains(outCode) { return .reject(.languageChanged) }
        if spoken.count < 2, let inp = CleanupGuard.dominantLanguage(input), inp.confidence >= limits.languageConfidence, CleanupGuard.base(inp.code) != outCode {
            return .reject(.languageChanged)
        }
        return nil
    }

    public static func base(_ code: String) -> String { String(code.split(separator: "-").first ?? Substring(code)).lowercased() }
}
