import Foundation

/// La marca `.completo`: se escribe al final, cuando todos los archivos del modelo están en su sitio con la huella comprobada.
public struct CompletionMark: Codable, Equatable, Sendable {
    public var revision: String
    public var archivos: [String: String]       // ruta → sha256
}

public enum ModelDownloadError: Error, Equatable, CustomStringConvertible {
    case unknownModel(String)
    case download(DownloadError)
    public var description: String {
        switch self {
        case .unknownModel(let m): return "Modelo desconocido: \(m)."
        case .download(let d): return d.description
        }
    }
}

/// Baja los archivos de un modelo uno tras otro. Antes del primer byte mide el disco para todo lo que falta; si no cabe, no crea nada.
public final class ModelDownloader: @unchecked Sendable {
    public let manifest: ModelManifest
    public let source: ModelSource
    public let modelsRoot: URL
    let config: DownloadConfig
    let sessionConfiguration: URLSessionConfiguration?
    let freeSpace: FreeSpaceProvider
    let sleep: (TimeInterval) -> Void
    public let stats: DownloadStats

    public init(manifest: ModelManifest, source: ModelSource, modelsRoot: URL, config: DownloadConfig = DownloadConfig(),
                sessionConfiguration: URLSessionConfiguration? = nil, freeSpace: FreeSpaceProvider = SystemFreeSpace(),
                sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }, stats: DownloadStats = DownloadStats()) {
        self.manifest = manifest; self.source = source; self.modelsRoot = modelsRoot; self.config = config
        self.sessionConfiguration = sessionConfiguration; self.freeSpace = freeSpace; self.sleep = sleep; self.stats = stats
    }

    public func layout(_ id: String) -> ModelLayout { ModelLayout(root: modelsRoot.appendingPathComponent(id, isDirectory: true)) }

    /// Lo que falta por bajar de un modelo (descontado lo ya confirmado).
    public func remainingBytes(_ id: String) -> Int64 { manifest.model(id).map { layout($0.id).missingBytes($0) } ?? 0 }

    /// Termina con el modelo completo y marcado, o lanza. Reanuda donde se quedó.
    public func download(_ id: String, cancel: CancelToken = CancelToken(), progress: @escaping (DownloadProgress) -> Void = { _ in }) throws {
        guard let spec = manifest.model(id) else { throw ModelDownloadError.unknownModel(id) }
        let lay = layout(id)
        let remaining = lay.missingBytes(spec)
        if remaining > 0 {
            // Antes del primer byte y antes de crear ninguna carpeta.
            let free = freeSpace.availableBytes(at: modelsRoot)
            do { try DiskGuard.check(neededBytes: remaining, free: free, margin: config.margin) }
            catch let d as DiskError { throw ModelDownloadError.download(.disk(d)) }
        }
        try retireStale(spec, lay)
        if lay.isComplete(spec) { try writeMark(spec, lay); return }
        do { try FileManager.default.createDirectory(at: lay.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        catch { throw ModelDownloadError.download(DownloadError.writeFailure(error, remaining: remaining, free: freeSpace.availableBytes(at: modelsRoot), margin: config.margin)) }
        let total = spec.totalBytes
        var done = spec.archivos.filter(lay.hasFile).reduce(Int64(0)) { $0 + $1.bytes }
        for f in spec.archivos where !lay.hasFile(f) {
            let dl = FileDownloader(url: source.url(model: spec, file: f), file: f, layout: lay, config: config,
                                    sessionConfiguration: sessionConfiguration, freeSpace: freeSpace, sleep: sleep, stats: stats,
                                    cancel: cancel, alreadyDone: done, totalForProgress: total, progress: progress)
            do { try dl.run() } catch let e as DownloadError { throw ModelDownloadError.download(e) }
            done += f.bytes
        }
        try writeMark(spec, lay)
        progress(DownloadProgress(bytesDone: total, bytesTotal: total, bytesPerSecond: 0, waitingForNetwork: false))
    }

    /// Una revisión nueva en el manifiesto: lo que la marca vieja dice con otra huella se retira; lo igual se conserva (0 bytes de red).
    private func retireStale(_ spec: ModelSpec, _ lay: ModelLayout) throws {
        guard let d = try? Data(contentsOf: lay.marker), let mark = try? JSONDecoder().decode(CompletionMark.self, from: d) else { return }
        if mark.revision == spec.revision && spec.archivos.allSatisfy({ mark.archivos[$0.ruta] == $0.sha256 }) { return }
        try? FileManager.default.removeItem(at: lay.marker)
        for f in spec.archivos where mark.archivos[f.ruta] != f.sha256 { try? FileManager.default.removeItem(at: lay.finalURL(f)) }
    }

    private func writeMark(_ spec: ModelSpec, _ lay: ModelLayout) throws {
        let mark = CompletionMark(revision: spec.revision, archivos: Dictionary(uniqueKeysWithValues: spec.archivos.map { ($0.ruta, $0.sha256) }))
        do {
            try JSONEncoder().encode(mark).write(to: lay.marker, options: .atomic)
            try? FileManager.default.removeItem(at: lay.downloads)
        } catch { throw ModelDownloadError.download(DownloadError.writeFailure(error, remaining: 0, free: freeSpace.availableBytes(at: modelsRoot), margin: config.margin)) }
    }

    /// «Quitar lo descargado»: borra el modelo entero (archivos, marca y parciales).
    public func removeModel(_ id: String) { try? FileManager.default.removeItem(at: layout(id).root) }
    /// Conserva el parcial para «Reanudar» o lo borra.
    public func removePartials(_ id: String) { layout(id).removePartials() }
}
