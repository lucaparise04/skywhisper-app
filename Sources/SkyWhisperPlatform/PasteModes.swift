import AppKit
import CoreGraphics
import SkyWhisperCore

/// F3b (5.5): el pegado según el modo de la app de delante. `standard` es el ⌘V de siempre (`SyntheticInput.postCommandV`, sin tocar).
public extension SyntheticInput {
    /// Las teclas de cada modo: la V (código 9) con sus modificadores.
    static func flags(for mode: PasteMode) -> CGEventFlags {
        switch mode {
        case .standard: return .maskCommand
        case .matchStyle: return [.maskCommand, .maskAlternate, .maskShift]
        }
    }

    @discardableResult
    static func postPaste(mode: PasteMode) -> Bool {
        if mode == .standard { return postCommandV() }
        guard CGPreflightPostEventAccess() else { return false }
        mark()
        let src = CGEventSource(stateID: .combinedSessionState)
        guard let d = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true),
              let u = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false) else { return false }
        d.flags = flags(for: mode); u.flags = flags(for: mode)
        d.post(tap: .cgAnnotatedSessionEventTap); u.post(tap: .cgAnnotatedSessionEventTap)
        return true
    }
}
