import Foundation

/// Temporizador inyectable: solo sirve para que venzan las ventanas del gesto.
public protocol GestureScheduler: AnyObject {
    /// Programa `action` para el instante `deadline` (reloj monótono del `Clock`); sustituye al anterior.
    func schedule(at deadline: TimeInterval, _ action: @escaping () -> Void)
    func cancel()
}

/// Une `KeyGesture` con el controlador: recibe eventos de la tecla (del tap real o del canal de pruebas), hace vencer las
/// ventanas con el temporizador inyectado y entrega las órdenes. Un único hilo lógico: todo pasa por `queue`.
public final class HotkeyDriver: @unchecked Sendable {
    public let gesture: KeyGesture
    private let controller: DictationController
    private let scheduler: GestureScheduler
    private let clock: Clock
    private let queue: DispatchQueue?
    private let lock = NSLock()
    /// Se llama cuando empieza o acaba la captura (para habilitar el tap activo de Esc).
    public var onCapturingChanged: ((Bool) -> Void)?
    private var lastCapturing = false

    public init(gesture: KeyGesture = KeyGesture(), controller: DictationController, scheduler: GestureScheduler,
                clock: Clock = SystemClock(), queue: DispatchQueue? = nil) {
        self.gesture = gesture; self.controller = controller; self.scheduler = scheduler; self.clock = clock; self.queue = queue
    }

    public func feed(_ event: KeyEvent) {
        lock.lock(); defer { lock.unlock() }
        apply(gesture.handle(event), at: event.time)
        rearm()
    }

    /// La captura terminó sola (tope de duración de 10 minutos): la máquina de la tecla vuelve a reposo, el tap de Esc se apaga y
    /// la siguiente pulsación empieza un dictado nuevo en vez de «parar» uno que ya no existe.
    public func captureEndedExternally() {
        lock.lock(); defer { lock.unlock() }
        gesture.reset()
        apply([], at: clock.now)
        rearm()
    }

    private func fireDeadline() {
        lock.lock(); defer { lock.unlock() }
        let now = clock.now
        apply(gesture.advance(to: now + 0.0001), at: now)
        rearm()
    }

    private func apply(_ commands: [KeyCommand], at t: TimeInterval) {
        for c in commands { controller.perform(c, at: t) }
        let capturing = gesture.isCapturing
        if capturing != lastCapturing { lastCapturing = capturing; onCapturingChanged?(capturing) }
    }

    private func rearm() {
        if let d = gesture.nextDeadline { scheduler.schedule(at: d) { [weak self] in self?.fireDeadline() } }
        else { scheduler.cancel() }
    }
}

/// Temporizador real (producción): un `DispatchSourceTimer` sobre el reloj del sistema.
public final class DispatchGestureScheduler: GestureScheduler, @unchecked Sendable {
    private let clock: Clock
    private let queue: DispatchQueue
    private var timer: DispatchSourceTimer?
    private let lock = NSLock()
    public init(clock: Clock = SystemClock(), queue: DispatchQueue = DispatchQueue(label: "skywhisper.gesture.timer")) {
        self.clock = clock; self.queue = queue
    }
    public func schedule(at deadline: TimeInterval, _ action: @escaping () -> Void) {
        lock.lock(); defer { lock.unlock() }
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + max(0, deadline - clock.now) + 0.002)
        t.setEventHandler(handler: action)
        timer = t; t.resume()
    }
    public func cancel() { lock.lock(); timer?.cancel(); timer = nil; lock.unlock() }
}
