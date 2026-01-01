import Foundation
import SQLite3
// i18n:no-archivo SQL y errores internos del historial: van al registro, no a la pantalla

public struct RecordingRow: Equatable, Sendable {
    public var id: String
    public var createdAt: Date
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
    /// Lo que se corrigió por reglas sobre lo transcrito: nombres y rectificaciones, en JSON (`Corrections`). `nil` = nada.
    public var correctionsJson: String?
    /// El texto que el usuario corrigió a mano en la Biblioteca: si existe, es el texto final. Lo transcrito (`rawResult`) y lo que se
    /// pegó (`result`, `llmResult`) no se tocan.
    public var editedResult: String?

    public init(id: String = UUID().uuidString, createdAt: Date = Date(), durationMs: Int, route: String = "local",
                modelName: String, processingMs: Int? = nil, language: String? = nil, rawResult: String,
                result: String? = nil, llmResult: String? = nil, wordCount: Int? = nil, audioPath: String? = nil,
                source: String = "dictation", cleanupOutcome: String? = nil, pasteOutcome: String? = nil,
                timingsJson: String? = nil, correctionsJson: String? = nil, editedResult: String? = nil) {
        self.correctionsJson = correctionsJson; self.editedResult = editedResult
        self.id = id; self.createdAt = createdAt; self.durationMs = durationMs; self.route = route
        self.modelName = modelName; self.processingMs = processingMs; self.language = language
        self.rawResult = rawResult; self.result = result ?? rawResult; self.llmResult = llmResult
        self.wordCount = wordCount ?? rawResult.split(whereSeparator: { $0.isWhitespace }).count
        self.audioPath = audioPath; self.source = source; self.cleanupOutcome = cleanupOutcome
        self.pasteOutcome = pasteOutcome; self.timingsJson = timingsJson
    }
}

extension RecordingRow {
    /// Fila a partir de lo que informó el motor. El idioma es **el detectado**, nunca el ajustado ni uno inventado (otras apps de dictado lo
    /// dejan siempre nulo): si el motor no informa idioma, queda nulo.
    public init(transcription t: TranscriptionResult, durationMs: Int, modelName: String, audioPath: String? = nil,
                source: String = "dictation", timingsJson: String? = nil) {
        self.init(durationMs: durationMs, modelName: modelName, processingMs: t.engineMs, language: t.language,
                  rawResult: t.text, audioPath: audioPath, source: source, timingsJson: timingsJson)
    }
}

public enum HistoryError: Error, CustomStringConvertible {
    case open(String), sql(String), newerSchema(Int)
    public var description: String {
        switch self {
        case .open(let m): return "no se pudo abrir el historial: \(m)"
        case .sql(let m): return "error de SQLite: \(m)"
        case .newerSchema(let v): return "el historial es de una versión más nueva (user_version=\(v))"
        }
    }
}

