import Foundation
// i18n:no-archivo expresión regular de la limpieza de texto: no sale en pantalla

/// Limpieza por reglas: el suelo de la limpieza (fase 3), sin modelo. Solo toca espacios y signos: **nunca añade, quita ni
/// cambia una palabra** (con `WordMatch.normalize` la entrada y la salida dan las mismas palabras, en el mismo orden).
///
/// Reglas: espacios repetidos → uno; sin espacio antes de `, . ; : ! ? … ) ] » %`; sin espacio después de `( [ « ¿ ¡`;
/// un espacio después de `, ;` cuando sigue una letra («hola,mundo» → «hola, mundo»; los puntos y los `?` no se tocan para no
/// romper «scalasai.com», «3.5» ni «a?b=1»); y, solo si se pide, mayúscula inicial. Por omisión **no** pone mayúscula inicial (`mode.autocapitalize` viene en falso).
/// Es lo habitual en dictados.
public struct RuleCleaner: Sendable {
    public var capitalizeFirst: Bool
    public init(capitalizeFirst: Bool = false) { self.capitalizeFirst = capitalizeFirst }

    public func clean(_ text: String) -> String {
        var s = text
        s = s.replacingOccurrences(of: "[ \\t\\x{00A0}]+", with: " ", options: .regularExpression)       // espacios repetidos
        s = s.replacingOccurrences(of: " ?\\n ?", with: "\n", options: .regularExpression)               // sin espacios junto a un salto
        s = s.replacingOccurrences(of: " +([,.;:!?…)\\]»%])", with: "$1", options: .regularExpression)   // antes de cerrar
        s = s.replacingOccurrences(of: "([(\\[«¿¡]) +", with: "$1", options: .regularExpression)         // después de abrir
        s = s.replacingOccurrences(of: "([,;])(\\p{L})", with: "$1 $2", options: .regularExpression)   // falta el espacio
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if capitalizeFirst, let i = s.firstIndex(where: { $0.isLetter }) {
            s.replaceSubrange(i...i, with: String(s[i]).uppercased())
        }
        return s
    }
}
