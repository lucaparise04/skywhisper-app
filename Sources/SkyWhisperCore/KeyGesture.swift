import Foundation

/// Eventos que entiende la máquina de la tecla. Todos llevan la MARCA DE TIEMPO DEL EVENTO (segundos monótonos,
/// la de `CGEvent.timestamp`), no la hora a la que corre el manejador: así la carga de la mini no convierte un toque
/// de 0,25 s en uno de 0,31 s.
public enum KeyEvent: Equatable, Sendable {
    /// Bajada de la tecla de prueba. `othersHeld` = había otro modificador pulsado (⌘, ⌃, ⇧, ⌥ izquierdo, fn).
    case modifierDown(at: TimeInterval, othersHeld: Bool)
    case modifierUp(at: TimeInterval)
    /// Cualquier otra tecla, o un cambio de otro modificador, mientras la tecla está en juego.
    case otherKeyDown(at: TimeInterval)
    case escDown(at: TimeInterval)

    public var time: TimeInterval {
        switch self {
        case .modifierDown(let t, _), .modifierUp(let t), .otherKeyDown(let t), .escDown(let t): return t
        }
    }
}

public enum DiscardReason: String, Equatable, Sendable {
    case tapTooShort = "tap_too_short"
    case otherKey = "other_key"
}

public enum KeyCommand: Equatable, Sendable {
    case startCapture
    case stopAndTranscribe
    case discard(DiscardReason)
    case lock
    case cancel
}

/// Máquina de estados pura de la tecla, sin reloj propio ni AppKit.
/// reposo → recording → (≥ holdMin) transcribe | (< holdMin) tapPending → (2.º toque en la ventana) locked | (vence) descarta.
public final class KeyGesture {
    public enum State: Equatable, Sendable {
        case idle
        case recording(start: TimeInterval)
        case tapPending(start: TimeInterval)
        case locked(since: TimeInterval)
    }

    public private(set) var state: State = .idle
    public var constants: GestureConstants

    public init(constants: GestureConstants = GestureConstants()) { self.constants = constants }

    /// La captura terminó por otro camino (tope de duración): vuelve a reposo sin emitir órdenes.
    public func reset() { state = .idle }

    /// Hay captura de audio en marcha (el tap activo de Esc solo se habilita mientras sea cierto).
    public var isCapturing: Bool { state != .idle }

    /// Instante en que vence la próxima ventana (para armar el temporizador inyectado), o `nil`.
    public var nextDeadline: TimeInterval? {
        if case .tapPending(let s) = state { return s + constants.doubleTapWindow }
        return nil
    }

    /// Hace vencer las ventanas hasta `now`.
    public func advance(to now: TimeInterval) -> [KeyCommand] {
        if case .tapPending(let s) = state, now - s > constants.doubleTapWindow {
            state = .idle
            return [.discard(.tapTooShort)]
        }
        return []
    }

    public func handle(_ event: KeyEvent) -> [KeyCommand] {
        var out = advance(to: event.time)
        switch (state, event) {
        // reposo
        case (.idle, .modifierDown(let t, let othersHeld)):
            if !othersHeld { state = .recording(start: t); out.append(.startCapture) }
        case (.idle, _):
            break
        // recording
        case (.recording(let s), .modifierUp(let t)):
            if t - s >= constants.holdMin { state = .idle; out.append(.stopAndTranscribe) }
            else { state = .tapPending(start: s) }          // la captura sigue: puede llegar el 2.º toque
        case (.recording, .otherKeyDown):
            state = .idle; out.append(.discard(.otherKey))
        case (.recording, .escDown), (.tapPending, .escDown), (.locked, .escDown):
            state = .idle; out.append(.cancel)
        case (.recording, .modifierDown):
            break                                            // repetición del sistema
        // tapPending
        case (.tapPending(let s), .modifierDown(let t, _)):
            if t - s <= constants.doubleTapWindow { state = .locked(since: t); out.append(.lock) }
        case (.tapPending, .otherKeyDown):
            state = .idle; out.append(.discard(.otherKey))
        case (.tapPending, .modifierUp):
            break
        // locked (manos libres)
        case (.locked(let since), .modifierDown(let t, _)):
            state = .idle
            out.append(t - since <= constants.tripleTapWindow ? .cancel : .stopAndTranscribe)
        case (.locked, .modifierUp), (.locked, .otherKeyDown):
            break
        }
        return out
    }
}
