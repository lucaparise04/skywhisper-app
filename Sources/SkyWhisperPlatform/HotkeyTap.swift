import AppKit
import CoreGraphics
import SkyWhisperCore

/// Entrada de teclado de bajo nivel.
/// · Tap principal, de SOLO escucha: flagsChanged y keyDown. Distingue izquierda y derecha por el bit de dispositivo
///   (⌥ derecho `0x40`, ⌘ derecho `0x10`, IOLLEvent.h:257-259) y usa la MARCA DE TIEMPO DEL EVENTO.
/// · Tap de Esc, ACTIVO, habilitado solo mientras hay captura: consume Esc (si no, le llegaría también a la app activa y en
///   Terminal interrumpiría a Claude Code). Se deshabilita al acabar la captura.
/// · Un vigilante reactiva los taps si el sistema los desactiva.
public final class HotkeyTap: @unchecked Sendable {
    public struct Observed: Sendable { public var kind: String; public var keyCode: Int; public var flags: UInt64; public var timestampNs: UInt64; public var rawTimestamp: UInt64; public var domain: String; public var seenNs: UInt64 }

    public var hotkey: HotkeySetting { didSet { decoder.hotkey = hotkey } }
    /// Mientras Ajustes escucha una tecla nueva («Cambiar…»), la tecla de siempre no debe empezar un dictado.
    public var isSuspended = false
    private var decoder: HotkeyDecoder
    private let sink: (KeyEvent) -> Void
    private let queue: DispatchQueue
    private var mainTap: CFMachPort?
    private var escTap: CFMachPort?
    private var sources: [CFRunLoopSource] = []
    private var watchdog: Timer?
    private let lock = NSLock()
    private var observedRing: [Observed] = []
    public private(set) var reenableCount = 0
    public private(set) var escConsumed = 0
    private var escWanted = false      // hay captura: el tap de Esc debe estar habilitado
    private var escWarned = false
    private let log: Log?

    public init(hotkey: HotkeySetting, queue: DispatchQueue = DispatchQueue(label: "skywhisper.hotkey", qos: .userInteractive),
                log: Log? = nil, sink: @escaping (KeyEvent) -> Void) {
        self.hotkey = hotkey; self.decoder = HotkeyDecoder(hotkey: hotkey); self.queue = queue; self.sink = sink; self.log = log
    }

    public var isRunning: Bool { mainTap != nil }
    /// ¿Existe la parte que lee Esc? Sin ella (falta Accesibilidad) Esc no cancela el dictado y, antes, nadie se enteraba.
    public var escAvailable: Bool { escTap != nil }
    public var mainTapEnabled: Bool { mainTap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
    public var escTapEnabled: Bool { escTap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    /// Devuelve `false` si falta el permiso de Monitorización de entrada (la app lo dice en el menú).
    @discardableResult
    public func start() -> Bool {
        if mainTap != nil { return true }          // idempotente: la reintenta un temporizador (M6)
        guard CGPreflightListenEventAccess() else { return false }
        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue | 1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue
                                | 1 << CGEventType.leftMouseDown.rawValue | 1 << CGEventType.rightMouseDown.rawValue | 1 << CGEventType.otherMouseDown.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                        eventsOfInterest: mask, callback: { _, type, event, ref in
            Unmanaged<HotkeyTap>.fromOpaque(ref!).takeUnretainedValue().mainCallback(type, event)
            return Unmanaged.passUnretained(event)
        }, userInfo: me) else { return false }
        mainTap = t
        add(t)

        if !createEscTap() { log?.error("esc_tap_not_created", [:]) }      // un tap ACTIVO exige Accesibilidad; sin él, Esc no cancela
        watchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.ensureEnabled() }
        return true
    }

