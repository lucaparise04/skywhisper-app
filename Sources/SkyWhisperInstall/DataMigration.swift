import Foundation
import SQLite3

/// Al abrir una versión nueva encima de la vieja, la app compara el `schemaVersion` de sus datos (`install.json`) con el suyo:
/// igual → nada; menor → copia previa y migración; mayor (datos de una versión más nueva) → no toca nada y lo dice.
public enum DataMigration {
    public enum Outcome: Equatable, Sendable {
        /// Sin `install.json`: una carpeta de siempre (o una instalación sin estrenar). No se escribe nada.
        case untracked
        case upToDate
        /// Se migró; `backup` es la carpeta de la copia previa (dentro de `respaldos/`).
        case migrated(from: Int, to: Int, backup: String)
        /// Los datos son de una versión más nueva que esta app: no se toca nada.
        case newerThanApp(found: Int, appSchema: Int)
        /// Un paso falló: se devolvió todo desde la copia previa y los datos quedan como estaban.
        case failed(String)
    }

    /// Un paso de migración: lleva los datos de `from` a `from + 1`. Hoy no hay ninguno (el esquema es el 1); cada cambio futuro añade el suyo.
    public struct Step: Sendable {
        public let from: Int
        public let apply: @Sendable (URL) throws -> Void
        public init(from: Int, apply: @escaping @Sendable (URL) throws -> Void) { self.from = from; self.apply = apply }
    }
    public static let steps: [Step] = []

    /// Los archivos de datos que la copia previa guarda (los que una migración podría cambiar).
    static let guarded = ["settings.json", "install.json"]

    @discardableResult
    public static func run(root: URL, appSchema: Int = InstallState.currentSchema, steps: [Step] = DataMigration.steps, now: Date = Date()) -> Outcome {
        let stateURL = root.appendingPathComponent("install.json")
        guard var state = InstallStateStore.load(url: stateURL) else { return .untracked }
        if state.schemaVersion == appSchema { return .upToDate }
        if state.schemaVersion > appSchema { return .newerThanApp(found: state.schemaVersion, appSchema: appSchema) }
        let from = state.schemaVersion
        let backup: URL
        do { backup = try makeBackup(root: root, from: from, now: now) } catch { return .failed("copia previa: \(error.localizedDescription)") }
        do {
            for v in stride(from: from, to: appSchema, by: 1) {
                guard let step = steps.first(where: { $0.from == v }) else { throw MigrationGap.missingStep(v) }
                try step.apply(root)
            }
            state.schemaVersion = appSchema
            try InstallStateStore.save(state, to: stateURL)
        } catch {
            restore(root: root, from: backup)
            return .failed("\(error)")
        }
        return .migrated(from: from, to: appSchema, backup: backup.lastPathComponent)
    }

    enum MigrationGap: Error { case missingStep(Int) }

    /// `respaldos/antes-de-v<n>-<fecha>/` con `settings.json`, `install.json` y la base de historial (por la copia de SQLite, consistente con su `-wal`).
    static func makeBackup(root: URL, from: Int, now: Date) throws -> URL {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        let dir = root.appendingPathComponent("respaldos/antes-de-v\(from)-\(f.string(from: now))", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for n in guarded {
            let src = root.appendingPathComponent(n)
            if fm.fileExists(atPath: src.path) { try fm.copyItem(at: src, to: dir.appendingPathComponent(n)); chmod(dir.appendingPathComponent(n).path, 0o600) }
        }
        let hist = root.appendingPathComponent("history.sqlite")
        if fm.fileExists(atPath: hist.path) { try backupSQLite(from: hist, to: dir.appendingPathComponent("history.sqlite")) }
        return dir
    }

    /// Copia de una base con la API de copia de SQLite (incluye lo que aún esté en el `-wal`).
    static func backupSQLite(from: URL, to: URL) throws {
        var src: OpaquePointer?, dst: OpaquePointer?
        defer { sqlite3_close(src); sqlite3_close(dst) }
        // Una base en modo WAL no se puede abrir de solo lectura si le faltan el `-wal` o el `-shm` (cabecera sin estrenar): se abre de lectura y escritura (no escribe nada) y, si no se puede, de solo lectura.
        if sqlite3_open_v2(from.path, &src, SQLITE_OPEN_READWRITE, nil) != SQLITE_OK {
            sqlite3_close(src); src = nil
            guard sqlite3_open_v2(from.path, &src, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw SQLiteError.open(from.lastPathComponent) }
        }
        guard sqlite3_open_v2(to.path, &dst, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else { throw SQLiteError.open(to.lastPathComponent) }
        guard let b = sqlite3_backup_init(dst, "main", src, "main") else { throw SQLiteError.backup }
        let rc = sqlite3_backup_step(b, -1); sqlite3_backup_finish(b)
        guard rc == SQLITE_DONE else { throw SQLiteError.backup }
        sqlite3_exec(dst, "PRAGMA journal_mode=DELETE", nil, nil, nil)       // la copia es UN archivo, sin `-wal` ni `-shm`
        chmod(to.path, 0o600)
    }
    enum SQLiteError: Error { case open(String), backup }

    /// Devuelve `settings.json` e `install.json` desde la copia previa (la base la copió la migración solo si un paso futuro la tocó; si lo hizo, se restaura entera).
    private static func restore(root: URL, from backup: URL) {
        let fm = FileManager.default
        for n in guarded {
            let b = backup.appendingPathComponent(n), d = root.appendingPathComponent(n)
            guard fm.fileExists(atPath: b.path) else { continue }
            try? fm.removeItem(at: d); try? fm.copyItem(at: b, to: d)
        }
        let bh = backup.appendingPathComponent("history.sqlite")
        if fm.fileExists(atPath: bh.path) {
            let h = root.appendingPathComponent("history.sqlite")
            for s in ["", "-wal", "-shm"] { try? fm.removeItem(at: URL(fileURLWithPath: h.path + s)) }
            try? backupSQLite(from: bh, to: h)
        }
    }
}
