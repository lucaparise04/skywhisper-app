import Foundation

/// Un campo de texto de otra app, tal como lo ve Accesibilidad. `isSecure` se sabe SIN leer su contenido.
public protocol FieldHandle: AnyObject {
    var isSecure: Bool { get }
    /// El texto entero del campo, o `nil` si la app no lo deja leer (VS Code y otras hechas con Electron suelen no dejar).
    func readValue() -> String?
}

/// Lo que el observador necesita del sistema (Accesibilidad en la app real; un campo falso en las pruebas).
public protocol FieldAccess: AnyObject {
    func frontPid() -> Int32?
    /// La «entrada segura» del sistema (un campo de contraseña tiene el foco): no se lee nada.
    func secureInputEnabled() -> Bool
    func focusedField() -> FieldHandle?
}

/// Mira el campo donde se pegó un dictado, para ver si el usuario lo corrige. Todo con límites:
///  - **hasta 60 s** desde el pegado, y se corta antes si cambia la app de delante, si el usuario vuelve a dictar o si el campo es seguro;
///  - compara cuando el trozo pegado lleva **4 s sin cambiar**; solo lee **alrededor de lo que pegó la app** (ancla de unas palabras antes y
///    después) y no guarda ese texto: lo que lee vive en memoria hasta que termina la mirada;
///  - **nunca** en un campo de contraseña ni con la entrada segura puesta (0 lecturas del contenido), y nunca registrando teclas;
///  - si la app no deja leer su campo, se rinde en silencio (no se fuerza `AXManualAccessibility`, que cambia cómo se porta VS Code);
///  - con el interruptor apagado no mira nada.
/// La mirada la mueve un temporizador propio (1 s); las pruebas lo apagan (`autoPoll: false`) y llaman a `tick()` con un reloj manual.
public final class CorrectionWatcher: @unchecked Sendable {
    public struct Config: Sendable {
        public var windowSec: TimeInterval = 60
        public var quietSec: TimeInterval = 4
        public var pollSec: TimeInterval = 1
        /// Espera hasta la primera pasada tras pegar (deja que la app termine de pegar).
        public var firstPollSec: TimeInterval = 0.4
        /// Veces seguidas que puede fallar una lectura antes de rendirse («la app no deja»).
        public var unreadableLimit = 3
        /// Veces que se intenta encontrar lo pegado dentro del campo antes de rendirse.
        public var locateAttempts = 3
        /// Caracteres de ancla a cada lado de lo pegado.
        public var anchorChars = 24
        public init() {}
    }

    public enum End: String, Sendable { case deadline, appChanged, dictated, secureField, unreadable, notFound, disabled, replaced, stopped }

    private let access: FieldAccess
    private let clock: Clock
    private let enabled: () -> Bool
    private let config: Config
    private let deliver: (_ pasted: String, _ corrected: String) -> Void
    private let log: Log?
    private let autoPoll: Bool
    private let queue = DispatchQueue(label: "skywhisper.learn.watch", qos: .utility)

    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var gen = 0
    private var state: State?
    /// Por qué terminó la última mirada (pruebas y registro).
    public private(set) var lastEnd: End?
    /// Cuántas veces se leyó el contenido de un campo (pruebas: con un campo seguro o con el interruptor apagado, 0).
    public private(set) var contentReads = 0

    private struct State {
        var pid: Int32
        var startedAt: TimeInterval
        var baseline: String          // lo último que se comparó (al principio, lo pegado)
        var located = false
        var prefix = "", suffix = ""
        var lastRegion = ""
        var lastChangeAt: TimeInterval
        var locateTries = 0
        var unreadable = 0
    }

    public init(access: FieldAccess, clock: Clock = SystemClock(), config: Config = Config(), autoPoll: Bool = true,
                enabled: @escaping () -> Bool, log: Log? = nil, deliver: @escaping (_ pasted: String, _ corrected: String) -> Void) {
        self.access = access; self.clock = clock; self.config = config; self.autoPoll = autoPoll
        self.enabled = enabled; self.log = log; self.deliver = deliver
    }

    public var isWatching: Bool { lock.lock(); defer { lock.unlock() }; return state != nil }

