import Foundation
import SkyWhisperCore

/// Traduce eventos crudos del teclado (código de tecla + banderas con los bits de dispositivo) a `KeyEvent`, sin tocar CoreGraphics:
/// así la regla «qué tecla cuenta» (el ⌘ derecho no cuenta mientras otra app de dictado lo use) se prueba con `swift test`.
public struct HotkeyDecoder {
    /// Cambiar la tecla vale al momento: la anterior deja de contar y no queda ninguna pulsación a medias.
    public var hotkey: HotkeySetting { didSet { if hotkey != oldValue { isDown = false } } }
    public private(set) var isDown = false

    /// Bits de dispositivo de los demás modificadores (IOLLEvent.h): ⌃ izq `0x1`, ⇧ izq `0x2`, ⇧ der `0x4`, ⌘ izq `0x8`,
    /// ⌘ der `0x10`, ⌥ izq `0x20`, ⌥ der `0x40`, ⌃ der `0x2000`.
    public static let allDeviceBits: UInt64 = 0x1 | 0x2 | 0x4 | 0x8 | 0x10 | 0x20 | 0x40 | 0x2000
    public static let maskSecondaryFn: UInt64 = 0x800000

    public init(hotkey: HotkeySetting) { self.hotkey = hotkey }

    /// `flagsChanged`: cambio de un modificador. `at` = marca de tiempo del evento (segundos).
    public mutating func flagsChanged(keyCode: Int, rawFlags: UInt64, at t: TimeInterval) -> KeyEvent? {
        if keyCode == hotkey.keyCode {
            let mask = UInt64(clamping: hotkey.deviceMask)          // un valor negativo (ajuste a mano) nunca tumba la app: no coincide con nada
            let down = rawFlags & mask != 0
            if down && !isDown {
                isDown = true
                let others = (rawFlags & Self.allDeviceBits & ~mask) != 0 || rawFlags & Self.maskSecondaryFn & ~mask != 0
                return .modifierDown(at: t, othersHeld: others)
            }
            if !down && isDown { isDown = false; return .modifierUp(at: t) }
            return nil
        }
        return isDown ? .otherKeyDown(at: t) : nil          // otro modificador durante la pulsación
    }

    /// Clic del ratón con la tecla pulsada (⌥+clic duplica en Finder): se descarta como cualquier otra tecla. Idea tomada de la regla de
    /// cancelación por clic de `HotKeyProcessor` de Hex (MIT); aquí solo cuenta mientras la tecla está abajo.
    public func mouseDown(at t: TimeInterval) -> KeyEvent? { isDown ? .otherKeyDown(at: t) : nil }

    /// `keyDown`: cualquier tecla que no sea modificador. Esc lo recoge el tap activo (devuelve `nil` aquí).
    /// Si la tecla de dictar es una tecla de función (4.7), su `keyDown` es la bajada de la tecla; `rawFlags` dice si había un modificador pulsado.
    public mutating func keyDown(keyCode: Int, autorepeat: Bool, at t: TimeInterval, rawFlags: UInt64 = 0) -> KeyEvent? {
        if hotkey.isFunctionKey, keyCode == hotkey.keyCode {
            if autorepeat || isDown { return nil }
            isDown = true
            return .modifierDown(at: t, othersHeld: rawFlags & Self.allDeviceBits != 0)
        }
        if keyCode == 53 || autorepeat { return nil }
        return .otherKeyDown(at: t)
    }

    /// `keyUp`: solo importa si es la tecla de función de dictar.
    public mutating func keyUp(keyCode: Int, at t: TimeInterval) -> KeyEvent? {
        guard hotkey.isFunctionKey, keyCode == hotkey.keyCode, isDown else { return nil }
        isDown = false
        return .modifierUp(at: t)
    }
}
