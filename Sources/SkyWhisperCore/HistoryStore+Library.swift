import Foundation
import SQLite3
// i18n:no-archivo SQL y mensajes de diagnóstico del historial: van al registro o a la consola

/// Fila tal como llega de una importación: `createdAt` es el **texto** de la app de origen (`AAAA-MM-DD HH:MM:SS.mmm`, UTC), que se
/// guarda sin pasar por `Date` para que la copia sea idéntica y el FTS también.
public struct RawRecording: Equatable, Sendable {
    public var id: String
    public var createdAt: String
    public var durationMs: Int
    public var route: String
    public var modelName: String
    public var processingMs: Int?
    public var language: String?
    public var rawResult: String
    public var result: String
    public var llmResult: String?
    public var wordCount: Int
    public var audioPath: String?
    public var source: String
    public var cleanupOutcome: String?
    public var pasteOutcome: String?
    public var timingsJson: String?

    public init(id: String, createdAt: String, durationMs: Int, route: String, modelName: String, processingMs: Int? = nil,
                language: String? = nil, rawResult: String, result: String, llmResult: String? = nil, wordCount: Int,
                audioPath: String? = nil, source: String = "migrated", cleanupOutcome: String? = nil,
                pasteOutcome: String? = nil, timingsJson: String? = nil) {
        self.cleanupOutcome = cleanupOutcome; self.pasteOutcome = pasteOutcome; self.timingsJson = timingsJson
        self.id = id; self.createdAt = createdAt; self.durationMs = durationMs; self.route = route; self.modelName = modelName
        self.processingMs = processingMs; self.language = language; self.rawResult = rawResult; self.result = result
        self.llmResult = llmResult; self.wordCount = wordCount; self.audioPath = audioPath; self.source = source
    }

    /// Lo que identifica el contenido de una fila para decidir si dos copias con el mismo `id` discrepan.
    public var contentSignature: String {
        [createdAt, String(durationMs), rawResult, result, llmResult ?? "\u{0}"].joined(separator: "\u{1F}")
    }
}

public struct InsertReport: Equatable, Sendable {
    public var inserted: Int
    public var ignored: Int
}

/// Filtro común de la Biblioteca: texto (FTS), rango de fechas `[from, to)` y origen.
public struct HistoryFilter: Equatable, Sendable {
    public var text: String?
    public var from: Date?
    public var to: Date?
    public var sources: Set<String>?
    public var excludeSources: Set<String> = []
    /// `true` = la búsqueda de la ventana: cada palabra vale como principio de palabra («propu» encuentra «propuesta»).
    /// `false` = la forma exacta, sin prefijo: no cambia.
    public var prefix = false
    public init(text: String? = nil, from: Date? = nil, to: Date? = nil, sources: Set<String>? = nil,
                excludeSources: Set<String> = [], prefix: Bool = false) {
        self.text = text; self.from = from; self.to = to; self.sources = sources; self.excludeSources = excludeSources; self.prefix = prefix
    }
    /// La Biblioteca oculta las filas de prueba por omisión.
    public static let library = HistoryFilter(excludeSources: ["bench"])
    public static let all = HistoryFilter()
    public func withText(_ t: String?) -> HistoryFilter { var f = self; f.text = t; return f }
    public func withPrefix(_ on: Bool = true) -> HistoryFilter { var f = self; f.prefix = on; return f }
}

/// Posición en la lista (más nuevos primero): el último `(createdAt, id)` ya entregado.
public struct HistoryCursor: Equatable, Sendable {
    public var createdAt: String
    public var id: String
    public init(createdAt: String, id: String) { self.createdAt = createdAt; self.id = id }
}

public struct HistoryPage: Sendable {
    public var rows: [RecordingRow]
    /// `nil` si no quedan más filas.
    public var next: HistoryCursor?
}

/// Cifras de comprobación de un historial (solo números y el veredicto de `integrity_check`).
public struct HistorySummary: Equatable, Sendable {
    public var rows = 0
    public var distinctIds = 0
    public var withLlmResult = 0
    public var ftsRows = 0
    public var migrated = 0
    public var languageNull = 0
    public var withAudio = 0
    public var integrity = ""
    public var duplicatesById: Int { rows - distinctIds }
}

public struct HistoryStats: Equatable, Sendable {
    public var dictations = 0
    public var words = 0
    public var speakingMs = 0
    /// Dictados por día local (`AAAA-MM-DD`) en la zona horaria inyectada.
    public var perDay: [String: Int] = [:]
}

