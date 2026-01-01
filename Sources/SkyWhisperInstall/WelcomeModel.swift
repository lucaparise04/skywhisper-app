import Foundation
import Combine

/// Los tres permisos que guía la bienvenida (el mismo trío que `PermissionKind` de la plataforma; aquí no se importa AppKit).
public enum WelcomePermission: String, CaseIterable, Sendable { case microphone, accessibility, inputMonitoring }
public enum WelcomePermissionState: String, Sendable { case granted, denied, notDetermined }

/// Costura con el sistema. La real vive en la app (`Permissions.status/openPanel`); las pruebas y las capturas usan una falsa.
public protocol PermissionProviding: AnyObject {
    func state(_ p: WelcomePermission) -> WelcomePermissionState
    func openPanel(_ p: WelcomePermission)
    /// Solo el micrófono se pide con el aviso del sistema.
    func requestMicrophone()
}

/// Lo que la bienvenida comprueba en silencio del Mac (paso 1).
public struct SystemSnapshot: Equatable, Sendable {
    public var appleSilicon: Bool
    public var osMajor: Int
    public var physicalMemory: UInt64
    public var freeDiskBytes: Int64
    public init(appleSilicon: Bool, osMajor: Int, physicalMemory: UInt64, freeDiskBytes: Int64) {
        self.appleSilicon = appleSilicon; self.osMajor = osMajor; self.physicalMemory = physicalMemory; self.freeDiskBytes = freeDiskBytes
    }
    public static func current(modelsRoot: URL, free: FreeSpaceProvider = SystemFreeSpace()) -> SystemSnapshot {
        #if arch(arm64)
        let arm = true
        #else
        let arm = false
        #endif
        return SystemSnapshot(appleSilicon: arm, osMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                              physicalMemory: ProcessInfo.processInfo.physicalMemory, freeDiskBytes: free.availableBytes(at: modelsRoot))
    }
}

public enum WelcomeProblem: Equatable, Sendable {
    case notAppleSilicon, oldSystem(Int), notEnoughDisk(missingBytes: Int64)
}

public enum WelcomeChecks {
    public static let minimumMajor = 14
    /// Lo que hay que tener libre para bajar lo que falta (con el margen de siempre).
    public static func evaluate(_ s: SystemSnapshot, neededBytes: Int64) -> [WelcomeProblem] {
        var out: [WelcomeProblem] = []
        if !s.appleSilicon { out.append(.notAppleSilicon) }
        if s.osMajor < minimumMajor { out.append(.oldSystem(s.osMajor)) }
        let required = neededBytes + DiskGuard.margin
        if s.freeDiskBytes < required { out.append(.notEnoughDisk(missingBytes: required - s.freeDiskBytes)) }
        return out
    }
}

/// Los seis pasos de la bienvenida y su lógica. Sin AppKit: la ventana y las vistas viven en la app.
public final class WelcomeModel: ObservableObject {
    public static let stepCount = 6

    @Published public private(set) var step: Int
    @Published public private(set) var permissions: [WelcomePermission: WelcomePermissionState] = [:]
    @Published public private(set) var problems: [WelcomeProblem] = []
    @Published public private(set) var tier: MemoryTier
    @Published public private(set) var consented = false
    /// En el nivel Ligero la limpieza local es una opción avisada, apagada de fábrica.
    @Published public var wantsLocalCleanup: Bool

    public let coordinator: InstallCoordinator
    private let provider: PermissionProviding
    private let snapshot: () -> SystemSnapshot
    private var bag = Set<AnyCancellable>()

    public init(coordinator: InstallCoordinator, permissions: PermissionProviding, snapshot: @escaping () -> SystemSnapshot,
                resumeAt: Int = 1) {
        self.coordinator = coordinator; provider = permissions; self.snapshot = snapshot
        step = min(max(1, resumeAt), Self.stepCount)
        tier = coordinator.tier
        wantsLocalCleanup = coordinator.tier == .completo
        refreshPermissions()
        evaluateSystem()
        coordinator.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
    }

    // MARK: paso 1

