import Foundation
// i18n:no-archivo patrón de muletillas por idioma: dato del motor, no sale en pantalla

/// ¿Hace falta el modelo de limpieza? Medido el 16-dic: de los últimos 3.000 dictados del usuario solo 90 llevan muletillas o repeticiones, y el
/// modelo tarda de 0,5 a 1,1 s en todos. Si el texto no trae ninguna señal, se pega tal cual (Whisper ya puntúa).
public enum CleanupNeed {
    private static let pattern = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])(?:"#
        // titubeos que nunca son palabra
        + #"e+h+m*|ehm+|m{2,}|mhm|u+h+m*|u+m+|"#
        // muletillas (es · it · en); las que también son palabras normales, solo con coma
        + #"o sea|es decir|digamos|bueno,|pues,|este,|a ver,|entonces,|¿?vale\?|cioè|diciamo|allora,|tipo,|you know|i mean|like,|well,"#
        + #")(?![\p{L}\p{N}])|(?<![\p{L}\p{N}])(?:e+h+|m{2,}),"#
        // la misma palabra, o las mismas dos o tres, dichas seguidas
        + #"|(?<![\p{L}\p{N}])((?:[\p{L}\p{N}]+[ ,…\.]+){0,2}[\p{L}\p{N}]+)[ ,…\.]+\1(?![\p{L}\p{N}])"#
        // arranque en falso marcado
        + #"|…|\.\.\.|-\s"#, options: [.caseInsensitive])

    /// Con una instrucción propia no se salta nunca: puede pedir otra cosa (un tono, un formato) en todos los dictados.
    public static func canSkip(_ s: Settings) -> Bool { s.cleanupPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public static func isNeeded(_ text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
