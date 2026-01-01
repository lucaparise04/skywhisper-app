import Foundation
import CryptoKit
import SQLite3

public struct AudioSourceReport {
    public var label: String
    public var rows: Int
    public var result: AudioLinkResult
}

public struct AudioCopyReport: Equatable, Sendable {
    public var copied = 0
    public var alreadyThere = 0
    public var bytes = 0
    public var linkedRows = 0          // filas del destino a las que se les puso `audioPath`
    public var rowsMissing = 0         // enlazadas en la copia pero sin fila en el destino
    public var folderCollisions = 0    // la misma carpeta pedida por dos copias: gana la primera
    public var mismatches: [String] = []   // carpetas con otro tamaño o hash: se informan, no se pisan
    public init() {}
}

public enum AudioMigration {
    /// Lee `<copia>/history.sqlite` y `<copia>/wavs.txt` (líneas `epoch_ms|bytes`) y enlaza. Solo lectura de la copia.
    public static func verify(label: String, copyDir: URL, config: AudioLinkConfig = AudioLinkConfig()) throws -> AudioSourceReport {
        let copy = try WhisperMaxCopy(url: copyDir.appendingPathComponent("history.sqlite"))
        let listing = copyDir.appendingPathComponent("wavs.txt")
        guard let text = try? String(contentsOf: listing, encoding: .utf8) else { throw MigrationError.missing("\(label)/wavs.txt (la deja `migrar.sh copiar`)") }
        let folders = AudioLinker.parseListing(text)
        guard !folders.isEmpty else { throw MigrationError.missing("\(label)/wavs.txt no lista ningún audio") }
        let rows = try copy.rows().compactMap { r -> LinkableRow? in
            guard let ms = AudioLinker.epochMs(fromCreatedAt: r.createdAt) else { return nil }
            return LinkableRow(id: r.id, createdAtMs: ms, durationMs: r.durationMs)
        }
        return AudioSourceReport(label: label, rows: rows.count, result: AudioLinker.link(rows: rows, folders: folders, config: config))
    }

    public static func sha256(_ url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try h.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func relativePath(folderMs: Int) -> String { "recordings/\(folderMs)/output.wav" }

    /// Copia al destino los WAV enlazados (desde la copia local de trabajo `<copia>/recordings/<ms>/output.wav`, que dejó
    /// `migrar.sh copiar --audios` con `cp -p` o `ssh -n air cat`), comprueba tamaño y hash de cada uno, y rellena `audioPath`
    /// **solo donde está vacío**. Lo que ya está en el destino no se vuelve a copiar; si difiere, se informa y no se pisa.
    public static func copyLinked(_ sources: [(report: AudioSourceReport, copyDir: URL)], destination: URL) throws -> AudioCopyReport {
        try WhisperMaxGuard.refuse(destination, what: "el destino")
        let store = try HistoryStore(url: destination.appendingPathComponent("history.sqlite"))
        var rep = AudioCopyReport()
        var claimed = Set<Int>()
        var items: [(id: String, folder: AudioFolder, sourceRoot: URL, label: String)] = []
        let known = try store.ids(filter: .all)
        for (report, copyDir) in sources {
            for (id, f) in report.result.links.sorted(by: { $0.value.folderMs < $1.value.folderMs }) {
                guard known.contains(id) else { rep.rowsMissing += 1; continue }
                guard claimed.insert(f.folderMs).inserted else { rep.folderCollisions += 1; continue }
                items.append((id, f, copyDir, report.label))
            }
        }
        try copyItems(items, destination: destination, store: store, into: &rep)
        return rep
    }

    /// Copia cada WAV (`<sourceRoot>/recordings/<ms>/output.wav`) al destino y enlaza las filas, **todo o nada**: cada archivo pasa por un
    /// `.tmp`, se comprueba tamaño y hash y se renombra; el enlace de las filas va al final, en una transacción. Si algo falla, se borra lo
    /// creado (archivos y carpetas) y no se enlaza ninguna fila. `beforeCopy` recibe el número de archivo (desde 0) justo antes de copiarlo.
    public static func copyItems(_ items: [(id: String, folder: AudioFolder, sourceRoot: URL, label: String)], destination: URL, store: HistoryStore,
                                 into rep: inout AudioCopyReport, beforeCopy: ((Int) throws -> Void)? = nil) throws {
        let fm = FileManager.default
        var out = rep
        var pathLinks: [(id: String, path: String)] = []
        var createdFiles: [URL] = [], createdDirs: [URL] = []
        var n = 0
        let recordingsRoot = destination.appendingPathComponent("recordings", isDirectory: true)
        if !fm.fileExists(atPath: recordingsRoot.path) { createdDirs.append(recordingsRoot) }
        do {
            for (id, f, sourceRoot, label) in items {
                let src = sourceRoot.appendingPathComponent(relativePath(folderMs: f.folderMs))
                let dst = destination.appendingPathComponent(relativePath(folderMs: f.folderMs))
                guard let size = (try? fm.attributesOfItem(atPath: src.path)[.size] as? Int), size == f.bytes else {
                    throw MigrationError.missing("audio de trabajo \(label)/\(f.folderMs) (falta o su tamaño no es el de la lista)")
                }
                let want = try sha256(src)
                if fm.fileExists(atPath: dst.path) {
                    let have = (try? fm.attributesOfItem(atPath: dst.path)[.size] as? Int) ?? -1
                    if have == size, try sha256(dst) == want { out.alreadyThere += 1 } else { out.mismatches.append("\(f.folderMs)"); continue }
                } else {
                    try beforeCopy?(n); n += 1
                    let dir = dst.deletingLastPathComponent()
                    if !fm.fileExists(atPath: dir.path) { createdDirs.append(dir) }
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    let tmp = dir.appendingPathComponent("output.wav.tmp")
                    try? fm.removeItem(at: tmp)
                    createdFiles.append(tmp)
                    try fm.copyItem(at: src, to: tmp)
                    chmod(tmp.path, 0o600)
                    guard try sha256(tmp) == want else { throw MigrationError.integrity("hash distinto al copiar \(f.folderMs)") }
                    try fm.moveItem(at: tmp, to: dst)
                    createdFiles.append(dst)
                    out.copied += 1; out.bytes += size
                }
                pathLinks.append((id, relativePath(folderMs: f.folderMs)))
            }
            out.linkedRows = try store.linkAudio(pathLinks)
        } catch {
            for f in createdFiles { try? fm.removeItem(at: f) }
            for d in createdDirs.reversed() { rmdir(d.path) }       // solo las que esta corrida creó, y solo si quedaron vacías
            throw error
        }
        rep = out
    }

    /// Comprueba cada WAV del destino contra su original de trabajo: mismo tamaño y mismo hash. Devuelve (comprobados, distintos).
    public static func verifyCopies(_ sources: [(report: AudioSourceReport, copyDir: URL)], destination: URL) throws -> (checked: Int, different: [Int]) {
        var checked = 0, different: [Int] = []
        for (report, copyDir) in sources {
            for (_, f) in report.result.links {
                let dst = destination.appendingPathComponent(relativePath(folderMs: f.folderMs))
                guard FileManager.default.fileExists(atPath: dst.path) else { continue }
                checked += 1
                let src = copyDir.appendingPathComponent(relativePath(folderMs: f.folderMs))
                if try sha256(src) != sha256(dst) { different.append(f.folderMs) }
            }
        }
        return (checked, different)
    }
}
