import AppKit
import ApplicationServices
import Carbon
import SkyWhisperCore

/// Lee el campo con el foco de la app de delante por Accesibilidad. Solo lectura del valor de un campo de texto:
///  - nunca registra teclas ni mira otra cosa que el campo con el foco;
///  - un campo de contraseña (`AXSecureTextField`) se reconoce por su subrol **sin leer su valor**;
///  - **no** activa `AXManualAccessibility` ni `AXEnhancedUserInterface`: forzarlos cambia cómo se porta VS Code y otras apps de Electron, y
///    si la app no deja leer su campo (el valor no llega), el observador se rinde en silencio.
/// Cada consulta lleva un plazo corto: una app colgada no cuelga SkyWhisper.
public final class AXFieldAccess: FieldAccess, @unchecked Sendable {
    public init() {}

    public func frontPid() -> Int32? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    public func secureInputEnabled() -> Bool { IsSecureEventInputEnabled() }

    public func focusedField() -> FieldHandle? {
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.25)
        return AXField(element: element)
    }
}

final class AXField: FieldHandle {
    private let element: AXUIElement
    let isSecure: Bool
    private let readable: Bool

    private static let textRoles: Set<String> = [kAXTextFieldRole as String, kAXTextAreaRole as String, kAXComboBoxRole as String]

    init(element: AXUIElement) {
        self.element = element
        func attr(_ name: String) -> String? {
            var v: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &v) == .success else { return nil }
            return v as? String
        }
        let subrole = attr(kAXSubroleAttribute as String)
        // Lo seguro se decide por el subrol y por el rol; ante la duda sobre un campo raro, se trata como seguro y no se lee.
        isSecure = subrole == "AXSecureTextField" || (attr(kAXRoleAttribute as String) ?? "").localizedCaseInsensitiveContains("secure")
        readable = AXField.textRoles.contains(attr(kAXRoleAttribute as String) ?? "")
    }

    func readValue() -> String? {
        guard !isSecure, readable else { return nil }
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &v) == .success else { return nil }
        return v as? String
    }
}
