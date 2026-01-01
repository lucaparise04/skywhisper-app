import AppKit
import Carbon
import SkyWhisperCore

/// Un atajo de teclado global (5.4) con la API de teclas rápidas del sistema: no pide permisos, la combinación no llega a la app de delante y
/// no toca el tap de la tecla de dictar (el gesto de toque, doble toque y Esc sigue igual).
public final class GlobalShortcut {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let onPress: () -> Void
    private static let signature: OSType = 0x53575053       // «SWPS»

    public init(onPress: @escaping () -> Void) { self.onPress = onPress }
    deinit { unregister() }

    public var isRegistered: Bool { ref != nil }

    /// Los modificadores en el formato del sistema.
    static func carbonModifiers(_ m: ShortcutKey.Mods) -> UInt32 {
        var c: UInt32 = 0
        if m.contains(.command) { c |= UInt32(cmdKey) }
        if m.contains(.shift) { c |= UInt32(shiftKey) }
        if m.contains(.option) { c |= UInt32(optionKey) }
        if m.contains(.control) { c |= UInt32(controlKey) }
        return c
    }

    /// Registra la combinación (quita la anterior). `false` si el sistema no la deja (otra app la tiene).
    @discardableResult
    public func register(_ key: ShortcutKey) -> Bool {
        unregister()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, ref in
            Unmanaged<GlobalShortcut>.fromOpaque(ref!).takeUnretainedValue().onPress()
            return noErr
        }, 1, &spec, me, &handler)
        guard status == noErr else { handler = nil; return false }
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        guard RegisterEventHotKey(UInt32(key.keyCode), Self.carbonModifiers(key.mods), id, GetApplicationEventTarget(), 0, &ref) == noErr else {
            unregister(); return false
        }
        return true
    }

    public func unregister() {
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
        if let h = handler { RemoveEventHandler(h); handler = nil }
    }
}

public enum HeldModifiers {
    /// Espera a que se suelten ⌃ ⌥ ⇧ ⌘ (hasta `timeout`): el ⌘V del pegado no debe mezclarse con las teclas del atajo que aún siguen abajo.
    public static func waitUntilReleased(timeout: TimeInterval = 1.5, poll: TimeInterval = 0.02) {
        let mask: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
        let end = Date().addingTimeInterval(timeout)
        while Date() < end, !CGEventSource.flagsState(.combinedSessionState).intersection(mask).isEmpty { Thread.sleep(forTimeInterval: poll) }
    }
}

/// Las teclas que Ajustes escucha al elegir la combinación, en el formato del núcleo.
public enum ShortcutFlags {
    public static func mods(_ f: NSEvent.ModifierFlags) -> ShortcutKey.Mods {
        var m: ShortcutKey.Mods = []
        if f.contains(.control) { m.insert(.control) }
        if f.contains(.option) { m.insert(.option) }
        if f.contains(.shift) { m.insert(.shift) }
        if f.contains(.command) { m.insert(.command) }
        return m
    }
}
