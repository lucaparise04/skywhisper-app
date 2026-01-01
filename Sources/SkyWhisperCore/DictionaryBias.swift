import Foundation
import SQLite3

/// Sesgo de vocabulario del dictado: los términos del diccionario del usuario, recortados al tope del motor **por frecuencia de uso**
/// en su propio historial (los de prueba, `source = 'bench'`, no cuentan). Lo recortado se informa; nunca se recorta en silencio.
public enum DictionaryBias {
    /// Cuántos dictados reales mencionan cada término (clave en minúsculas). Lectura pura: su propia conexión de solo lectura.
    public static func frequencies(terms: [String], historyURL: URL) -> [String: Int] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(historyURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else { sqlite3_close(db); return [:] }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 2000)
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT result FROM recording WHERE source <> 'bench'", -1, &st, nil) == SQLITE_OK, let st else { return [:] }
        defer { sqlite3_finalize(st) }
        let keys = terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty }
        var out: [String: Int] = [:]
        while sqlite3_step(st) == SQLITE_ROW {
            guard let c = sqlite3_column_text(st, 0) else { continue }
            let text = String(cString: c).lowercased()
            for k in keys where text.contains(k) { out[k, default: 0] += 1 }
        }
        return out
    }

    public static func build(vocabulary: [String], historyURL: URL?, maxTokens: Int = BiasBuilder.defaultMaxTokens,
                             countTokens: (String) throws -> Int) rethrows -> BiasResult {
        let freq = historyURL.map { frequencies(terms: vocabulary, historyURL: $0) } ?? [:]
        return try BiasBuilder.build(vocabulary: vocabulary, frequencies: freq, maxTokens: maxTokens, countTokens: countTokens)
    }
}
