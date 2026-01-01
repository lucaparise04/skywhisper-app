import Foundation

/// Sustituciones exactas del diccionario, aplicadas al texto transcrito ANTES de la limpieza (el orden habitual en los dictados:
/// transcribir → sustituciones → limpieza → pegar).
///
/// Regla medida contra un historial real (8 252 dictados sin limpieza con modelo, `rawResult` → `result`): sin distinguir
/// mayúsculas y **como palabra entera** (la coincidencia no puede empezar ni acabar dentro de otra palabra). Con esa regla no queda
/// ningún dictado que la otra app cambiara y esta no; la variante «subcadena» da 14 coincidencias de más.
/// Se aplican de la más larga a la más corta (empate: el orden de la lista) para que «a b» gane a «a» cuando ambas casan.
public enum ReplacementApplier {
    /// La clave con la que el aplicador distingue dos reemplazos: solo las mayúsculas y los espacios de los bordes se pliegan, así que «año»/«ano»,
    /// «si»/«sí» y «tu»/«tú» son distintos (como al dictar). La usa el Diccionario para detectar repetidos.
    public static func key(_ original: String) -> String {
        canon(original).trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive], locale: nil)
    }

    /// El mismo texto para quien lo lee es el mismo para el aplicador. Forma compuesta (NFC: una «ñ» pegada desde un nombre de archivo o un PDF a
    /// veces llega descompuesta, n + ~) y un solo apóstrofo (el campo de texto de macOS escribe ’; Whisper, '). Se normaliza igual al guardar (clave de repetidos) y al aplicar.
    static func canon(_ s: String, apostrophes unify: Bool = true) -> String {
        var t = s.precomposedStringWithCanonicalMapping
        if unify { for a in apostrophes where a != "'" { t = t.replacingOccurrences(of: a, with: "'") } }
        return t
    }

    private static let apostrophes = ["'", "\u{2019}", "\u{2018}", "\u{02BC}", "\u{2032}"]
    private static let apostropheClass = "['\u{2019}\u{2018}\u{02BC}\u{2032}]"

    /// El aplicador solo toca lo que reemplaza. Los apóstrofos y las comillas del resto del texto se quedan como están: el patrón casa
    /// cualquiera de las cinco formas (clase de caracteres) en vez de reescribir el texto. Sin ninguna coincidencia, se devuelve el texto tal cual llegó
    /// (la forma compuesta NFC de la «ñ» solo se usa para casar).
    public static func apply(_ text: String, replacements: [Replacement]) -> String {
        let start = canon(text, apostrophes: false)
        var s = start
        let ordered = replacements.enumerated()
            .filter { !$0.element.original.trimmingCharacters(in: .whitespaces).isEmpty }
            .sorted { a, b in
                let la = a.element.original.count, lb = b.element.original.count
                return la != lb ? la > lb : a.offset < b.offset
            }
        for (_, r) in ordered {
            let original = canon(r.original, apostrophes: false).trimmingCharacters(in: .whitespacesAndNewlines)
            var escaped = NSRegularExpression.escapedPattern(for: original)
            for a in apostrophes { escaped = escaped.replacingOccurrences(of: a, with: apostropheClass) }
            let pattern = "(?<![\\p{L}\\p{N}_])" + escaped + "(?![\\p{L}\\p{N}_])"
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s),
                                            withTemplate: NSRegularExpression.escapedTemplate(for: r.with))
        }
        return s == start ? text : s
    }
}
