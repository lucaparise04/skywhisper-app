import Foundation
import CryptoKit

public enum DownloadError: Error, Equatable, CustomStringConvertible {
    case disk(DiskError)
    case http(Int)
    case network(String)
    case sizeMismatch(expected: Int64, announced: Int64)
    case corrupted(String)
    case cancelled
    case retriesExhausted(String)
    case io(String)
    /// El disco se llenó con la descarga en marcha (ENOSPC / «no queda suficiente espacio»): falta `missingBytes` para acabar.
    case diskFull(missingBytes: Int64)
    public var description: String {
        switch self {
        case .disk(let d): return d.description
        case .http(let c): return "El servidor contestó \(c)."
        case .network(let m): return "Sin conexión: \(m)"
        case .sizeMismatch(let e, let a): return "El tamaño que anuncia el servidor (\(a)) no es el del manifiesto (\(e))."
        case .corrupted(let f): return "El archivo bajado está dañado (\(f))."
        case .cancelled: return "Descarga cancelada."
        case .retriesExhausted(let m): return "No se pudo bajar tras varios intentos: \(m)"
        case .io(let m): return "No se pudo escribir en el disco: \(m)"
        case .diskFull(let m): return "El disco se llenó durante la descarga: faltan \(DiskGuard.gigabytesText(m))."
        }
    }
    /// Los fallos que no se arreglan reintentando.
    var isFatal: Bool {
        switch self {
        case .disk, .sizeMismatch, .cancelled, .io, .diskFull, .corrupted: return true
        case .http(let c): return !(c == 408 || c == 429 || (500...599).contains(c))
        case .network, .retriesExhausted: return false
        }
    }
}

extension DownloadError {
    /// ¿Es «no queda sitio en el disco»? Mira el código del error y los que lleva dentro (Cocoa 640 «NSFileWriteOutOfSpaceError» trae el POSIX 28 debajo).
    static func isOutOfSpace(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError { return true }
        if ns.domain == NSPOSIXErrorDomain && (ns.code == Int(ENOSPC) || ns.code == Int(EDQUOT)) { return true }
        if let u = ns.userInfo[NSUnderlyingErrorKey] as? Error { return isOutOfSpace(u) }
        return false
    }
    /// Un fallo al escribir: si es por falta de sitio se dice así y cuánto falta (lo que queda por bajar más el margen, menos lo que haya libre ahora); si no, `.io`.
    static func writeFailure(_ error: Error, remaining: Int64, free: Int64, margin: Int64) -> DownloadError {
        guard isOutOfSpace(error) else { return .io("\(error)") }
        return .diskFull(missingBytes: max(1, remaining + margin - max(0, free)))
    }
}

/// Lo que se apunta junto al `.parcial`: de dónde viene y hasta dónde se confirmó con `F_FULLFSYNC`.
public struct PartialMeta: Codable, Equatable, Sendable {
    public var url: String
    public var size: Int64
    public var etag: String?
    public var confirmed: Int64
    public init(url: String, size: Int64, etag: String?, confirmed: Int64) { self.url = url; self.size = size; self.etag = etag; self.confirmed = confirmed }
    public static func read(_ u: URL) -> PartialMeta? {
        guard let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(PartialMeta.self, from: d)
    }
    func write(_ u: URL) { if let d = try? JSONEncoder().encode(self) { try? d.write(to: u, options: .atomic) } }
}

public struct DownloadProgress: Sendable, Equatable {
    public var bytesDone: Int64
    public var bytesTotal: Int64
    public var bytesPerSecond: Double
    public var waitingForNetwork: Bool
    public init(bytesDone: Int64, bytesTotal: Int64, bytesPerSecond: Double, waitingForNetwork: Bool) {
        self.bytesDone = bytesDone; self.bytesTotal = bytesTotal; self.bytesPerSecond = bytesPerSecond; self.waitingForNetwork = waitingForNetwork
    }
    public var fraction: Double { bytesTotal > 0 ? Double(bytesDone) / Double(bytesTotal) : 0 }
}