/// Historial en SQLite del sistema: envoltura propia, WAL, migraciones por `PRAGMA user_version`.
/// Columnas heredadas de la app de origen, con el mismo nombre y tipo (importar una fila es una inserción).
public final class HistoryStore: @unchecked Sendable {
    public static let schemaVersion = 1
    public static let defaultFtsTokenizer = "porter unicode61"
    let ftsTokenizer: String
    var db: OpaquePointer?
    let lock = NSLock()
    /// Dónde vive la base (lo necesitan la cola de escritura, su archivo de espera y la reserva de emergencia).
    public let url: URL
    let busyTimeoutMs: Int32
    /// Cola de filas por guardar: el dictado entrega la fila y sigue; aquí se reintenta hasta que entre.
    let outbox = HistoryOutbox()
    /// Avisos para el usuario (filas que esperan, disco casi lleno). `nil` = nadie los enseña (pruebas, herramientas).
    public var notices: NoticeCenter?
    /// Código de SQLite del último fallo al insertar (bajo `lock`): distingue «base ocupada» de «disco lleno».
    var lastFailureCode: Int32 = 0
    static let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    /// `readOnly`: abre sin crear ni migrar nada (la ventana de `publicar --simular` y las lecturas de comprobación).
    /// `ftsTokenizer`: solo cambia en el control negativo `--variante fts-sin-porter` (la búsqueda debe dejar de coincidir con la de referencia).
    /// `pendingURL`: el archivo aparte donde esperan las filas que no entraron (por omisión, junto a la base). `reserveBytes`: reserva de
    /// emergencia para el disco lleno (0 = sin reserva; las herramientas de migración no la necesitan).
    public init(url: URL, readOnly: Bool = false, ftsTokenizer: String = HistoryStore.defaultFtsTokenizer, busyTimeoutMs: Int32 = 5_000,
                pendingURL: URL? = nil, reserveBytes: Int = HistoryStore.defaultReserveBytes) throws {
        self.ftsTokenizer = ftsTokenizer
        self.url = url; self.busyTimeoutMs = busyTimeoutMs
        outbox.pendingURL = pendingURL ?? url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".pendiente.jsonl")
        outbox.reserveURL = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".reserva")
        outbox.reserveBytes = readOnly ? 0 : reserveBytes
        if !readOnly {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        var handle: OpaquePointer?
        var flags = readOnly ? (SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX)
                             : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX)
        var target = url.path
        if readOnly, !FileManager.default.fileExists(atPath: url.path + "-wal"), !FileManager.default.fileExists(atPath: url.path + "-shm") {
            // Base en reposo (sin `-wal` ni `-shm`): una apertura de solo lectura de una base WAL podría crearlos. `immutable=1`
            // no toca nada en la carpeta (no hay WAL que perder porque no existe). Con `-wal`/`-shm` se abre normal y se ve el WAL.
            var allowed = CharacterSet.urlPathAllowed; allowed.remove(charactersIn: "?#%")
            target = "file:" + (url.path.addingPercentEncoding(withAllowedCharacters: allowed) ?? url.path) + "?immutable=1"
            flags |= SQLITE_OPEN_URI
        }
        guard sqlite3_open_v2(target, &handle, flags, nil) == SQLITE_OK else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "desconocido"
            sqlite3_close(handle)
            throw HistoryError.open(msg)
        }
        db = handle
        sqlite3_busy_timeout(db, busyTimeoutMs)
        if readOnly {
            let v = try Int(scalar("PRAGMA user_version") ?? "0") ?? 0
            if v > HistoryStore.schemaVersion { throw HistoryError.newerSchema(v) }
            return
        }
        for suffix in ["", "-wal", "-shm"] {
            let p = url.path + suffix
            if FileManager.default.fileExists(atPath: p) { chmod(p, 0o600) }
        }
        try exec("PRAGMA journal_mode=WAL")
        try exec("PRAGMA synchronous=NORMAL")
        try migrate()
        for suffix in ["-wal", "-shm"] where FileManager.default.fileExists(atPath: url.path + suffix) {
            chmod(url.path + suffix, 0o600)
        }
        ensureReserve()
        recoverPending()
    }

    /// La reserva vive lo que vive el almacén (se crea al abrir): así las copias de trabajo y de prueba no dejan 4 MB cada una por el disco.
    deinit {
        spillNow()
        if outbox.reserveBytes > 0, let r = outbox.reserveURL { try? FileManager.default.removeItem(at: r) }
        sqlite3_close(db)
    }

    private func migrate() throws {
        let v = try Int(scalar("PRAGMA user_version") ?? "0") ?? 0
        if v > HistoryStore.schemaVersion { throw HistoryError.newerSchema(v) }
        if v < 1 {
            try exec("BEGIN")
            do {
                try exec("""
                CREATE TABLE IF NOT EXISTS recording(
                  id TEXT PRIMARY KEY NOT NULL,
                  createdAt DATETIME NOT NULL,
                  durationMs INTEGER NOT NULL,
                  route TEXT NOT NULL,
                  modelName TEXT NOT NULL,
                  processingMs INTEGER,
                  language TEXT,
                  rawResult TEXT NOT NULL,
                  result TEXT NOT NULL,
                  llmResult TEXT,
                  wordCount INTEGER NOT NULL,
                  audioPath TEXT,
                  source TEXT NOT NULL DEFAULT 'dictation',
                  cleanupOutcome TEXT,
                  pasteOutcome TEXT,
                  timingsJson TEXT)
                """)
                try exec("CREATE INDEX IF NOT EXISTS recording_on_createdAt ON recording(createdAt)")
                try exec("""
                CREATE VIRTUAL TABLE IF NOT EXISTS recording_fts USING fts5(
                  recordingId UNINDEXED, rawResult, result, llmResult, tokenize='\(ftsTokenizer)')
                """)
                try exec("""
                CREATE TRIGGER IF NOT EXISTS recording_after_insert AFTER INSERT ON recording BEGIN
                  INSERT INTO recording_fts(recordingId, rawResult, result, llmResult)
                  VALUES (new.id, new.rawResult, new.result, new.llmResult);
                END
                """)
                try exec("""
                CREATE TRIGGER IF NOT EXISTS recording_after_delete AFTER DELETE ON recording BEGIN
                  DELETE FROM recording_fts WHERE recordingId = old.id;
                END
                """)
                try exec("PRAGMA user_version = \(HistoryStore.schemaVersion)")
                try exec("COMMIT")
            } catch {
                try? exec("ROLLBACK")
                throw error
            }
        }
        try addCorrectionsColumnIfMissing()
        try addEditedColumnIfMissing()
    }

    /// `editedResult` (el texto corregido a mano) se añade igual que `correctionsJson`: sin subir `user_version`, idempotente.
    private func addEditedColumnIfMissing() throws {
        var has = false
        try withStatement("PRAGMA table_info(recording)") { st in
            while sqlite3_step(st) == SQLITE_ROW { if text(st, 1) == "editedResult" { has = true } }
        }
        if !has { try exec("ALTER TABLE recording ADD COLUMN editedResult TEXT") }
    }

    /// La columna `correctionsJson` se añade **sin subir `user_version`**: una app anterior sigue abriendo este historial (lee solo
    /// sus 16 columnas por posición) y esta lee el de antes (la columna falta: `nil`). Idempotente.
    private func addCorrectionsColumnIfMissing() throws {
        var has = false
        try withStatement("PRAGMA table_info(recording)") { st in
            while sqlite3_step(st) == SQLITE_ROW { if text(st, 1) == "correctionsJson" { has = true } }
        }
        if !has { try exec("ALTER TABLE recording ADD COLUMN correctionsJson TEXT") }
    }

    // MARK: API

    public func insert(_ r: RecordingRow) throws {
        lock.lock(); defer { lock.unlock() }
        try insertLocked(r, orIgnore: false)
    }

    /// Con `lock` tomado. `orIgnore`: una fila cuyo `id` ya está no se toca (la cola reintenta sin duplicar).
    func insertLocked(_ r: RecordingRow, orIgnore: Bool) throws {
        let sql = """
        INSERT \(orIgnore ? "OR IGNORE " : "")INTO recording(id, createdAt, durationMs, route, modelName, processingMs, language, rawResult, result,
          llmResult, wordCount, audioPath, source, cleanupOutcome, pasteOutcome, timingsJson, correctionsJson, editedResult)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        """
        try withStatement(sql) { st in
            bindText(st, 17, r.correctionsJson); bindText(st, 18, r.editedResult)
            bindText(st, 1, r.id); bindText(st, 2, HistoryStore.dateFormat.string(from: r.createdAt))
            sqlite3_bind_int64(st, 3, Int64(r.durationMs)); bindText(st, 4, r.route); bindText(st, 5, r.modelName)
            bindInt(st, 6, r.processingMs); bindText(st, 7, r.language); bindText(st, 8, r.rawResult)
            bindText(st, 9, r.result); bindText(st, 10, r.llmResult); sqlite3_bind_int64(st, 11, Int64(r.wordCount))
            bindText(st, 12, r.audioPath); bindText(st, 13, r.source); bindText(st, 14, r.cleanupOutcome)
            bindText(st, 15, r.pasteOutcome); bindText(st, 16, r.timingsJson)
            guard sqlite3_step(st) == SQLITE_DONE else { lastFailureCode = sqlite3_errcode(db); throw HistoryError.sql(lastError()) }
        }
    }

    public func count() throws -> Int {
        lockFlushing(); defer { lock.unlock() }
        return Int(try scalar("SELECT count(*) FROM recording") ?? "0") ?? 0
    }

    public func fetch(id: String) throws -> RecordingRow? {
        lockFlushing(); defer { lock.unlock() }
        return try query("SELECT * FROM recording WHERE id = ?", binds: [id]).first
    }

    /// Búsqueda de texto completo (FTS5 con `porter unicode61`). `match` es una consulta FTS5 ya saneada por quien llama.
    public func search(_ match: String, limit: Int = 50) throws -> [RecordingRow] {
        lockFlushing(); defer { lock.unlock() }
        return try query("""
        SELECT r.* FROM recording r JOIN recording_fts f ON f.recordingId = r.id
        WHERE recording_fts MATCH ? ORDER BY r.createdAt DESC LIMIT \(max(1, limit))
        """, binds: [match])
    }

    public func delete(id: String) throws {
        lockFlushing(); defer { lock.unlock() }
        try withStatement("DELETE FROM recording WHERE id = ?") { st in
            bindText(st, 1, id)
            guard sqlite3_step(st) == SQLITE_DONE else { throw HistoryError.sql(lastError()) }
        }
    }

    /// Guarda el texto que el usuario corrigió a mano (`nil` = volver al original). Lo transcrito y lo pegado no cambian; la búsqueda sí ve lo
    /// corregido (la fila del índice de texto se actualiza con el texto final). Falla si la fila no existe.
    public func saveEdit(id: String, text newText: String?) throws {
        lock.lock(); defer { lock.unlock() }
        guard let row = try query("SELECT * FROM recording WHERE id = ?", binds: [id]).first else { throw HistoryError.sql("no existe la fila") }
        try exec("BEGIN")
        do {
            try withStatement("UPDATE recording SET editedResult = ? WHERE id = ?") { st in
                bindText(st, 1, newText); bindText(st, 2, id)
                guard sqlite3_step(st) == SQLITE_DONE else { throw HistoryError.sql(lastError()) }
            }
            try withStatement("UPDATE recording_fts SET result = ?, llmResult = ? WHERE recordingId = ?") { st in
                bindText(st, 1, newText ?? row.result); bindText(st, 2, newText ?? row.llmResult); bindText(st, 3, id)
                guard sqlite3_step(st) == SQLITE_DONE else { throw HistoryError.sql(lastError()) }
            }
            try exec("COMMIT")
        } catch { try? exec("ROLLBACK"); throw error }
    }

    public func ftsCount() throws -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int(try scalar("SELECT count(*) FROM recording_fts") ?? "0") ?? 0
    }

    public func userVersion() throws -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int(try scalar("PRAGMA user_version") ?? "0") ?? 0
    }

    // MARK: SQLite interno

    func lastError() -> String { String(cString: sqlite3_errmsg(db)) }

    func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &err) == SQLITE_OK else {
            let m = err.map { String(cString: $0) } ?? "desconocido"
            sqlite3_free(err)
            throw HistoryError.sql(m)
        }
    }

    func scalar(_ sql: String) throws -> String? {
        var out: String?
        try withStatement(sql) { st in
            if sqlite3_step(st) == SQLITE_ROW, let c = sqlite3_column_text(st, 0) { out = String(cString: c) }
        }
        return out
    }

    func withStatement(_ sql: String, _ body: (OpaquePointer) throws -> Void) throws {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else { throw HistoryError.sql(lastError()) }
        defer { sqlite3_finalize(st) }
        try body(st)
    }

    func bindText(_ st: OpaquePointer, _ i: Int32, _ v: String?) {
        if let v { sqlite3_bind_text(st, i, v, -1, HistoryStore.SQLITE_TRANSIENT) } else { sqlite3_bind_null(st, i) }
    }
    func bindInt(_ st: OpaquePointer, _ i: Int32, _ v: Int?) {
        if let v { sqlite3_bind_int64(st, i, Int64(v)) } else { sqlite3_bind_null(st, i) }
    }

    func text(_ st: OpaquePointer, _ i: Int32) -> String? {
        sqlite3_column_type(st, i) == SQLITE_NULL ? nil : sqlite3_column_text(st, i).map { String(cString: $0) }
    }
    func int(_ st: OpaquePointer, _ i: Int32) -> Int? {
        sqlite3_column_type(st, i) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(st, i))
    }

    func query(_ sql: String, binds: [String]) throws -> [RecordingRow] {
        try queryRaw(sql, binds: binds).map(\.row)
    }

    /// Como `query`, pero devuelve también el `createdAt` **tal como está guardado** (texto): el cursor de paginación y la
    /// migración no pueden pasar por `Date` (el redondeo del formateador movería un milisegundo).
    func queryRaw(_ sql: String, binds: [String]) throws -> [(row: RecordingRow, createdAtText: String)] {
        var rows: [(RecordingRow, String)] = []
        try withStatement(sql) { st in
            for (i, b) in binds.enumerated() { bindText(st, Int32(i + 1), b) }
            while true {
                let rc = sqlite3_step(st)
                if rc == SQLITE_DONE { break }
                guard rc == SQLITE_ROW else { throw HistoryError.sql(lastError()) }
                let createdText = text(st, 1) ?? ""
                let created = HistoryStore.dateFormat.date(from: createdText) ?? Date(timeIntervalSince1970: 0)
                rows.append((RecordingRow(
                    id: text(st, 0) ?? "", createdAt: created, durationMs: int(st, 2) ?? 0, route: text(st, 3) ?? "",
                    modelName: text(st, 4) ?? "", processingMs: int(st, 5), language: text(st, 6),
                    rawResult: text(st, 7) ?? "", result: text(st, 8) ?? "", llmResult: text(st, 9),
                    wordCount: int(st, 10) ?? 0, audioPath: text(st, 11), source: text(st, 12) ?? "dictation",
                    cleanupOutcome: text(st, 13), pasteOutcome: text(st, 14), timingsJson: text(st, 15),
                    correctionsJson: sqlite3_column_count(st) > 16 ? text(st, 16) : nil,
                    editedResult: sqlite3_column_count(st) > 17 ? text(st, 17) : nil), createdText))
            }
        }
        return rows
    }
}


/// La fila viaja en JSON al archivo de espera (misma fila, mismos campos). Fechas en milisegundos desde 1970.
extension RecordingRow: Codable {}
