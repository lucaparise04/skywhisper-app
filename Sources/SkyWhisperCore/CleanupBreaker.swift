import Foundation

/// Con el Mac cargado, la limpieza con el modelo vencía 60 de 60 veces y cada dictado perdía 1,5 s esperándola para nada.
/// Tras `tripAfter` vencimientos seguidos, deja de esperarla (se pega la versión por reglas, que no tarda). De vez en cuando
/// (`probeEvery` dictados, o `probeAfterSec` desde el último intento) vuelve a probar con el plazo normal: si llega a tiempo, se cierra solo.
/// El estado se ve en Estilo (`isOpen`), nunca en silencio.
public final class CleanupBreaker: @unchecked Sendable {
    public struct Config: Equatable, Sendable {
        public var tripAfter = 5
        public var probeEvery = 6
        public var probeAfterSec: TimeInterval = 120
        public init() {}
    }

    public enum Decision: Equatable, Sendable { case wait, skip, probe }

    private let lock = NSLock()
    private let clock: Clock
    private var config: Config
    private var consecutiveTimeouts = 0
    private var open = false
    private var sinceProbe = 0
    private var lastAttemptAt: TimeInterval = 0
    /// Se avisa (fuera del cerrojo) cuando se abre o se cierra.
    public var onChange: ((Bool) -> Void)?

    public init(config: Config = Config(), clock: Clock = SystemClock()) { self.config = config; self.clock = clock }

    public var isOpen: Bool { lock.lock(); defer { lock.unlock() }; return open }
    public func update(_ c: Config) { lock.lock(); config = c; lock.unlock() }

    /// Antes de limpiar un dictado: ¿esperar el plazo normal, saltarse la espera o probar si ya llega?
    public func decide() -> Decision {
        lock.lock(); defer { lock.unlock() }
        guard open else { return .wait }
        sinceProbe += 1
        if sinceProbe >= config.probeEvery || clock.now - lastAttemptAt >= config.probeAfterSec {
            sinceProbe = 0; lastAttemptAt = clock.now
            return .probe
        }
        return .skip
    }

    /// Después de limpiar (solo cuenta lo que se esperó de verdad: `wait` y `probe`).
    public func record(_ result: CleanupResult) {
        var changed: Bool?
        lock.lock()
        switch result.outcome {
        case .timeout where result.reason != "no_budget":
            consecutiveTimeouts += 1
            lastAttemptAt = clock.now
            if !open, consecutiveTimeouts >= config.tripAfter { open = true; sinceProbe = 0; changed = true }
        case .model, .guardRejected:         // el modelo contestó a tiempo (la guarda es otra cosa)
            consecutiveTimeouts = 0
            if open { open = false; changed = false }
        default: break                        // reglas, apagada, sin presupuesto: no dice nada de la velocidad del modelo
        }
        lock.unlock()
        if let changed { onChange?(changed) }
    }
}
