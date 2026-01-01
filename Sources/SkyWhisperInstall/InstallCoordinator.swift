import Foundation
import Combine

public enum ModelPhase: Equatable, Sendable {
    case pending
    case downloading(DownloadProgress)
    case paused
    case waitingForNetwork
    case failed(InstallFailure)
    case done
}

/// Por qué se detuvo una descarga, en forma que la interfaz sabe poner en palabras (los textos viven en la app).
public enum InstallFailure: Equatable, Sendable {
    case notEnoughDisk(missingBytes: Int64)
    /// El disco se llenó con la descarga en marcha (antes de empezar había sitio): dice cuánto falta para acabar.
    case diskFull(missingBytes: Int64)
    case damagedFile
    case serverRefused(Int)
    case network
    case other(String)

    init(_ e: ModelDownloadError) {
        guard case .download(let d) = e else { self = .other("\(e)"); return }
        switch d {
        case .disk(.insufficient(let m)): self = .notEnoughDisk(missingBytes: m)
        case .diskFull(let m): self = .diskFull(missingBytes: m)
        case .corrupted, .sizeMismatch: self = .damagedFile
        case .http(let c): self = .serverRefused(c)
        case .network, .retriesExhausted: self = .network
        default: self = .other(d.description)
        }
    }
}

/// Baja la voz y, detrás, la limpieza; guarda el estado en `install.json` y avisa cuando cada una queda lista.
/// Todo lo que la interfaz lee se publica en el hilo principal (`publisher` inyectable para las pruebas).
public final class InstallCoordinator: ObservableObject, @unchecked Sendable {
    @Published public private(set) var voice: ModelPhase = .pending
    @Published public private(set) var cleanup: ModelPhase = .pending

    public let downloader: ModelDownloader
    public let stateURL: URL
    private let publish: (@escaping () -> Void) -> Void
    private var cancel = CancelToken()
    private let queue = DispatchQueue(label: "skywhisper.install", qos: .utility)
    private let group = DispatchGroup()
    private let lock = NSLock()
    private var running = false
    private var wantsCleanup = false
    private var stateCache: InstallState

    /// La voz quedó lista (o ya lo estaba): el dictado de prueba y el motor pueden arrancar.
    public var onVoiceReady: (() -> Void)?
    /// La limpieza quedó lista: hay que relanzar el ayudante con ella.
    public var onCleanupReady: (() -> Void)?

    public init(downloader: ModelDownloader, stateURL: URL, tier: MemoryTier,
                publish: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.downloader = downloader; self.stateURL = stateURL; self.publish = publish
        var s = InstallStateStore.load(url: stateURL) ?? InstallState()
        if InstallStateStore.load(url: stateURL) == nil { s.nivel = tier }
        stateCache = s
        let probe = InstallProbe(manifest: downloader.manifest, modelsRoot: downloader.modelsRoot)
        if probe.voiceReady { voice = .done }
        if probe.cleanupReady { cleanup = .done }
    }

    public var tier: MemoryTier { lock.lock(); defer { lock.unlock() }; return stateCache.nivel }

    /// Con `withCleanup` se baja también la limpieza (nivel Completo, o el Ligero que la pidió como opción avisada).
    public func start(withCleanup: Bool) {
        lock.lock()
        wantsCleanup = withCleanup
        if running { lock.unlock(); return }
        running = true; cancel = CancelToken()
        let token = cancel
        lock.unlock()
        group.enter()
        queue.async { [self] in
            defer { lock.lock(); running = false; lock.unlock(); group.leave() }
            run(ModelID.voice, token: token) { [self] in set(voice: $0) } finished: { [self] in
                recordModel(ModelID.voice, estado: "listo"); publish { self.onVoiceReady?() }
            }
            lock.lock(); let cleanupWanted = wantsCleanup; lock.unlock()
            guard !token.isCancelled, case .done = currentVoice else { return }
            guard cleanupWanted else { return }
            run(ModelID.cleanup, token: token) { [self] in set(cleanup: $0) } finished: { [self] in
                recordModel(ModelID.cleanup, estado: "listo"); publish { self.onCleanupReady?() }
            }
        }
    }

    private var currentVoice: ModelPhase { lock.lock(); defer { lock.unlock() }; return voiceShadow }
    private var voiceShadow: ModelPhase = .pending
    private var cleanupShadow: ModelPhase = .pending

    private func run(_ id: String, token: CancelToken, update: @escaping (ModelPhase) -> Void, finished: @escaping () -> Void) {
        recordModel(id, estado: "descargando")
        do {
            try downloader.download(id, cancel: token) { p in update(p.waitingForNetwork ? .waitingForNetwork : .downloading(p)) }
            update(.done); finished()
        } catch let e as ModelDownloadError {
            if case .download(.cancelled) = e { update(.paused); recordModel(id, estado: "pendiente") }
            else { update(.failed(InstallFailure(e))); recordModel(id, estado: "pendiente") }
        } catch { update(.failed(.other("\(error)"))) }
    }

    private func set(voice p: ModelPhase) { lock.lock(); voiceShadow = p; lock.unlock(); publish { self.voice = p } }
    private func set(cleanup p: ModelPhase) { lock.lock(); cleanupShadow = p; lock.unlock(); publish { self.cleanup = p } }

    /// «Pausar» y «Cancelar» conservan lo bajado (el parcial queda para «Reanudar»).
    public func pause() { lock.lock(); let t = cancel; lock.unlock(); t.cancel() }

    /// «Quitar lo descargado»: borra el modelo y sus parciales.
    public func removeDownloaded(_ id: String) {
        pause(); group.wait()
        downloader.removeModel(id)
        if id == ModelID.voice { set(voice: .pending) } else { set(cleanup: .pending) }
        recordModel(id, estado: "pendiente")
    }

    /// Solo para las capturas sin pantalla: pone una fase a mano (no toca el disco ni la red).
    public func previewSet(voice v: ModelPhase, cleanup c: ModelPhase) { voice = v; cleanup = c }

    /// Las pruebas esperan a que termine la corrida en curso.
    public func waitUntilIdle() { group.wait() }

    private func recordModel(_ id: String, estado: String) {
        lock.lock(); defer { lock.unlock() }
        guard let spec = downloader.manifest.model(id) else { return }
        stateCache.modelos[id] = ModelRecord(revision: spec.revision, estado: estado)
        try? InstallStateStore.save(stateCache, to: stateURL)
    }

    public func recordWelcome(_ progress: WelcomeProgress) {
        lock.lock(); defer { lock.unlock() }
        stateCache.bienvenida = progress
        try? InstallStateStore.save(stateCache, to: stateURL)
    }

    public var savedState: InstallState { lock.lock(); defer { lock.unlock() }; return stateCache }
}
