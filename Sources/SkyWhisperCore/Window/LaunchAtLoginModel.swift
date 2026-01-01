import Foundation
import Combine

/// Estado del arranque al encender, tal como lo cuenta `SMAppService` (4.8).
public enum LoginItemStatus: Equatable, Sendable { case notRegistered, enabled, requiresApproval, notFound }

/// Costura con `SMAppService.mainApp`: la real vive en la app; las pruebas y las capturas usan una falsa (nunca se registra nada de verdad).
public protocol LoginItemService: AnyObject {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
    func openSystemSettings()
}

/// Un servicio que no hace nada: arranque apagado de fábrica y sin efecto (vistas previas y capturas).
public final class InertLoginItem: LoginItemService {
    public var status: LoginItemStatus
    public init(status: LoginItemStatus = .notRegistered) { self.status = status }
    public func register() throws { status = .enabled }
    public func unregister() throws { status = .notRegistered }
    public func openSystemSettings() {}
}

/// «Abrir al encender la Mac»: apagado de fábrica. Si macOS lo deja a la espera de aprobación, lo dice y lleva al panel.
public final class LaunchAtLoginModel: ObservableObject {
    @Published public private(set) var status: LoginItemStatus
    @Published public private(set) var errorText: String?
    private let service: LoginItemService

    public init(service: LoginItemService) { self.service = service; status = service.status }

    public func refresh() { status = service.status }

    /// El interruptor se ve encendido si está registrado, aunque macOS aún pida aprobarlo.
    public var isOn: Bool { status == .enabled || status == .requiresApproval }
    public var needsApproval: Bool { status == .requiresApproval }

    public static var approvalText: String { L("settings.login.approval") }

    public func setOn(_ on: Bool) {
        errorText = nil
        do { if on { try service.register() } else if status != .notRegistered { try service.unregister() } }
        catch { errorText = on ? L("settings.login.activateFailed") : L("settings.login.deactivateFailed") }
        status = service.status
    }

    public func openSystemSettings() { service.openSystemSettings() }
}