extension HistoryStore {
    /// Consulta FTS5 saneada: cada palabra entre comillas dobles, unidas con AND implícito. Sin `prefix` es la misma forma que la
    /// forma exacta de siempre (`"término"`). Con `prefix`, cada palabra lleva `*`
    /// (`"propu"*`): la búsqueda de la ventana, que corre a cada letra. `nil` si no queda ninguna palabra.
    public static func sanitizedMatch(_ text: String, prefix: Bool = false) -> String? {
        // Un carácter de control (el NUL de un pegado, p. ej.) corta la consulta en C y SQLite dice «unterminated string»: separa palabras.
        let cleaned = String(String.UnicodeScalarView(text.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : $0 }))
        let words = cleaned.split(whereSeparator: { $0.isWhitespace }).map { $0.replacingOccurrences(of: "\"", with: "") }
            .filter { !$0.isEmpty }
        // Una «palabra» sin letras ni cifras (`*`, `🚀`, `-`) no es un principio de nada: va exacta, como siempre, y no rompe la consulta.
        func term(_ w: String) -> String { "\"\(w)\"" + (prefix && w.contains(where: { $0.isLetter || $0.isNumber }) ? "*" : "") }
        return words.isEmpty ? nil : words.map(term).joined(separator: " ")
    }

    // MARK: inserción por lotes (migración y recuperación)

    /// Inserta por lotes **en una sola transacción**. Con `replace == false` (lo normal) es `INSERT OR IGNORE`: una fila que ya
    /// está no se toca. Devuelve cuántas entraron de verdad (cambio real de la tabla, no filas intentadas).
    /// `replace == true` es **solo** el instrumento del control negativo de B1: pisa lo que ya había.
    public func insertMigrated(_ rows: [RawRecording], replace: Bool = false) throws -> InsertReport {
        lock.lock(); defer { lock.unlock() }
        let verb = replace ? "INSERT OR REPLACE" : "INSERT OR IGNORE"
        let sql = """
        \(verb) INTO recording(id, createdAt, durationMs, route, modelName, processingMs, language, rawResult, result,
          llmResult, wordCount, audioPath, source, cleanupOutcome, pasteOutcome, timingsJson)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        """
        try exec("BEGIN IMMEDIATE")
        var changes = 0
        var before = 0
        do {
            before = Int(try scalar("SELECT count(*) FROM recording") ?? "0") ?? 0
            try withStatement(sql) { st in
                for r in rows {
                    sqlite3_reset(st); sqlite3_clear_bindings(st)
                    bindText(st, 1, r.id); bindText(st, 2, r.createdAt); sqlite3_bind_int64(st, 3, Int64(r.durationMs))
                    bindText(st, 4, r.route); bindText(st, 5, r.modelName); bindInt(st, 6, r.processingMs)
                    bindText(st, 7, r.language); bindText(st, 8, r.rawResult); bindText(st, 9, r.result)
                    bindText(st, 10, r.llmResult); sqlite3_bind_int64(st, 11, Int64(r.wordCount))
                    bindText(st, 12, r.audioPath); bindText(st, 13, r.source)
                    bindText(st, 14, r.cleanupOutcome); bindText(st, 15, r.pasteOutcome); bindText(st, 16, r.timingsJson)
                    guard sqlite3_step(st) == SQLITE_DONE else { throw HistoryError.sql(lastError()) }
                    changes += Int(sqlite3_changes(db))
                }
            }
            let after = Int(try scalar("SELECT count(*) FROM recording") ?? "0") ?? 0
            // Control interno: lo que contó SQLite y lo que cambió la tabla deben coincidir. Con `replace`, una fila pisada
            // cuenta como un cambio pero no hace crecer la tabla, así que solo se exige sin `replace`.
            if !replace, after - before != changes { throw HistoryError.sql("recuento incoherente: \(after - before) frente a \(changes)") }
            try exec("COMMIT")
            let inserted = replace ? after - before : changes
            return InsertReport(inserted: inserted, ignored: rows.count - changes)
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    // MARK: consulta de la Biblioteca

    private func whereClause(_ f: HistoryFilter) -> (sql: String, binds: [String])? {
        var parts: [String] = [], binds: [String] = []
        if let t = f.text, let m = HistoryStore.sanitizedMatch(t, prefix: f.prefix) {
            parts.append("r.id IN (SELECT recordingId FROM recording_fts WHERE recording_fts MATCH ?)"); binds.append(m)
        }
        if let a = f.from { parts.append("r.createdAt >= ?"); binds.append(HistoryStore.dateFormat.string(from: a)) }
        if let b = f.to { parts.append("r.createdAt < ?"); binds.append(HistoryStore.dateFormat.string(from: b)) }
        if let s = f.sources {
            if s.isEmpty { return nil }
            parts.append("r.source IN (\(s.map { _ in "?" }.joined(separator: ",")))"); binds += s.sorted()
        }
        if !f.excludeSources.isEmpty {
            parts.append("r.source NOT IN (\(f.excludeSources.map { _ in "?" }.joined(separator: ",")))"); binds += f.excludeSources.sorted()
        }
        return (parts.isEmpty ? "1=1" : parts.joined(separator: " AND "), binds)
    }

    /// Una página, más nuevos primero, por cursor `(createdAt, id)`: el coste no crece con la posición (nada de `OFFSET`).
    public func page(after cursor: HistoryCursor? = nil, limit: Int = 100, filter: HistoryFilter = .library) throws -> HistoryPage {
        lockFlushing(); defer { lock.unlock() }
        guard var w = whereClause(filter) else { return HistoryPage(rows: [], next: nil) }
        if let c = cursor {
            w.sql += " AND (r.createdAt < ? OR (r.createdAt = ? AND r.id < ?))"
            w.binds += [c.createdAt, c.createdAt, c.id]
        }
        let n = max(1, limit)
        let got = try queryRaw("SELECT r.* FROM recording r WHERE \(w.sql) ORDER BY r.createdAt DESC, r.id DESC LIMIT \(n + 1)",
                               binds: w.binds)
        let slice = Array(got.prefix(n))
        let next = got.count > n ? slice.last.map { HistoryCursor(createdAt: $0.createdAtText, id: $0.row.id) } : nil
        return HistoryPage(rows: slice.map(\.row), next: next)
    }

    /// Filas que cumplen el filtro (la cuenta de la Biblioteca y la de las comprobaciones de búsqueda).
    public func count(filter: HistoryFilter) throws -> Int {
        lockFlushing(); defer { lock.unlock() }
        guard let w = whereClause(filter) else { return 0 }
        var n = 0
        try withStatement("SELECT count(*) FROM recording r WHERE \(w.sql)") { st in
            for (i, b) in w.binds.enumerated() { bindText(st, Int32(i + 1), b) }
            if sqlite3_step(st) == SQLITE_ROW { n = Int(sqlite3_column_int64(st, 0)) }
        }
        return n
    }

    /// Ids que cumplen el filtro (para comparar conjuntos con la referencia).
    public func ids(filter: HistoryFilter) throws -> Set<String> {
        lockFlushing(); defer { lock.unlock() }
        guard let w = whereClause(filter) else { return [] }
        var out = Set<String>()
        try withStatement("SELECT r.id FROM recording r WHERE \(w.sql)") { st in
            for (i, b) in w.binds.enumerated() { bindText(st, Int32(i + 1), b) }
            while sqlite3_step(st) == SQLITE_ROW { if let s = text(st, 0) { out.insert(s) } }
        }
        return out
    }

    /// Filas por id, en el orden pedido (los ids que no existen se omiten).
    public func fetch(ids: [String]) throws -> [RecordingRow] {
        lockFlushing(); defer { lock.unlock() }
        var out: [RecordingRow] = []
        var start = 0
        while start < ids.count {
            let chunk = Array(ids[start..<min(start + 500, ids.count)]); start += 500
            let marks = chunk.map { _ in "?" }.joined(separator: ",")
            let byId = Dictionary(try query("SELECT * FROM recording WHERE id IN (\(marks))", binds: chunk).map { ($0.id, $0) },
                                  uniquingKeysWith: { a, _ in a })
            out += chunk.compactMap { byId[$0] }
        }
        return out
    }

    /// Para Inicio: dictados, palabras y tiempo hablado en `[from, to)`, y dictados por día en la zona horaria dada
    /// (inyectada: las pruebas no dependen de la del equipo). Las filas de prueba (`bench`) no cuentan.
    public func stats(from: Date, to: Date, timeZone: TimeZone = .current) throws -> HistoryStats {
        lockFlushing(); defer { lock.unlock() }
        var s = HistoryStats()
        // El día local se calcula **dentro de SQLite** (`date(createdAt, '±N seconds')`), un grupo por día, en vez de leer y dar
        // formato a cada fila (468 ms con 10.000 filas). La zona cambia de desfase en los cambios de horario: el rango se parte en tramos de
        // desfase constante, así cada fila usa el desfase de SU instante (igual que antes, día a día).
        var cursor = from
        while cursor < to {
            var end = timeZone.nextDaylightSavingTimeTransition(after: cursor) ?? to
            if end <= cursor || end > to { end = to }
            let offset = timeZone.secondsFromGMT(for: cursor)
            try withStatement("""
            SELECT date(createdAt, ?), count(*), coalesce(sum(wordCount), 0), coalesce(sum(durationMs), 0) FROM recording
            WHERE createdAt >= ? AND createdAt < ? AND source <> 'bench' GROUP BY 1
            """) { st in
                bindText(st, 1, (offset >= 0 ? "+" : "") + "\(offset) seconds")
                bindText(st, 2, HistoryStore.dateFormat.string(from: cursor)); bindText(st, 3, HistoryStore.dateFormat.string(from: end))
                while sqlite3_step(st) == SQLITE_ROW {
                    let n = int(st, 1) ?? 0
                    s.dictations += n; s.words += int(st, 2) ?? 0; s.speakingMs += int(st, 3) ?? 0
                    if let day = text(st, 0) { s.perDay[day, default: 0] += n }
                }
            }
            cursor = end
        }
        return s
    }

    /// Todas las filas con su `createdAt` en texto (para publicar: el origen se copia sin pasar por `Date`).
    public func allRaw() throws -> [RawRecording] {
        lockFlushing(); defer { lock.unlock() }
        return try queryRaw("SELECT * FROM recording ORDER BY createdAt, id", binds: []).map { (row, created) in
            RawRecording(id: row.id, createdAt: created, durationMs: row.durationMs, route: row.route, modelName: row.modelName,
                         processingMs: row.processingMs, language: row.language, rawResult: row.rawResult, result: row.result,
                         llmResult: row.llmResult, wordCount: row.wordCount, audioPath: row.audioPath, source: row.source,
                         cleanupOutcome: row.cleanupOutcome, pasteOutcome: row.pasteOutcome, timingsJson: row.timingsJson)
        }
    }

    /// Pone la ruta del audio **solo donde está vacía** (nunca pisa una ruta ya guardada). Devuelve cuántas filas cambió.
    public func linkAudio(_ links: [(id: String, path: String)]) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        try exec("BEGIN IMMEDIATE")
        var n = 0
        do {
            try withStatement("UPDATE recording SET audioPath = ? WHERE id = ? AND audioPath IS NULL") { st in
                for l in links {
                    sqlite3_reset(st); sqlite3_clear_bindings(st)
                    bindText(st, 1, l.path); bindText(st, 2, l.id)
                    guard sqlite3_step(st) == SQLITE_DONE else { throw HistoryError.sql(lastError()) }
                    n += Int(sqlite3_changes(db))
                }
            }
            try exec("COMMIT")
        } catch { try? exec("ROLLBACK"); throw error }
        return n
    }

    public func summary() throws -> HistorySummary {
        lockFlushing(); defer { lock.unlock() }
        func n(_ sql: String) throws -> Int { Int(try scalar(sql) ?? "0") ?? 0 }
        var s = HistorySummary()
        s.rows = try n("SELECT count(*) FROM recording"); s.distinctIds = try n("SELECT count(DISTINCT id) FROM recording")
        s.withLlmResult = try n("SELECT count(*) FROM recording WHERE llmResult IS NOT NULL AND trim(llmResult) <> ''")
        s.ftsRows = try n("SELECT count(*) FROM recording_fts"); s.migrated = try n("SELECT count(*) FROM recording WHERE source = 'migrated'")
        s.languageNull = try n("SELECT count(*) FROM recording WHERE language IS NULL")
        s.withAudio = try n("SELECT count(*) FROM recording WHERE audioPath IS NOT NULL")
        s.integrity = try scalar("PRAGMA integrity_check") ?? "?"
        return s
    }

    /// Copia consistente de la base viva (API de copia en línea de SQLite: no exige cerrar a quien la tiene abierta).
    public func backup(to url: URL) throws {
        lockFlushing(); defer { lock.unlock() }
        var dest: OpaquePointer?
        guard sqlite3_open_v2(url.path, &dest, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(dest); throw HistoryError.open("respaldo")
        }
        defer { sqlite3_close(dest); chmod(url.path, 0o600) }
        guard let b = sqlite3_backup_init(dest, "main", db, "main") else { throw HistoryError.sql("respaldo: \(String(cString: sqlite3_errmsg(dest)))") }
        var rc = sqlite3_backup_step(b, -1)
        var waits = 0
        while (rc == SQLITE_BUSY || rc == SQLITE_LOCKED) && waits < 50 { sqlite3_sleep(100); rc = sqlite3_backup_step(b, -1); waits += 1 }
        sqlite3_backup_finish(b)
        guard rc == SQLITE_DONE else { throw HistoryError.sql("respaldo falló (\(rc))") }
    }
}
