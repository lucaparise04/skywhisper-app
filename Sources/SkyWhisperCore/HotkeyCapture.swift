import Foundation

/// Las teclas que valen para dictar (4.7): una modificadora de un lado (⌘, ⌥, ⌃, ⇧, fn) o una tecla de función. Todo lo demás se rechaza con motivo.
public enum HotkeyKeys {
    public struct Modifier: Sendable {
        public enum Side: Sendable { case left, right }
        public var symbol: String; public var side: Side?; public var mask: Int
        /// «⌘ derecho» / «⌘ destro» / «⌘ right»: el símbolo no se traduce, solo la palabra (T6).
        public var name: String { side.map { "\(symbol) \(L($0 == .right ? "hotkey.side.right" : "hotkey.side.left"))" } ?? symbol }
    }
    /// Código de tecla → nombre y bit de dispositivo (IOLLEvent.h). fn usa el bit `NSEvent.ModifierFlags.function`.
    public static let modifiers: [Int: Modifier] = [
        54: .init(symbol: "⌘", side: .right, mask: 0x10), 55: .init(symbol: "⌘", side: .left, mask: 0x8),
        61: .init(symbol: "⌥", side: .right, mask: 0x40), 58: .init(symbol: "⌥", side: .left, mask: 0x20),
        62: .init(symbol: "⌃", side: .right, mask: 0x2000), 59: .init(symbol: "⌃", side: .left, mask: 0x1),
        60: .init(symbol: "⇧", side: .right, mask: 0x4), 56: .init(symbol: "⇧", side: .left, mask: 0x2),
        63: .init(symbol: "fn", side: nil, mask: 0x800000),
    ]
    /// F1…F20 (códigos de tecla del teclado de Apple).
    public static let functionKeys: [Int: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]
    public static let capsLock = 57
    public static let escape = 53
}

public extension HotkeySetting {
    /// Una tecla de función se reconoce porque no lleva bit de dispositivo (llega como `keyDown`/`keyUp`, no como cambio de modificador).
    var isFunctionKey: Bool { deviceMask == 0 && HotkeyKeys.functionKeys[keyCode] != nil }
    /// Una tecla que este código sabe decodificar (la que sale de «Cambiar…» o de las dos de siempre).
    var isSupported: Bool { isFunctionKey || HotkeyKeys.modifiers[keyCode]?.mask == deviceMask }
}

/// Lo que pasa cuando, con «Cambiar…» escuchando, llega una tecla.
public enum HotkeyCaptureResult: Equatable, Sendable {
    case accepted(HotkeySetting)
    case rejected(String)       // el motivo, en castellano
    case cancelled              // Esc
    case ignored                // soltar un modificador, repeticiones…
}

public enum HotkeyCapture {
    public static var rejectionLetter: String { L("hotkey.reject.letter") }
    public static var rejectionCapsLock: String { L("hotkey.reject.capsLock") }

    /// Un cambio de modificador. `rawFlags` trae los bits de dispositivo (los de `NSEvent.modifierFlags.rawValue`).
    public static func flagsChanged(keyCode: Int, rawFlags: UInt64) -> HotkeyCaptureResult {
        if keyCode == HotkeyKeys.capsLock { return .rejected(rejectionCapsLock) }
        guard let m = HotkeyKeys.modifiers[keyCode] else { return .ignored }
        guard rawFlags & UInt64(m.mask) != 0 else { return .ignored }              // se soltó: no cuenta
        return .accepted(HotkeySetting(keyCode: keyCode, deviceMask: m.mask))
    }

    public static func keyDown(keyCode: Int, autorepeat: Bool) -> HotkeyCaptureResult {
        if autorepeat { return .ignored }
        if keyCode == HotkeyKeys.escape { return .cancelled }
        if HotkeyKeys.functionKeys[keyCode] != nil { return .accepted(HotkeySetting(keyCode: keyCode, deviceMask: 0)) }
        return .rejected(rejectionLetter)
    }

    /// Avisos de la tecla elegida (no la rechazan): choques con otras apps de dictado y con el sistema, y qué esperar.
    public static func advice(for key: HotkeySetting) -> [String] {
        var out: [String] = []
        switch key.keyCode {
        case 54 where key.deviceMask == 0x10:
            out.append(L("hotkey.advice.otherApp"))
        case 63 where key.deviceMask == 0x800000:
            out.append(L("hotkey.advice.fn"))
        case 55, 56, 58, 59:
            if HotkeyKeys.modifiers[key.keyCode]?.mask == key.deviceMask {
                out.append(L("hotkey.advice.sideModifier"))
            }
        default: break
        }
        if key.isFunctionKey {
            let n = Int(HotkeyKeys.functionKeys[key.keyCode]!.dropFirst()) ?? 0
            if n <= 12 { out.append(L("hotkey.advice.functionKey", HotkeyKeys.functionKeys[key.keyCode]!)) }
            out.append(L("hotkey.advice.reaches"))
        }
        return out
    }
}