/// Cuenta lo que pasó de verdad (las pruebas lo leen: cuántos bytes se pidieron a la red, cuántos reintentos, cuántos arranques de cero).
public final class DownloadStats: @unchecked Sendable {
    private let lock = NSLock()
    private var _networkBytes: Int64 = 0, _attempts = 0, _fromScratch = 0, _resumedAt: [Int64] = [], _sleeps: [TimeInterval] = []
    public init() {}
    public var networkBytes: Int64 { lock.lock(); defer { lock.unlock() }; return _networkBytes }
    public var attempts: Int { lock.lock(); defer { lock.unlock() }; return _attempts }
    public var restartsFromScratch: Int { lock.lock(); defer { lock.unlock() }; return _fromScratch }
    public var resumedAt: [Int64] { lock.lock(); defer { lock.unlock() }; return _resumedAt }
    public var sleeps: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return _sleeps }
    func add(bytes: Int64) { lock.lock(); _networkBytes += bytes; lock.unlock() }
    func attempt(startingAt: Int64) { lock.lock(); _attempts += 1; _resumedAt.append(startingAt); lock.unlock() }
    func scratch() { lock.lock(); _fromScratch += 1; lock.unlock() }
    func slept(_ s: TimeInterval) { lock.lock(); _sleeps.append(s); lock.unlock() }
}

public struct DownloadConfig: Sendable {
    /// Cada cuántos bytes se hace `F_FULLFSYNC` y se anota el punto confirmado.
    public var checkpointBytes: Int64 = 32_000_000
    /// Esperas entre reintentos seguidos: 2, 4, 8, 16 y 30 s; el sexto fallo seguido pasa a manual.
    public var backoff: [TimeInterval] = [2, 4, 8, 16, 30]
    public var margin: Int64 = DiskGuard.margin
    /// `If-Range` con el ETag: solo si el ETag final es estable (el de Hugging Face tras su CDN se mide aparte; la huella decide).
    public var useIfRange = false
    public init() {}
}

/// Una pausa o una cancelación, pedida desde otro hilo.
public final class CancelToken: @unchecked Sendable {
    private let lock = NSLock(); private var flag = false
    public init() {}
    public func cancel() { lock.lock(); flag = true; lock.unlock() }
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}

