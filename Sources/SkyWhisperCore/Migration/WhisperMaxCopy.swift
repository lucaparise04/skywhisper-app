import Foundation
import SQLite3

public enum MigrationError: Error, CustomStringConvertible {
    case refused(String), missing(String), integrity(String), invalid(String)
    public var description: String {
        switch self {
        case .refused(let m): return "rechazado: \(m)"
        case .missing(let m): return "falta: \(m)"
        case .integrity(let m): return "integridad: \(m)"
        case .invalid(let m): return "no válido: \(m)"
        }
    }
}

/// La carpeta de WhisperMax es de **solo lectura**: ninguna ruta que el migrador reciba (origen o destino) puede caer dentro.
public enum WhisperMaxGuard {
    public static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("WhisperMax", isDirectory: true)
    }
    /// Resuelve enlaces simbólicos y `..` antes de comparar (un `--destino ../WhisperMax` no se cuela).
    public static func isInside(_ url: URL, folder: URL? = nil) -> Bool {
        let f = (folder ?? Self.folder).resolvingSymlinksInPath().standardizedFileURL.path
        let p = url.resolvingSymlinksInPath().standardizedFileURL.path
        return p == f || p.hasPrefix(f + "/")
    }
    public static func refuse(_ url: URL, what: String, folder: URL? = nil) throws {
        if isInside(url, folder: folder) { throw MigrationError.refused("\(what) apunta dentro de la carpeta de WhisperMax (solo lectura)") }
    }
}

/// Una **copia** de la base de WhisperMax (hecha con `cp -p` de `history.sqlite`, `-wal` y `-shm`). Se abre solo para leer y
/// nunca se abre el original: el esquema de WhisperMax no trae las columnas de SkyWhisper.
public struct WhisperMaxCopy {
    public let url: URL
    public init(url: URL) throws {
        try WhisperMaxGuard.refuse(url, what: "la copia de origen")
        guard FileManager.default.fileExists(atPath: url.path) else { throw MigrationError.missing("la copia \(url.lastPathComponent)") }
        self.url = url
    }

    private func open() throws -> OpaquePointer {
        var h: OpaquePointer?
        guard sqlite3_open_v2(url.path, &h, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db = h else {
            let m = h.map { String(cString: sqlite3_errmsg($0)) } ?? "desconocido"; sqlite3_close(h); throw HistoryError.open(m)
        }
        sqlite3_busy_timeout(db, 5_000)
        return db
    }

    private func run(_ db: OpaquePointer, _ sql: String, binds: [String] = [], _ row: (OpaquePointer) -> Void) throws {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else { throw HistoryError.sql(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(st) }
        for (i, b) in binds.enumerated() { sqlite3_bind_text(st, Int32(i + 1), b, -1, HistoryStore.SQLITE_TRANSIENT) }
        while true {
            let rc = sqlite3_step(st)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw HistoryError.sql(String(cString: sqlite3_errmsg(db))) }
            row(st)
        }
    }

    /// `PRAGMA integrity_check`: debe dar `ok`.
    public func integrityCheck() throws -> String {
        let db = try open(); defer { sqlite3_close(db) }
        var out = ""
        try run(db, "PRAGMA integrity_check") { st in if out.isEmpty { out = String(cString: sqlite3_column_text(st, 0)) } }
        return out
    }

    public func rowCount() throws -> Int {
        let db = try open(); defer { sqlite3_close(db) }
        var n = 0
        try run(db, "SELECT count(*) FROM recording") { n = Int(sqlite3_column_int64($0, 0)) }
        return n
    }

    /// Identificadores de `grdb_migrations` (las migraciones que aplicó la app de origen). Lanza si la tabla no existe.
    public func migrationIdentifiers() throws -> [String] {
        let db = try open(); defer { sqlite3_close(db) }
        var out: [String] = []
        try run(db, "SELECT identifier FROM grdb_migrations ORDER BY identifier") { if let c = sqlite3_column_text($0, 0) { out.append(String(cString: c)) } }
        return out
    }

    /// Última `createdAt` de la copia (para anotar hasta dónde llega).
    public func lastCreatedAt() throws -> String? {
        let db = try open(); defer { sqlite3_close(db) }
        var s: String?
        try run(db, "SELECT max(createdAt) FROM recording") { if let c = sqlite3_column_text($0, 0) { s = String(cString: c) } }
        return s
    }

    /// Todas las filas, tal cual, marcadas `migrated`. Valida las columnas que usa antes de leer.
    public func rows(source: String = "migrated") throws -> [RawRecording] {
        let db = try open(); defer { sqlite3_close(db) }
        var cols = Set<String>()
        try run(db, "PRAGMA table_info(recording)") { cols.insert(String(cString: sqlite3_column_text($0, 1))) }
        let need: Set<String> = ["id", "createdAt", "durationMs", "route", "modelName", "processingMs", "language", "rawResult", "result",
                                 "llmResult", "wordCount"]
        guard need.isSubset(of: cols) else { throw MigrationError.invalid("la tabla recording de \(url.lastPathComponent) no trae \(need.subtracting(cols).sorted())") }
        func t(_ st: OpaquePointer, _ i: Int32) -> String? {
            sqlite3_column_type(st, i) == SQLITE_NULL ? nil : sqlite3_column_text(st, i).map { String(cString: $0) }
        }
        var out: [RawRecording] = []
        try run(db, "SELECT id, createdAt, durationMs, route, modelName, processingMs, language, rawResult, result, llmResult, wordCount FROM recording ORDER BY createdAt, id") { st in
            out.append(RawRecording(id: t(st, 0) ?? "", createdAt: t(st, 1) ?? "", durationMs: Int(sqlite3_column_int64(st, 2)),
                                    route: t(st, 3) ?? "", modelName: t(st, 4) ?? "",
                                    processingMs: sqlite3_column_type(st, 5) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(st, 5)),
                                    language: t(st, 6), rawResult: t(st, 7) ?? "", result: t(st, 8) ?? "", llmResult: t(st, 9),
                                    wordCount: Int(sqlite3_column_int64(st, 10)), source: source))
        }
        return out
    }

    /// Ids que devuelve la **FTS de WhisperMax** (la referencia de la búsqueda) para una consulta ya saneada.
    public func ftsIds(match: String) throws -> Set<String> {
        let db = try open(); defer { sqlite3_close(db) }
        var out = Set<String>()
        try run(db, "SELECT recordingId FROM recording_fts WHERE recording_fts MATCH ?", binds: [match]) { st in
            if let c = sqlite3_column_text(st, 0) { out.insert(String(cString: c)) }
        }
        return out
    }
}
