import AppKit
import AVFoundation
import SwiftUI
import SkyWhisperCore
import SkyWhisperInstall
import SkyWhisperPlatform

/// Los permisos reales (`Permissions.status/openPanel`) con la forma que entiende la bienvenida.
final class AppPermissionProvider: PermissionProviding {
    private func kind(_ p: WelcomePermission) -> PermissionKind {
        switch p { case .microphone: return .microphone; case .accessibility: return .accessibility; case .inputMonitoring: return .inputMonitoring }
    }
    func state(_ p: WelcomePermission) -> WelcomePermissionState {
        switch Permissions.status(kind(p)) { case .granted: return .granted; case .denied: return .denied; case .notDetermined: return .notDetermined }
    }
    func openPanel(_ p: WelcomePermission) { Permissions.openPanel(kind(p)) }
    func requestMicrophone() { AVCaptureDevice.requestAccess(for: .audio) { _ in } }
}

/// La ventana de la bienvenida (no la principal). Se abre sola si falta el modelo de voz o desde «Primeros pasos…».
@MainActor
final class WelcomeWindowController: NSObject, NSWindowDelegate {
    let model: WelcomeModel
    let env: WelcomeEnvironment
    private let window: NSWindow
    private var permissionTimer: Timer?

    init(model: WelcomeModel, env: WelcomeEnvironment) {
        self.model = model; self.env = env
        let host = NSHostingView(rootView: WelcomeView(model: model, env: env))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: WelcomeView.size), styleMask: [.titled, .closable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = WelcomeStrings.windowTitle
        window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden
        window.contentView = host; window.isReleasedWhenClosed = false
        window.setContentSize(WelcomeView.size); window.center()
        super.init()
        window.delegate = self
        env.onFinish = { [weak self] in self?.close(); env.afterFinish() }
    }

    var isVisible: Bool { window.isVisible }

    func show() {
        model.refreshPermissions(); model.evaluateSystem()
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.refreshPermissions() }       // el estado de cada permiso, en vivo cada segundo
        }
    }
    func close() { permissionTimer?.invalidate(); permissionTimer = nil; window.orderOut(nil) }
    func windowWillClose(_ notification: Notification) { permissionTimer?.invalidate(); permissionTimer = nil }
}
