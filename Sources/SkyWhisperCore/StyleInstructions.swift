import Foundation
// i18n:no-archivo prompt del modelo de limpieza: instrucciones al motor, no texto de la interfaz

/// F3b (5.9): un limpiador que acepta el estilo de la categoría de la app para un dictado. `ModelCleaner` lo cumple; un limpiador de pruebas que no
/// lo cumpla sigue usando la instrucción general, como antes.
public protocol InstructionCleaner: Cleaner {
    func clean(_ text: String, language: String?, budgetMs: Int, style: String?) -> CleanupResult
}

public enum StyleInstructions {
    /// Lo que se manda al modelo: la instrucción general SEGUIDA del estilo de la categoría. El estilo se suma, no la sustituye: así siguen valiendo las reglas
    /// de la general (no contestar, no traducir, conservar las palabras) y quien escribe el estilo solo tiene que decir lo que cambia en ese tipo de app.
    /// Medido el 16-dic con el modelo real: un estilo de una línea que SUSTITUYE a la general deja de limpiar (el modelo copia el texto tal cual).
    public static func compose(general: String, style: String?) -> String {
        guard let s = style?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return general }
        return general + "\n\nREGLAS DE ESTILO DE ESTA APP (obligatorias; mandan sobre cualquier regla anterior de puntuación, mayúsculas o saludo; el resto sigue igual):\n" + s + "\nAntes de contestar, comprueba que el texto cumple estas reglas."
    }

    /// La instrucción propia de una categoría, o `nil` si no hay categoría, no hay instrucción o está en blanco (= usa la general).
    public static func custom(for category: StyleCategory?, in table: [StyleCategory: String]) -> String? {
        guard let category, let t = table[category] else { return nil }
        return t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : t
    }

    /// Los finales elegidos por categoría; los que no se entienden o son `asModel` se quedan fuera (= como hoy).
    public static func endings(from raw: [String: String]) -> [StyleCategory: StyleEnding] {
        var out: [StyleCategory: StyleEnding] = [:]
        for (k, v) in raw { if let c = StyleCategory(rawValue: k), let e = StyleEnding(rawValue: v), e != .asModel { out[c] = e } }
        return out
    }

    /// Pasa los ajustes (`categoryPrompts`, claves de texto) a la tabla que usa el controlador. Una clave desconocida se ignora.
    public static func table(from prompts: [String: String]) -> [StyleCategory: String] {
        var out: [StyleCategory: String] = [:]
        for (k, v) in prompts { if let c = StyleCategory(rawValue: k), !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out[c] = v } }
        return out
    }
}

/// F3b (5.9): cómo acaba el texto de una categoría. El modelo de 4B no cumple de forma fiable «sin punto final» (medido: 3 de 10 en mensajería con la
/// regla escrita en la instrucción), así que el final se asegura en código, al instante y sin modelo. `asModel` (de fábrica) no toca nada.
public enum StyleEnding: String, CaseIterable, Sendable, Identifiable {
    case asModel, none, always
    public var id: String { rawValue }

    public func apply(_ text: String) -> String {
        var t = text
        while let l = t.last, l.isWhitespace { t.removeLast() }
        guard let last = t.last else { return text }
        switch self {
        case .asModel: return text
        case .none:
            // Solo un punto suelto: «...» y «…» son una pausa, no un final de frase.
            if last == ".", !t.hasSuffix("..") { t.removeLast() }
            return t
        case .always:
            if ".?!…:;".contains(last) { return t }
            if last.isLetter || last.isNumber || ")]\"»”'’".contains(last) { return t + "." }
            return t
        }
    }
}
