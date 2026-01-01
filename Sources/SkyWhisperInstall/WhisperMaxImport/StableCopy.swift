import Foundation

/// Copia estable de la base de WhisperMax: sus tres archivos (`history.sqlite`, `-wal`, `-shm`) a una carpeta de trabajo propia.
/// Solo **lee** el origen. Mientras WhisperMax dicta, la base puede cambiar en medio de la copia: se mide (tamaño y fecha) antes y
/// después, y si cambió se repite, hasta `maxAttempts` veces. Si no se estabiliza, lanza `ImportError.unstable` sin dejar nada.
struct StableCopy {
    static let names = ["history.sqlite", "history.sqlite-wal", "history.sqlite-shm"]
    let directory: URL
    let attempts: Int
    var database: URL { directory.appendingPathComponent("history.sqlite") }

    struct Stat: Equatable { var size: Int64; var seconds: Int; var nanos: Int }

    /// `nil` = no existe. Un enlace simbólico no se sigue (no es un archivo de WhisperMax).
    static func stat(_ url: URL) -> Stat? {
        var st = Darwin.stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        return Stat(size: Int64(st.st_size), seconds: Int(st.st_mtimespec.tv_sec), nanos: Int(st.st_mtimespec.tv_nsec))
    }

    /// `afterCopy(intento)` solo lo usan las pruebas (cambiar el origen a mitad de la copia).
    static func make(from origin: URL, into directory: URL, maxAttempts: Int = 3, pause: () -> Void = { Thread.sleep(forTimeInterval: 0.2) },
                     afterCopy: (Int) -> Void = { _ in }) throws -> StableCopy {
        let fm = FileManager.default
        guard stat(origin.appendingPathComponent("history.sqlite")) != nil else { throw ImportError.nothingToImport }
        for attempt in 1...maxAttempts {
            try? fm.removeItem(at: directory)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let before = names.map { stat(origin.appendingPathComponent($0)) }
            var copiedBytes: [Int64] = []
            for (i, n) in names.enumerated() {
                guard before[i] != nil else { copiedBytes.append(0); continue }
                copiedBytes.append(try copyFile(origin.appendingPathComponent(n), to: directory.appendingPathComponent(n)))
            }
            afterCopy(attempt)
            let after = names.map { stat(origin.appendingPathComponent($0)) }
            let sameSizes = zip(before, copiedBytes).allSatisfy { ($0?.size ?? 0) == $1 }
            if before == after, sameSizes { return StableCopy(directory: directory, attempts: attempt) }
            if attempt < maxAttempts { pause() }
        }
        try? fm.removeItem(at: directory)
        throw ImportError.unstable
    }

    /// Lee el origen y escribe un archivo nuevo (modo 600) en la carpeta de trabajo. Devuelve los bytes leídos.
    private static func copyFile(_ src: URL, to dst: URL) throws -> Int64 {
        let input = try FileHandle(forReadingFrom: src); defer { try? input.close() }
        let fd = open(dst.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true); defer { try? output.close() }
        var total: Int64 = 0
        while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty { try output.write(contentsOf: chunk); total += Int64(chunk.count) }
        return total
    }
}
