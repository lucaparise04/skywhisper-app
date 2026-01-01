import AppKit
import AVFoundation
import CoreGraphics
import ApplicationServices
import SkyWhisperCore

/// Los tres permisos que SkyWhisper distingue. Se comprueban desde la app lanzada por el sistema, nunca desde la terminal
/// (el hijo de una terminal hereda los de la terminal: los `true` de un script no prueban nada).
public enum PermissionKind: String, CaseIterable, Sendable {
    case accessibility          // enviar ⌘V sintético
    case inputMonitoring        // escuchar la tecla de prueba
    case microphone

    public var panelURL: URL {
        switch self {
        case .accessibility: return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .inputMonitoring: return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
        case .microphone: return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
        }
    }
    public var title: String {
        switch self {
        case .accessibility: return L("platform.permission.accessibility")
        case .inputMonitoring: return L("platform.permission.inputMonitoring")
        case .microphone: return L("platform.permission.microphone")
        }
    }
}

public enum PermissionStatus: String, Sendable { case granted, denied, notDetermined }

public enum Permissions {
    public static func status(_ kind: PermissionKind) -> PermissionStatus {
        switch kind {
        case .accessibility: return AXIsProcessTrusted() && CGPreflightPostEventAccess() ? .granted : .denied
        case .inputMonitoring: return CGPreflightListenEventAccess() ? .granted : .denied
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return .granted
            case .notDetermined: return .notDetermined
            default: return .denied
            }
        }
    }

    public static func snapshot() -> [PermissionKind: PermissionStatus] {
        Dictionary(uniqueKeysWithValues: PermissionKind.allCases.map { ($0, status($0)) })
    }

    public static func missing(microphoneRequired: Bool) -> [PermissionKind] {
        PermissionKind.allCases.filter { k in
            if k == .microphone && !microphoneRequired { return false }
            return status(k) != .granted
        }
    }

    public static func openPanel(_ kind: PermissionKind) { NSWorkspace.shared.open(kind.panelURL) }
}