    public func evaluateSystem() {
        let s = snapshot()
        tier = MemoryTier.tier(physicalMemory: s.physicalMemory)
        wantsLocalCleanup = (tier == .completo)
        problems = WelcomeChecks.evaluate(s, neededBytes: remainingDownloadBytes)
    }
    public var canStart: Bool { problems.isEmpty }
    /// Lo que se bajará según el nivel elegido (la limpieza solo si se quiere).
    public var remainingDownloadBytes: Int64 {
        let d = coordinator.downloader
        return d.remainingBytes(ModelID.voice) + (wantsLocalCleanup ? d.remainingBytes(ModelID.cleanup) : 0)
    }

    // MARK: paso 2

    /// «Descargar»: el permiso para conectarse se da aquí, una sola vez y a la vista.
    public func startDownload() {
        guard canStart else { return }
        consented = true
        coordinator.start(withCleanup: wantsLocalCleanup)
    }
    /// «Pausar» y «Cancelar» conservan lo bajado; «Reanudar» y «Reintentar» siguen donde se quedó.
    public func pauseDownload() { coordinator.pause() }
    public func resumeDownload() { guard canStart else { return }; consented = true; coordinator.start(withCleanup: wantsLocalCleanup) }
    /// «Quitar lo descargado»: borra lo bajado del modelo y deja la descarga sin empezar.
    public func removeDownloaded() {
        coordinator.removeDownloaded(ModelID.voice); coordinator.removeDownloaded(ModelID.cleanup); consented = false
    }
    /// Tras cerrar o perder la app a mitad de una descarga: ya hubo permiso para conectarse, así que sigue sola donde se quedó.
    public func resumeIfWasDownloading() {
        let wasDownloading = coordinator.savedState.modelos.values.contains { $0.estado == "descargando" }
        guard wasDownloading, canStart else { return }
        consented = true
        coordinator.start(withCleanup: wantsLocalCleanup)
    }

    /// Solo para las capturas: da por empezada la descarga (el aviso de conexión ya se dio).
    public func startPreview() { consented = true }
    public var isDownloading: Bool {
        for p in [coordinator.voice, coordinator.cleanup] { if case .downloading = p { return true }; if case .waitingForNetwork = p { return true } }
        return false
    }
    public var voiceReady: Bool { if case .done = coordinator.voice { return true }; return false }
    public var cleanupReady: Bool { if case .done = coordinator.cleanup { return true }; return false }
    public var downloadsSettled: Bool { voiceReady && (cleanupReady || !wantsLocalCleanup) }

    // MARK: paso 3

    public func refreshPermissions() {
        var next: [WelcomePermission: WelcomePermissionState] = [:]
        for p in WelcomePermission.allCases { next[p] = provider.state(p) }
        if next != permissions { permissions = next }
    }
    public var allPermissionsGranted: Bool { WelcomePermission.allCases.allSatisfy { permissions[$0] == .granted } }
    public func openPanel(_ p: WelcomePermission) {
        if p == .microphone, permissions[p] == .notDetermined { provider.requestMicrophone() } else { provider.openPanel(p) }
    }

    // MARK: pasos 4 a 6

    /// El dictado de prueba se activa en cuanto está la voz, aunque la limpieza siga bajando.
    public var canTryDictation: Bool { voiceReady }
    /// Listo solo si lo importante está de verdad: la voz y los tres permisos.
    public var isReallyReady: Bool { voiceReady && allPermissionsGranted }

    // MARK: navegación

    public func isSatisfied(_ n: Int) -> Bool {
        switch n {
        case 2: return downloadsSettled
        case 3: return allPermissionsGranted
        default: return false
        }
    }
    public func next() {
        var n = step + 1
        while n < Self.stepCount, n == 2 || n == 3, isSatisfied(n) { n += 1 }       // lo ya concedido o ya bajado se salta
        go(to: min(n, Self.stepCount))
    }
    public func back() { go(to: max(1, step - 1)) }
    public func go(to n: Int) {
        step = min(max(1, n), Self.stepCount)
        if step < Self.stepCount { coordinator.recordWelcome(.step(step)) }
    }
    public func finish() { coordinator.recordWelcome(.done) }
    public var progressFraction: Double { Double(step) / Double(Self.stepCount) }
}
