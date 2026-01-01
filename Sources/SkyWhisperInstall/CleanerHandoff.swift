import Foundation
import SkyWhisperCore

/// El ayudante no carga la limpieza en caliente (`--clean-model` solo se pasa al lanzarlo). Al terminar de bajar la limpieza hay
/// que relanzarlo; si hay un dictado en curso, se espera a que termine (nunca se corta lo que la persona está diciendo).
/// Máquina de estados sin hilos ni temporizadores propios: quien la usa llama a `tick()` cada medio segundo; el reloj es inyectable.
public final class CleanerHandoff: @unchecked Sendable {
    public enum State: Equatable, Sendable { case idle, waitingForDictation(since: TimeInterval), relaunched, failed }

    private let lock = NSLock()
    private var _state: State = .idle
    private let isDictating: @Sendable () -> Bool
    private let relaunch: @Sendable () throws -> Void
    private let clock: Clock
    /// Tope de espera: pasado este plazo se relanza igualmente solo si el dictado ya terminó; nunca antes.
    public let pollInterval: TimeInterval

    public init(isDictating: @escaping @Sendable () -> Bool, relaunch: @escaping @Sendable () throws -> Void,
                clock: Clock = SystemClock(), pollInterval: TimeInterval = 0.5) {
        self.isDictating = isDictating; self.relaunch = relaunch; self.clock = clock; self.pollInterval = pollInterval
    }

    public var state: State { lock.lock(); defer { lock.unlock() }; return _state }

    /// La descarga de la limpieza terminó: relanza ya, o deja la petición en espera.
    public func cleanupDownloaded() {
        lock.lock()
        guard _state == .idle || _state == .failed else { lock.unlock(); return }
        _state = .waitingForDictation(since: clock.now)
        lock.unlock()
        tick()
    }

    /// Llamar cada `pollInterval` mientras el estado sea `waitingForDictation`.
    public func tick() {
        lock.lock()
        guard case .waitingForDictation = _state else { lock.unlock(); return }
        if isDictating() { lock.unlock(); return }          // un dictado en curso: se espera, sin relanzar
        _state = .relaunched
        lock.unlock()
        do { try relaunch() } catch { lock.lock(); _state = .failed; lock.unlock() }
    }

    public var isWaiting: Bool { if case .waitingForDictation = state { return true }; return false }
}