    /// Tras pegar `pasted`: empieza a mirar. Barato (no lee nada): la primera lectura llega en la primera pasada.
    public func begin(pasted: String) {
        guard enabled() else { log?.info("learn_skipped", ["why": .code("disabled")]); return }
        guard let pid = access.frontPid() else { return }
        lock.lock()
        if state != nil { finishLocked(.replaced) }
        gen += 1
        state = State(pid: pid, startedAt: clock.now, baseline: pasted, lastRegion: pasted, lastChangeAt: clock.now)
        let myGen = gen
        lock.unlock()
        if autoPoll {
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + config.firstPollSec, repeating: config.pollSec)
            // Si la mirada de este temporizador ya terminó (o la reemplazó otra), el propio temporizador se para: no queda ninguno huérfano.
            t.setEventHandler { [weak self, weak t] in if self?.tick(generation: myGen) != true { t?.cancel() } }
            lock.lock(); timer = t; lock.unlock()
            t.resume()
        }
    }

    /// El usuario vuelve a dictar, o cualquier otro motivo para dejar de mirar.
    public func cancel(_ why: End = .dictated) {
        lock.lock(); defer { lock.unlock() }
        if state != nil { finishLocked(why) }
    }

    /// Una pasada de mirada (la llama el temporizador; las pruebas, a mano).
    public func tick() { _ = tick(generation: nil) }

    /// `false` si esta mirada ya no existe (terminó o la reemplazó otra): el temporizador que la movía se para.
    @discardableResult
    private func tick(generation: Int?) -> Bool {
        lock.lock()
        guard var s = state, generation == nil || generation == gen else { lock.unlock(); return false }
        let now = clock.now
        func stop(_ why: End) -> Bool { finishLocked(why); lock.unlock(); return false }
        func keep(_ next: State) -> Bool { state = next; lock.unlock(); return true }
        func fail(_ cur: State) -> Bool {
            var t = cur; t.unreadable += 1
            if t.unreadable >= config.unreadableLimit { return stop(.unreadable) }
            return keep(t)
        }
        if !enabled() { return stop(.disabled) }
        if now - s.startedAt >= config.windowSec { return stop(.deadline) }
        if access.frontPid() != s.pid { return stop(.appChanged) }
        if access.secureInputEnabled() { return stop(.secureField) }
        guard let field = access.focusedField() else { return fail(s) }
        if field.isSecure { return stop(.secureField) }                  // sin leer su contenido
        contentReads += 1
        guard let value = field.readValue() else { return fail(s) }
        s.unreadable = 0

        if !s.located {
            guard let r = value.range(of: s.baseline, options: .backwards) else {
                s.locateTries += 1
                return s.locateTries >= config.locateAttempts ? stop(.notFound) : keep(s)
            }
            s.prefix = String(value[..<r.lowerBound].suffix(config.anchorChars))
            s.suffix = String(value[r.upperBound...].prefix(config.anchorChars))
            s.located = true; s.lastRegion = s.baseline; s.lastChangeAt = now
            return keep(s)
        }
        guard let region = extract(value, prefix: s.prefix, suffix: s.suffix) else { return keep(s) }
        if region != s.lastRegion { s.lastRegion = region; s.lastChangeAt = now; return keep(s) }
        if region != s.baseline, now - s.lastChangeAt >= config.quietSec {
            let before = s.baseline
            s.baseline = region
            _ = keep(s)
            deliver(before, region)
            return true
        }
        return keep(s)
    }

    // MARK: interior (con el cerrojo puesto)

    private func finishLocked(_ why: End) {
        timer?.cancel(); timer = nil
        state = nil
        lastEnd = why
        log?.info("learn_watch_end", ["why": .code(why.rawValue)])
    }

    /// El trozo del campo que queda entre las anclas (lo que era lo pegado, con lo que el usuario le hizo).
    private func extract(_ value: String, prefix: String, suffix: String) -> String? {
        var start = value.startIndex
        if !prefix.isEmpty {
            guard let p = value.range(of: prefix, options: .backwards) else { return nil }
            start = p.upperBound
        }
        var end = value.endIndex
        if !suffix.isEmpty {
            guard let q = value.range(of: suffix, range: start..<value.endIndex) else { return nil }
            end = q.lowerBound
        }
        guard start <= end else { return nil }
        return String(value[start..<end])
    }
}
