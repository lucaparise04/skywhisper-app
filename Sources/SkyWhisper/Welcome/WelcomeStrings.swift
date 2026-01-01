import Foundation
import SkyWhisperCore
import SkyWhisperInstall

/// Todos los textos de la bienvenida, en un solo sitio, ahora con sus claves de la tabla `Welcome` en español, italiano e inglés.
/// Cada texto es una propiedad calculada: sale en el idioma de ese momento (las pruebas y las capturas lo cambian). Sin nombres internos ni de personas.
enum WelcomeStrings {
    static var windowTitle: String { L("welcome.windowTitle") }
    static func stepCounter(_ n: Int, of total: Int) -> String { L("welcome.step", n, total) }

    // Botones comunes
    static var back: String { L("welcome.back") }
    static var `continue`: String { L("welcome.continue") }
    static var close: String { L("welcome.close") }
    static var download: String { L("welcome.download") }
    static var pause: String { L("welcome.pause") }
    static var resume: String { L("welcome.resume") }
    static var retry: String { L("welcome.retry") }
    static var removeDownloaded: String { L("welcome.removeDownloaded") }

    // 1 · Bienvenida y comprobaciones
    static var welcomeTitle: String { L("welcome.welcomeTitle") }
    static var welcomeLead: String { L("welcome.welcomeLead") }
    static var checkAppleSilicon: String { L("welcome.checkAppleSilicon") }
    static var checkSystem: String { L("welcome.checkSystem") }
    static var checkDisk: String { L("welcome.checkDisk") }
    static func memoryLine(tier: MemoryTier) -> String { tier == .ligero ? L("welcome.memoryLight") : L("welcome.memoryFull") }
    static func problem(_ p: WelcomeProblem) -> String {
        switch p {
        case .notAppleSilicon: return L("welcome.problem.appleSilicon")
        case .oldSystem(let v): return L("welcome.problem.oldSystem", String(v))
        case .notEnoughDisk(let m): return L("welcome.problem.disk", gb(m))
        }
    }
    static var checkAgain: String { L("welcome.checkAgain") }

    // 2 · Descargar los modelos
    static var downloadTitle: String { L("welcome.downloadTitle") }
    static func consent(voice: Int64, cleanup: Int64?) -> String {
        if let cleanup { return L("welcome.consentBoth", gb(voice), gb(cleanup)) }
        return L("welcome.consentVoice", gb(voice))
    }
    static var optionalCleanupTitle: String { L("welcome.optionalCleanupTitle") }
    static var optionalCleanupNote: String { L("welcome.optionalCleanupNote") }
    static var voiceLabel: String { L("welcome.voiceLabel") }
    static var cleanupLabel: String { L("welcome.cleanupLabel") }
    static var pending: String { L("welcome.pending") }
    static var paused: String { L("welcome.paused") }
    static var waitingNetwork: String { L("welcome.waitingNetwork") }
    static var done: String { L("welcome.done") }
    static var downloadingNote: String { L("welcome.downloadingNote") }
    static func failure(_ f: InstallFailure) -> String {
        switch f {
        case .notEnoughDisk(let m): return L("welcome.failure.disk", gb(m))
        case .diskFull(let m): return L("welcome.failure.diskFull", gb(m))
        case .damagedFile: return L("welcome.failure.damaged")
        case .serverRefused(let c): return L("welcome.failure.server", c)
        case .network: return L("welcome.failure.network")
        case .other: return L("welcome.failure.other")
        }
    }
    static func progress(done: Int64, total: Int64, bytesPerSecond: Double) -> String {
        var s = L("welcome.progress", gb(done), gb(total))
        if bytesPerSecond > 1_000 {
            s += " · \(L10n.decimal(bytesPerSecond / 1_000_000)) MB/s"
            let left = Double(total - done) / bytesPerSecond
            s += " · " + eta(seconds: left)
        }
        return s
    }
    static func eta(seconds: Double) -> String {
        if seconds < 90 { return L("welcome.etaSeconds", max(1, Int(seconds.rounded()))) }
        let m = Int((seconds / 60).rounded(.up))
        if m < 90 { return L("welcome.etaMinutes", m) }
        return L("welcome.etaHours", Int((Double(m) / 60).rounded()))
    }

    // 3 · Permisos
    static var permissionsTitle: String { L("welcome.permissionsTitle") }
    static var permissionsLead: String { L("welcome.permissionsLead") }
    static func permissionTitle(_ p: WelcomePermission) -> String {
        switch p {
        case .microphone: return L("platform.permission.microphone")
        case .accessibility: return L("platform.permission.accessibility")
        case .inputMonitoring: return L("platform.permission.inputMonitoring")
        }
    }
    static func permissionWhy(_ p: WelcomePermission) -> String {
        switch p {
        case .microphone: return L("welcome.why.microphone")
        case .accessibility: return L("welcome.why.accessibility")
        case .inputMonitoring: return L("welcome.why.inputMonitoring")
        }
    }
    static func permissionButton(_ p: WelcomePermission, state: WelcomePermissionState) -> String {
        if p == .microphone && state == .notDetermined { return L("welcome.allow") }
        return L("welcome.openPanel")
    }
    static func permissionState(_ s: WelcomePermissionState) -> String {
        switch s { case .granted: return L("welcome.state.granted"); case .denied: return L("welcome.state.denied"); case .notDetermined: return L("welcome.state.notDetermined") }
    }
    static var reopenNote: String { L("welcome.reopenNote") }
    static var reopenButton: String { L("welcome.reopenButton") }

    // 4 · Tu tecla
    static var keyTitle: String { L("welcome.keyTitle") }
    static var keyLead: String { L("welcome.keyLead") }
    static var keyChange: String { L("common.change") }
    static func keyCurrent(_ name: String) -> String { L("welcome.keyCurrent", name) }
    static var keyListening: String { L("welcome.keyListening") }

    // 5 · Prueba un dictado
    static var tryTitle: String { L("welcome.tryTitle") }
    static func tryLead(key: String) -> String { L("welcome.tryLead", key) }
    static var tryWaitingForVoice: String { L("welcome.tryWaitingForVoice") }
    static var tryCleanupLater: String { L("welcome.tryCleanupLater") }
    static var tryPlaceholder: String { L("welcome.tryPlaceholder") }

    // 6 · Listo
    static var readyTitle: String { L("welcome.readyTitle") }
    static func readyLead(key: String) -> String { L("welcome.readyLead", key) }
    static var notReadyTitle: String { L("welcome.notReadyTitle") }
    static func notReadyLead(missing: [String]) -> String { L("welcome.notReadyLead", missing.joined(separator: ", ")) }
    static var missingVoice: String { L("welcome.missingVoice") }
    static var launchAtLogin: String { L("welcome.launchAtLogin") }
    static var finish: String { L("welcome.finish") }

    // Cinta de Inicio
    static func ribbon(percent: Int) -> String { L("welcome.ribbon", percent) }

    // Movida a Aplicaciones
    static var translocatedTitle: String { L("welcome.translocatedTitle") }
    static var translocatedBody: String { L("welcome.translocatedBody") }

    /// «1,6 GB» / «1.6 GB»: el separador decimal del idioma (el de `DiskGuard` es siempre el español).
    static func gb(_ bytes: Int64) -> String { "\(L10n.decimal(Double(bytes) / 1_000_000_000)) GB" }
}