/// Baja UN archivo: reanudable (`Range` desde el último punto confirmado), con huella SHA-256 y escritura atómica al final.
/// Bloquea el hilo que lo llama (la app lo ejecuta en uno de fondo).
public final class FileDownloader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    public let url: URL
    public let file: ModelFile
    let layout: ModelLayout
    let config: DownloadConfig
    let freeSpace: FreeSpaceProvider
    let sleep: (TimeInterval) -> Void
    let stats: DownloadStats
    let cancel: CancelToken
    let progress: (DownloadProgress) -> Void
    let alreadyDone: Int64
    let totalForProgress: Int64

    // Estado de un intento (solo lo toca el delegado).
    private var handle: FileHandle?
    private var written: Int64 = 0
    private var lastCheckpoint: Int64 = 0
    private var hasher = SHA256()
    private var etag: String?
    private var attemptError: DownloadError?
    private let done = DispatchSemaphore(value: 0)
    private var startedAt = Date()
    private var startOffset: Int64 = 0
    private var liveSession: URLSession?
    private var task: URLSessionDataTask?
    private var meta: PartialMeta!

    public init(url: URL, file: ModelFile, layout: ModelLayout, config: DownloadConfig = DownloadConfig(),
                sessionConfiguration: URLSessionConfiguration? = nil, freeSpace: FreeSpaceProvider = SystemFreeSpace(),
                sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }, stats: DownloadStats = DownloadStats(),
                cancel: CancelToken = CancelToken(), alreadyDone: Int64 = 0, totalForProgress: Int64? = nil,
                progress: @escaping (DownloadProgress) -> Void = { _ in }) {
        self.url = url; self.file = file; self.layout = layout; self.config = config
        self.freeSpace = freeSpace; self.sleep = sleep; self.stats = stats; self.cancel = cancel
        self.alreadyDone = alreadyDone; self.totalForProgress = totalForProgress ?? file.bytes; self.progress = progress
        self.sessionConfiguration = sessionConfiguration
        super.init()
    }
    private let sessionConfiguration: URLSessionConfiguration?

    // MARK: arriba

    /// Termina con el archivo en su sitio y la huella comprobada, o lanza.
    public func run() throws {
        if layout.hasFile(file) { return }
        var consecutive = 0
        var hashRetried = false
        while true {
            if cancel.isCancelled { throw DownloadError.cancelled }
            do {
                try attempt()
                if try finish() { return }
                // La huella no coincide: se borra el parcial y se reintenta UNA vez desde cero.
                try discardPartial()
                if hashRetried { throw DownloadError.corrupted(file.ruta) }
                hashRetried = true; stats.scratch()
            } catch let e as DownloadError {
                if e.isFatal { throw e }
                consecutive += 1
                if consecutive > config.backoff.count { throw DownloadError.retriesExhausted(e.description) }
                let wait = config.backoff[consecutive - 1]
                progress(DownloadProgress(bytesDone: alreadyDone + written, bytesTotal: totalForProgress, bytesPerSecond: 0, waitingForNetwork: true))
                stats.slept(wait); sleep(wait)
            }
        }
    }

    // MARK: un intento

    private func attempt() throws {
        let fm = FileManager.default
        let partial = layout.partialURL(file), metaURL = layout.partialMetaURL(file)
        // 1. Desde dónde seguir: solo se confía en lo confirmado con fsync; lo que haya después puede ser basura tras un apagón.
        var offset: Int64 = 0
        var kept: PartialMeta?
        if let m = PartialMeta.read(metaURL), m.url == url.absoluteString, m.size == file.bytes, let size = fileSize(partial) {
            offset = min(m.confirmed, size)
            kept = m
        }
        // 2. Disco: antes del primer byte y antes de crear nada.
        let free = freeSpace.availableBytes(at: layout.root)
        do { try DiskGuard.check(neededBytes: file.bytes - offset, free: free, margin: config.margin) } catch let d as DiskError { throw DownloadError.disk(d) }
        // 3. Preparar el parcial.
        do {
            try fm.createDirectory(at: layout.downloads, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if kept == nil { try? fm.removeItem(at: partial); fm.createFile(atPath: partial.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
            let h = try FileHandle(forUpdating: partial)
            try h.truncate(atOffset: UInt64(offset))
            try h.seek(toOffset: UInt64(offset))
            handle = h
        } catch { throw writeFailure(error) }
        // 4. La huella en continuo: lo ya confirmado se relee una vez y el resto se suma según llega.
        hasher = SHA256()
        if offset > 0 { try hashPrefix(partial, length: offset) }
        written = offset; lastCheckpoint = offset; startOffset = offset; startedAt = Date(); attemptError = nil
        etag = kept?.etag
        meta = PartialMeta(url: url.absoluteString, size: file.bytes, etag: etag, confirmed: offset)
        meta.write(metaURL)
        stats.attempt(startingAt: offset)

        var req = URLRequest(url: url)
        req.timeoutInterval = 60
        if offset > 0 {
            req.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range")
            if config.useIfRange, let e = etag { req.setValue(e, forHTTPHeaderField: "If-Range") }
        }
        let cfg = sessionConfiguration ?? {
            let c = URLSessionConfiguration.ephemeral
            c.waitsForConnectivity = true
            c.timeoutIntervalForResource = 24 * 3600
            return c
        }()
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        liveSession = s
        let t = s.dataTask(with: req); task = t; t.resume()
        // Espera a que acabe, mirando la cancelación.
        while done.wait(timeout: .now() + 0.2) == .timedOut { if cancel.isCancelled { t.cancel() } }
        s.finishTasksAndInvalidate(); liveSession = nil; task = nil
        try? handle?.synchronize(); try? handle?.close(); handle = nil
        if cancel.isCancelled { checkpoint(force: false); throw DownloadError.cancelled }
        if let e = attemptError { throw e }
        if written < file.bytes { throw DownloadError.network("conexión cortada en \(written) de \(file.bytes) bytes") }
    }

    private func hashPrefix(_ u: URL, length: Int64) throws {
        guard let r = try? FileHandle(forReadingFrom: u) else { throw DownloadError.io("no se puede releer el parcial") }
        defer { try? r.close() }
        var left = length
        while left > 0 {
            let chunk = try r.read(upToCount: Int(min(left, 4 << 20))) ?? Data()
            if chunk.isEmpty { throw DownloadError.io("el parcial es más corto de lo confirmado") }
            hasher.update(data: chunk); left -= Int64(chunk.count)
        }
    }

    private func fileSize(_ u: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.int64Value
    }

    /// Compara la huella y, solo si coincide, pone el archivo en su sitio con un renombrado atómico. `false` = no coincide.
    private func finish() throws -> Bool {
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == file.sha256 else { return false }
        let fm = FileManager.default
        let final = layout.finalURL(file)
        do {
            try fm.createDirectory(at: final.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? fm.removeItem(at: final)
            try fm.moveItem(at: layout.partialURL(file), to: final)
            try? fm.removeItem(at: layout.partialMetaURL(file))
        } catch { throw writeFailure(error) }
        return true
    }

    private func discardPartial() throws {
        try? FileManager.default.removeItem(at: layout.partialURL(file))
        try? FileManager.default.removeItem(at: layout.partialMetaURL(file))
    }

    /// Un fallo de escritura con lo que queda por bajar de TODO el modelo (para decir cuánto falta si es el disco).
    private func writeFailure(_ error: Error) -> DownloadError {
        let remaining = max(0, totalForProgress - alreadyDone - written)
        return DownloadError.writeFailure(error, remaining: remaining, free: freeSpace.availableBytes(at: layout.root), margin: config.margin)
    }

    private func checkpoint(force: Bool) {
        guard let h = handle else { return }
        if !force && written - lastCheckpoint < config.checkpointBytes { return }
        _ = fcntl(h.fileDescriptor, F_FULLFSYNC)
        lastCheckpoint = written
        meta.confirmed = written; meta.etag = etag
        meta.write(layout.partialMetaURL(file))
    }

    // MARK: delegado de URLSession

    public func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse,
                           completionHandler ch: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let h = r as? HTTPURLResponse else { attemptError = .network("respuesta no válida"); ch(.cancel); return }
        let code = h.statusCode
        if code == 416 {                              // el rango pedido ya no vale: se empieza de cero
            try? discardPartial(); stats.scratch(); attemptError = .network("rango rechazado"); ch(.cancel); return
        }
        guard code == 200 || code == 206 else { attemptError = .http(code); ch(.cancel); return }
        if etag == nil { etag = h.value(forHTTPHeaderField: "ETag") }
        // El tamaño anunciado tiene que ser el del manifiesto: si no, o el manifiesto o el servidor están mal.
        let announced: Int64
        if code == 206, let cr = h.value(forHTTPHeaderField: "Content-Range"), let total = cr.split(separator: "/").last.flatMap({ Int64($0) }) {
            announced = total
            let start = cr.split(separator: " ").last?.split(separator: "-").first.flatMap { Int64($0) } ?? -1
            if start != startOffset { attemptError = .network("el servidor empezó en otro punto"); try? discardPartial(); ch(.cancel); return }
        } else if code == 200 {
            announced = h.expectedContentLength
            if startOffset > 0 {                      // pedimos un rango y nos dio todo: se vuelve a empezar de cero
                stats.scratch()
                do { try handle?.truncate(atOffset: 0); try handle?.seek(toOffset: 0) } catch { attemptError = writeFailure(error); ch(.cancel); return }
                written = 0; lastCheckpoint = 0; startOffset = 0; hasher = SHA256()
            }
        } else { announced = -1 }
        if announced >= 0, announced != file.bytes {
            attemptError = .sizeMismatch(expected: file.bytes, announced: announced); try? discardPartial(); ch(.cancel); return
        }
        ch(.allow)
    }

    public func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive d: Data) {
        let room = file.bytes - written
        let data = Int64(d.count) > room ? d.prefix(Int(max(0, room))) : d       // nunca más de lo que dice el manifiesto
        do { try handle?.write(contentsOf: data) } catch { attemptError = writeFailure(error); dataTask.cancel(); return }
        hasher.update(data: data)
        written += Int64(data.count); stats.add(bytes: Int64(data.count))
        checkpoint(force: false)
        let secs = max(0.001, Date().timeIntervalSince(startedAt))
        progress(DownloadProgress(bytesDone: alreadyDone + written, bytesTotal: totalForProgress,
                                  bytesPerSecond: Double(written - startOffset) / secs, waitingForNetwork: false))
        if cancel.isCancelled { dataTask.cancel() }
    }

    public func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        if let e, attemptError == nil, written < file.bytes {
            let ns = e as NSError
            attemptError = ns.code == NSURLErrorCancelled && cancel.isCancelled ? .cancelled : .network(e.localizedDescription)
        }
        checkpoint(force: true)
        done.signal()
    }
}
