import Foundation

public extension HotkeySetting {
    /// Nombre que ve el usuario: «⌘ derecho», «fn», «F5»… Una combinación que no se reconoce: «tu tecla».
    var displayName: String {
        if isFunctionKey { return HotkeyKeys.functionKeys[keyCode]! }
        if let m = HotkeyKeys.modifiers[keyCode], m.mask == deviceMask { return m.name }
        return L("hotkey.yours")
    }
    static let rightCommand = HotkeySetting(keyCode: 54, deviceMask: 0x10)
    static let rightOption = HotkeySetting(keyCode: 61, deviceMask: 0x40)
}
