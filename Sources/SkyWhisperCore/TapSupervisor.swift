import Foundation

/// El tap de teclas solo se intentaba al arrancar; si el usuario concedía el permiso después, no funcionaba hasta reabrir la app.
/// Un temporizador llama a `poll()` cada pocos segundos: mientras la tecla no escuche, vuelve a intentarlo; y avisa de cada cambio
/// (tecla escuchando o no, Esc disponible o no). Sin AppKit: la prueba le pone cierres falsos.
public final class TapSupervisor {
    public struct Status: Equatable, Sendable { public var running: Bool; public var esc: Bool }

    private let start: () -> Bool
    private let escAvailable: () -> Bool
    private let onChange: (Status) -> Void
    private var last: Status?

    public init(start: @escaping () -> Bool, escAvailable: @escaping () -> Bool, onChange: @escaping (Status) -> Void) {
        self.start = start; self.escAvailable = escAvailable; self.onChange = onChange
    }

    public var status: Status? { last }

    /// Un intento (el primero lo hace la app al arrancar; el temporizador sigue después).
    public func poll() {
        let running = start()
        let now = Status(running: running, esc: running && escAvailable())
        guard now != last else { return }
        last = now
        onChange(now)
    }
}
