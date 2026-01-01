import Foundation

public enum DiskTrip: Equatable, Sendable {
    /// El disco libre cayó más de `dropBytes` dentro de la ventana.
    case rapidDrop(droppedBytes: Int64)
    /// El disco libre está por debajo del mínimo para cargar un modelo (25 GiB, contrato §3).
    case lowFree(freeBytes: Int64)
}

/// Vigilante de disco. La decisión es una función pura sobre muestras `(tiempo, bytes libres)` para
/// probarla con un disco simulado; `start` la conecta a un hilo que muestrea el disco real.
public final class DiskWatchdog: @unchecked Sendable {
    public struct Config: Sendable {
        public var dropBytes: Int64 = 2 * 1_000_000_000
        public var windowSec: Double = 60
        public var minFreeBytes: Int64 = 25 * 1_073_741_824
        public var sampleEverySec: Double = 0.25
        public init() {}
        static func bytes(_ x: Double) -> Int64 { x.isFinite ? Int64(max(0, min(x, 9.0e18))) : 0 }
        public init(settings: LimitsSetting) {
            // Segunda red: `Int64(Double)` aborta con un valor fuera de rango; aquí se acota antes de convertir.
            dropBytes = Config.bytes(settings.diskDropGB * 1_000_000_000)
            windowSec = settings.diskWindowSec
            minFreeBytes = Config.bytes(settings.minFreeGiB * 1_073_741_824)
        }
    }

    private let config: Config
    private let clock: Clock
    private let freeBytes: @Sendable () -> Int64
    private let onTrip: @Sendable (DiskTrip) -> Void
    private let lock = NSLock()
    private var samples: [(t: TimeInterval, free: Int64)] = []
    private var thread: Thread?
    private var stopFlag = false
    private var tripped: DiskTrip?

    public init(config: Config = Config(), clock: Clock = SystemClock(),
                freeBytes: @escaping @Sendable () -> Int64 = DiskWatchdog.systemFreeBytes,
                onTrip: @escaping @Sendable (DiskTrip) -> Void) {
        self.config = config; self.clock = clock; self.freeBytes = freeBytes; self.onTrip = onTrip
    }

    public var trip: DiskTrip? { lock.lock(); defer { lock.unlock() }; return tripped }

    /// Evalúa una muestra. Devuelve el disparo si lo hay (y no se repite).
    @discardableResult
    public func evaluate(free: Int64, at t: TimeInterval) -> DiskTrip? {
        lock.lock()
        samples.append((t, free))
        samples.removeAll { t - $0.t > config.windowSec }
        var result: DiskTrip?
        if tripped == nil {
            if free < config.minFreeBytes {
                result = .lowFree(freeBytes: free)
            } else if let high = samples.map({ $0.free }).max(), high - free > config.dropBytes {
                result = .rapidDrop(droppedBytes: high - free)
            }
            tripped = result
        }
        lock.unlock()
        if let result { onTrip(result) }
        return result
    }

    public func start() {
        lock.lock()
        guard thread == nil else { lock.unlock(); return }
        stopFlag = false
        let th = Thread { [weak self] in
            while let self, !self.isStopped {
                self.evaluate(free: self.freeBytes(), at: self.clock.now)
                Thread.sleep(forTimeInterval: self.config.sampleEverySec)
            }
        }
        th.name = "skywhisper.disk-watchdog"
        thread = th
        lock.unlock()
        th.start()
    }

    public func stop() {
        lock.lock(); stopFlag = true; thread = nil; lock.unlock()
    }

    private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopFlag }

    /// Bytes libres del volumen de datos (`/System/Volumes/Data`), con lo purgable, como los ve Finder.
    @Sendable public static func systemFreeBytes() -> Int64 {
        let url = URL(fileURLWithPath: "/System/Volumes/Data")
        if let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let n = v.volumeAvailableCapacityForImportantUsage { return n }
        var st = statfs()
        return statfs("/System/Volumes/Data", &st) == 0 ? Int64(st.f_bavail) * Int64(st.f_bsize) : 0
    }
}
