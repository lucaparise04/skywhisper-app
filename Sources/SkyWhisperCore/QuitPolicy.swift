import Foundation

/// Cuándo SkyWhisper pide confirmación antes de salir.
///
/// Causa medida el 15-dic-2026 (20:04:55): la app, ya con icono en el Dock, recibió un «Quit» de la propia opción «Salir» del menú del
/// Dock (DockHelper: «perform action for menu item») y se cerró sin preguntar; con ella cerrada no se puede dictar. Una salida pedida
/// por una persona (Dock, ⌘Q, menú de la barra) pide confirmación; no la piden el apagado, el reinicio o el cierre de sesión del
/// sistema (no se puede bloquear), ni el canal de pruebas, que cierra la app a propósito.
public enum QuitPolicy {
    public enum Origin: Equatable, Sendable {
        case user               // Dock, ⌘Q o menú de la barra: una persona
        case system             // apagar, reiniciar o cerrar sesión (el Apple Event trae un motivo)
        case controlChannel     // el canal de pruebas (`quit`): lo usa la guardia para cerrar la app del usuario sin matarla
        case confirmed          // ya se confirmó en esta salida (la segunda llamada a `terminate`)
    }
    public enum Decision: Equatable, Sendable { case quit, askFirst }

    public static func decide(_ origin: Origin) -> Decision { origin == .user ? .askFirst : .quit }

    /// El Apple Event de salida del sistema trae el atributo `why?` (kAEQuitReason); el de «Salir» del Dock no.
    public static func origin(quitReasonPresent: Bool, controlChannel: Bool) -> Origin {
        if controlChannel { return .controlChannel }
        return quitReasonPresent ? .system : .user
    }
}