    /// Crea la parte que lee Esc (activa: consume la tecla). Se llama al arrancar y, si falló, otra vez cuando llega el permiso.
    @discardableResult
    private func createEscTap() -> Bool {
        if escTap != nil { return true }
        guard AXIsProcessTrusted() else { return false }
        let me = Unmanaged.passUnretained(self).toOpaque()
        let escMask = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue)
        guard let e = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: escMask, callback: { _, type, event, ref in
            Unmanaged<HotkeyTap>.fromOpaque(ref!).takeUnretainedValue().escCallback(type, event)
        }, userInfo: me) else { return false }
        escTap = e; add(e)
        CGEvent.tapEnable(tap: e, enable: escWanted)          // si ya hay una captura en marcha, nace habilitado
        return true
    }

    private func add(_ tap: CFMachPort) {
        let s = CFMachPortCreateRunLoopSource(nil, tap, 0)!
        CFRunLoopAddSource(CFRunLoopGetMain(), s, .commonModes)
        sources.append(s)
    }

    public func stop() {
        watchdog?.invalidate(); watchdog = nil
        for t in [mainTap, escTap].compactMap({ $0 }) { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t) }
        for s in sources { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        sources = []; mainTap = nil; escTap = nil; escWarned = false
    }

    /// El tap activo de Esc solo existe mientras hay captura.
    public func setCapturing(_ capturing: Bool) {
        escWanted = capturing
        if capturing, escTap == nil, createEscTap() { log?.info("esc_tap_created_late", [:]) }
        guard let e = escTap else {
            if capturing, !escWarned { escWarned = true; log?.error("esc_unavailable_while_capturing", [:]) }     // antes: silencio total
            return
        }
        CGEvent.tapEnable(tap: e, enable: capturing)
    }

    private func ensureEnabled() {
        if let t = mainTap, !CGEvent.tapIsEnabled(tap: t) { CGEvent.tapEnable(tap: t, enable: true); reenableCount += 1 }
        if escTap == nil, mainTap != nil, createEscTap() { log?.info("esc_tap_created_late", [:]) }      // el permiso llegó después
    }

    public func recentObserved() -> [Observed] { lock.lock(); defer { lock.unlock() }; return observedRing }

    private func note(_ kind: String, _ code: Int, _ flags: UInt64, _ raw: UInt64, _ tNs: UInt64) {
        lock.lock(); defer { lock.unlock() }
        observedRing.append(Observed(kind: kind, keyCode: code, flags: flags, timestampNs: tNs, rawTimestamp: raw,
                                     domain: EventClock.detect(raw: raw)?.rawValue ?? "?", seenNs: SyntheticInput.nowNs()))
        if observedRing.count > 256 { observedRing.removeFirst(observedRing.count - 256) }
    }

    private func mainCallback(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { ensureEnabled(); return }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flagsRaw = event.flags.rawValue
        if isSuspended { return }
        let raw = event.timestamp
        let t = EventClock.uptimeSeconds(fromRaw: raw)             // a la base de systemUptime, sea cual sea su reloj
        let ts = UInt64(max(0, t) * 1e9)
        switch type {
        case .flagsChanged:
            note("flags", code, flagsRaw, raw, ts)
            var withFn = flagsRaw
            if event.flags.contains(.maskSecondaryFn) { withFn |= HotkeyDecoder.maskSecondaryFn }
            if let ev = decoder.flagsChanged(keyCode: code, rawFlags: withFn, at: t) { queue.async { [sink] in sink(ev) } }
        case .keyDown:
            note("keyDown", code, flagsRaw, raw, ts)
            let auto = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if let ev = decoder.keyDown(keyCode: code, autorepeat: auto, at: t, rawFlags: flagsRaw) { queue.async { [sink] in sink(ev) } }
        case .keyUp:
            if let ev = decoder.keyUp(keyCode: code, at: t) { queue.async { [sink] in sink(ev) } }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            note("click", 0, flagsRaw, raw, ts)
            if let ev = decoder.mouseDown(at: t) { queue.async { [sink] in sink(ev) } }
        default: break
        }
    }

    private func escCallback(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Solo se reactiva si hay captura: el aviso también puede llegar por habernos deshabilitado nosotros.
            if let e = escTap, escWanted { CGEvent.tapEnable(tap: e, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard event.getIntegerValueField(.keyboardEventKeycode) == 53 else { return Unmanaged.passUnretained(event) }
        if type == .keyDown {
            let t = EventClock.uptimeSeconds(fromRaw: event.timestamp)
            lock.lock(); escConsumed += 1; lock.unlock()
            note("esc", 53, event.flags.rawValue, event.timestamp, UInt64(max(0, t) * 1e9))
            queue.async { [sink] in sink(.escDown(at: t)) }
        }
        return nil                                                            // consumido: la app activa no lo recibe
    }
}
