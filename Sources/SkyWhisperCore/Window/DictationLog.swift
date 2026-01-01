import Foundation

/// La línea que deja un dictado que salió bien : «Dictado pegado» con sus tiempos y SIN texto.
/// Antes un dictado correcto no escribía nada y Registros solo enseñaba lo raro: no servía para ver si todo fue bien.
public enum DictationLog {
    /// `words=24 lang=es release_to_text_ms=1374 engine_ms=691 clean_ms=559 paste_ms=53`. Solo cifras y códigos; lo que falte, no sale.
    public static func fields(for row: RecordingRow) -> [String: LogValue] {
        var f: [String: LogValue] = ["words": .int(row.wordCount)]
        if let l = row.language, !l.isEmpty { f["lang"] = .code(l.lowercased()) }
        if let j = row.timingsJson, let d = j.data(using: .utf8), let t = try? JSONDecoder().decode(Timings.self, from: d) {
            if let v = t.releaseToText { f["release_to_text_ms"] = .int(v) }
            if let v = t.engine { f["engine_ms"] = .int(v) }
            if let v = t.clean { f["clean_ms"] = .int(v) }
            if let v = t.paste { f["paste_ms"] = .int(v) }
        }
        return f
    }
}
