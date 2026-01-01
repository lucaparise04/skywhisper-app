import Foundation
import SQLite3

/// Cuánto tiempo se guarda el audio de un dictado (4.6). El texto nunca se borra. De fábrica: siempre.
public enum AudioRetention: String, CaseIterable, Identifiable, Sendable {
    case forever, days90, days30, days7, never
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .forever: return L("settings.retention.forever")
        case .days90: return L("settings.retention.days90")
        case .days30: return L("settings.retention.days30")
        case .days7: return L("settings.retention.days7")
        case .never: return L("settings.retention.never")
        }
    }
    /// Días que se guarda; `nil` = siempre; 0 = no se guarda.
    public var days: Int? {
        switch self {
        case .forever: return nil
        case .days90: return 90
        case .days30: return 30
        case .days7: return 7
        case .never: return 0
        }
    }
    /// Los dictados nuevos conservan su audio salvo con «Nunca».
    public var keepsNewAudio: Bool { self != .never }
}

public struct RetentionPlan: Equatable, Sendable {
    public struct Item: Equatable, Sendable { public var id: String; public var url: URL; public var bytes: Int64; public var exists: Bool }
    public var items: [Item]
    /// Audios que se borrarían de verdad (existen y están dentro de la carpeta de grabaciones).
    public var audios: Int { items.filter(\.exists).count }
    public var bytes: Int64 { items.filter(\.exists).reduce(0) { $0 + $1.bytes } }
    public var isEmpty: Bool { audios == 0 }
}

public struct RetentionOutcome: Equatable, Sendable {
    public var deleted = 0
    public var bytes: Int64 = 0
    /// Audios que no se tocaron por no ser un archivo normal dentro de la carpeta de grabaciones.
    public var refused = 0
}

public struct StorageUsage: Equatable, Sendable { public var audios: Int; public var bytes: Int64 }

/// Retención del audio (4.6). Borra **solo audio**, de filas del historial más viejas que el plazo, y **solo** archivos normales
/// que estén dentro de la carpeta de grabaciones (un enlace simbólico, o una carpeta que lleve fuera, no se toca). El texto no se toca.
/// Las filas sin texto (el motor falló y el audio es lo único que queda) tampoco se tocan.
public final class AudioRetentionService: @unchecked Sendable {
    private let paths: AppPaths
    private let history: HistoryStore

    public init(paths: AppPaths, history: HistoryStore) { self.paths = paths; self.history = history }

    public func plan(_ retention: AudioRetention, now: Date = Date()) throws -> RetentionPlan {
        guard let days = retention.days else { return RetentionPlan(items: []) }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let rows = try history.audioRows(createdBefore: cutoff)
        let base = Self.realpath(paths.recordings.path)
        var items: [RetentionPlan.Item] = []
        for r in rows {
            switch Self.inspect(root: paths.root, recordingsReal: base, relative: r.audioPath) {
            case .file(let url, let bytes): items.append(.init(id: r.id, url: url, bytes: bytes, exists: true))
            case .gone(let url): items.append(.init(id: r.id, url: url, bytes: 0, exists: false))
            case .refused: break
            }
        }
        return RetentionPlan(items: items)
    }

    @discardableResult
    public func apply(_ retention: AudioRetention, now: Date = Date()) throws -> RetentionOutcome {
        var out = RetentionOutcome()
        guard let days = retention.days else { return out }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let base = Self.realpath(paths.recordings.path)
        var cleared: [String] = []
        for r in try history.audioRows(createdBefore: cutoff) {
            switch Self.inspect(root: paths.root, recordingsReal: base, relative: r.audioPath) {
            case .refused: out.refused += 1
            case .gone: cleared.append(r.id)
            case .file(let url, let bytes):
                if unlink(url.path) == 0 {
                    out.deleted += 1; out.bytes += bytes; cleared.append(r.id)
                    let dir = url.deletingLastPathComponent()
                    if Self.realpath(dir.path) != base { _ = rmdir(dir.path) }     // solo si quedó vacía
                } else { out.refused += 1 }
            }
        }
        try history.clearAudioPath(ids: cleared)
        return out
    }

    /// Lo que ocupa hoy el audio guardado: archivos normales dentro de la carpeta de grabaciones (no sigue enlaces).
    public func usage() -> StorageUsage {
        var audios = 0, bytes: Int64 = 0
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey, .fileSizeKey]
        func scan(_ dir: URL, depth: Int) {
            guard depth < 3, let kids = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return }
            for k in kids {
                guard let v = try? k.resourceValues(forKeys: Set(keys)), v.isSymbolicLink != true else { continue }
                if v.isDirectory == true { scan(k, depth: depth + 1) }
                else if v.isRegularFile == true, k.pathExtension.lowercased() == "wav" { audios += 1; bytes += Int64(v.fileSize ?? 0) }
            }
        }
        scan(paths.recordings, depth: 0)
        return StorageUsage(audios: audios, bytes: bytes)
    }

    // MARK: comprobación de cada archivo

    enum Inspection { case file(URL, Int64), gone(URL), refused }

    static func realpath(_ path: String) -> String {
        guard let p = Darwin.realpath(path, nil) else { return path }
        defer { free(p) }
        return String(cString: p)
    }

    static func inspect(root: URL, recordingsReal: String, relative: String) -> Inspection {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, parts[0] == "recordings", !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return .refused }
        var url = root
        for p in parts { url.appendPathComponent(p) }
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return errno == ENOENT ? .gone(url) : .refused }
        guard (st.st_mode & S_IFMT) == S_IFREG else { return .refused }              // un enlace simbólico (o una carpeta) no se borra
        let parent = realpath(url.deletingLastPathComponent().path)
        guard parent == recordingsReal || parent.hasPrefix(recordingsReal + "/") else { return .refused }
        return .file(url, Int64(st.st_size))
    }
}

public extension HistoryStore {
    /// Filas con audio, anteriores a `cutoff` y con texto (una fila sin texto es un dictado que falló: su audio es lo único que queda).
    func audioRows(createdBefore cutoff: Date) throws -> [(id: String, audioPath: String)] {
        lock.lock(); defer { lock.unlock() }
        var out: [(String, String)] = []
        try withStatement("""
        SELECT id, audioPath FROM recording
        WHERE audioPath IS NOT NULL AND trim(rawResult) <> '' AND createdAt < ? ORDER BY createdAt, id
        """) { st in
            bindText(st, 1, HistoryStore.dateFormat.string(from: cutoff))
            while true {
                let rc = sqlite3_step(st)
                if rc == SQLITE_DONE { break }
                guard rc == SQLITE_ROW else { throw HistoryError.sql(lastError()) }
                if let a = text(st, 0), let b = text(st, 1) { out.append((a, b)) }
            }
        }
        return out
    }

    /// Quita solo la ruta del audio (el texto y el resto de la fila quedan).
    func clearAudioPath(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        try exec("BEGIN IMMEDIATE")
        do {
            try withStatement("UPDATE recording SET audioPath = NULL WHERE id = ?") { st in
                for id in ids {
                    sqlite3_reset(st); sqlite3_clear_bindings(st)
                    bindText(st, 1, id)
                    guard sqlite3_step(st) == SQLITE_DONE else { throw HistoryError.sql(lastError()) }
                }
            }
            try exec("COMMIT")
        } catch { try? exec("ROLLBACK"); throw error }
    }
}
