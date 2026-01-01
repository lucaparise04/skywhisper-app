import Foundation

/// El código corto de cada fallo del motor, para el registro. El registro nunca lleva frases: antes `engine_failed` salía siempre
/// como `error=<redactado>` porque se le pasaba la frase en castellano de `description`, y Registros no distinguía un plazo vencido de una muerte.
extension EngineError {
    public var code: String {
        switch self {
        case .launchFailed: return "launch_failed"
        case .notRunning: return "not_running"
        case .timeout: return "timeout"
        case .died: return "died"
        case .tooManyRestarts: return "too_many_restarts"
        case .remote: return "remote"
        case .badResponse: return "bad_response"
        case .sealBroken: return "seal_broken"
        }
    }

    /// Todos los casos, con carga de ejemplo: de ellos sale la parte fija de cada frase (así el mapa no se desincroniza de `description`).
    private static let samples: [EngineError] = [
        .launchFailed("\u{1}"), .notRunning, .timeout(op: "\u{1}"), .died, .tooManyRestarts, .remote(code: "\u{1}"), .badResponse, .sealBroken,
    ]

    /// El código de una frase de `description` (entera o recortada a 40 letras, como la recibe `LogValue.code`); `nil` si no es de ningún fallo
    /// conocido. Solo devuelve el código: lo que traiga la frase detrás (una ruta, un mensaje) no pasa.
    public static func code(forDescription text: String) -> String? {
        for e in samples {
            let fixed = e.description.components(separatedBy: "\u{1}")[0]
            if text.hasPrefix(String(fixed.prefix(40))) { return e.code }
        }
        return nil
    }
}
