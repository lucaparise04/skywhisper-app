import Foundation
import SQLite3

/// Consultas del reintento de un dictado y de la recuperación de audios. Archivo propio: el resto de `HistoryStore*.swift` es de lo demás.
extension HistoryStore {
    /// Sustituye la fila con ese `id` por `r` (misma `id`) en UNA transacción. La búsqueda de texto completo no tiene disparador de
    /// actualización, así que se borra y se vuelve a insertar: o queda la fila nueva o queda la vieja, nunca ninguna.
    public func replace(_ r: RecordingRow) throws {
        lock.lock(); defer { lock.unlock() }
        try exec("BEGIN IMMEDIATE")
        do {
            try withStatement("DELETE FROM recording WHERE id = ?") { st in
                bindText(st, 1, r.id)
                guard sqlite3_step(st) == SQLITE_DONE else { throw HistoryError.sql(lastError()) }
            }
            try insertLocked(r, orIgnore: false)      // el mismo INSERT de siempre: un campo nuevo no se pierde al reintentar
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    /// Los `id` de las filas y las rutas de audio que ya tienen fila (para saber qué carpetas de `recordings/` están huérfanas).
    public func audioReferences() throws -> (ids: Set<String>, audioPaths: Set<String>) {
        lock.lock(); defer { lock.unlock() }
        var ids = Set<String>(), paths = Set<String>()
        try withStatement("SELECT id, audioPath FROM recording") { st in
            while true {
                let rc = sqlite3_step(st)
                if rc == SQLITE_DONE { break }
                guard rc == SQLITE_ROW else { throw HistoryError.sql(lastError()) }
                if let id = text(st, 0) { ids.insert(id) }
                if let p = text(st, 1) { paths.insert(p) }
            }
        }
        return (ids, paths)
    }
}

extension RecordingRow {
    /// Un dictado cuyo audio está guardado pero no tiene texto: falló el motor, no cupo en la cola o se recuperó tras una caída.
    /// La Biblioteca lo marca y ofrece «Reintentar».
    public var awaitsTranscription: Bool {
        pasteOutcome == "failed" && rawResult.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && audioPath != nil
    }

    /// Se reintentó y el audio no tenía voz: sin texto y sin nada que reintentar.
    public var wasSilent: Bool {
        pasteOutcome == "none" && rawResult.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && audioPath != nil
    }
}
