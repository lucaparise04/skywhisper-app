import AppKit
import CoreGraphics

/// Eventos sintéticos: ⌘V del pegado y la tecla de prueba del canal de pruebas. Cada publicación deja una marca de tiempo
/// (`sintetico.ts`) para que la guardia de ausencia no confunda la entrada de la propia prueba con el usuario.
public enum SyntheticInput {
    /// Carpeta donde se anota la marca (la de datos de desarrollo); `nil` = no se anota.
    nonisolated(unsafe) public static var markDirectory: URL?

    /// Añade una línea con la hora (época, s) al historial de marcas. La sonda de inactividad (15-dic) mostró que no todo evento
    /// sintético reinicia `HIDIdleTime` (un ⌥ derecho sí, una F13 no, ⌘V sí), así que la guardia busca CUALQUIER marca reciente
    /// que explique cada reinicio, no solo la última.
    public static func mark() {
        guard let dir = markDirectory else { return }
        let url = dir.appendingPathComponent("sintetico.ts")
        let line = String(format: "%.3f\n", Date().timeIntervalSince1970)
        if let h = try? FileHandle(forWritingTo: url) { defer { try? h.close() }; h.seekToEndOfFile(); h.write(Data(line.utf8)) }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }

    /// Recorta el historial a las últimas `keep` marcas (al arrancar la app de pruebas). NUNCA lo vacía: la guardia de ausencia
    /// busca una marca que explique la última entrada, y esa entrada puede ser de la prueba anterior de la misma ventana, de hace
    /// 2-4 s (17:19, 15-dic: vaciarlo al abrir la app hizo que la guardia tomara nuestra propia entrada por el usuario y cortara `gestos`).
    public static func trimMarks(keep: Int = 200) {
        guard let dir = markDirectory else { return }
        let url = dir.appendingPathComponent("sintetico.ts")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        guard lines.count > keep else { return }
        try? (lines.suffix(keep).joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// Nanosegundos desde el arranque (la misma base que `CGEvent.timestamp` y que `mach_absolute_time`).
    public static func nowNs() -> UInt64 { MachTime.nowNs() }

    @discardableResult
    public static func postCommandV() -> Bool {
        guard CGPreflightPostEventAccess() else { return false }
        mark()
        let src = CGEventSource(stateID: .combinedSessionState)
        guard let d = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true),
              let u = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false) else { return false }
        d.flags = .maskCommand; u.flags = .maskCommand
        d.post(tap: .cgAnnotatedSessionEventTap); u.post(tap: .cgAnnotatedSessionEventTap)
        return true
    }

    /// Cambio de modificador (`flagsChanged`) con marca de tiempo explícita. `rawFlags` = máscara de dispositivo + agregada.
    @discardableResult
    public static func postModifier(keyCode: UInt16, down: Bool, rawFlags: UInt64, timestampNs: UInt64? = nil,
                                    tap: CGEventTapLocation = .cghidEventTap) -> Bool {
        guard CGPreflightPostEventAccess() else { return false }
        mark()
        let src = CGEventSource(stateID: .hidSystemState)
        guard let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(keyCode), keyDown: down) else { return false }
        e.type = .flagsChanged
        e.flags = CGEventFlags(rawValue: down ? rawFlags : 0)
        // La marca de tiempo la pone el sistema al publicar (la explícita se descartó: ver EventClock).
        e.post(tap: tap)
        return true
    }

    /// Cómo se publica una tecla: `hid` (origen HID, tap HID: lo que se usó hasta el 15-dic), `session` (origen combinado, tap de sesión)
    /// o `annotated` (origen combinado, tap anotado: como el ⌘V del pegado). Variantes para diagnosticar por qué una Esc sintética no llegaba.
    public enum KeyRoute: String { case hid, session, annotated }

    @discardableResult
    public static func postKey(keyCode: UInt16, flags: CGEventFlags = [], timestampNs: UInt64? = nil, route: KeyRoute = .hid) -> Bool {
        guard CGPreflightPostEventAccess() else { return false }
        mark()
        let state: CGEventSourceStateID = route == .hid ? .hidSystemState : .combinedSessionState
        let src = CGEventSource(stateID: state)
        guard let d = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(keyCode), keyDown: true),
              let u = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(keyCode), keyDown: false) else { return false }
        d.flags = flags; u.flags = flags
        let tap: CGEventTapLocation = route == .hid ? .cghidEventTap : (route == .session ? .cgSessionEventTap : .cgAnnotatedSessionEventTap)
        d.post(tap: tap); usleep(8_000); u.post(tap: tap)
        return true
    }
}
