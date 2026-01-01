import AppKit
import AVFoundation
import ServiceManagement
import SkyWhisperCore

/// Arranque al encender la Mac con `SMAppService` (4.8). Solo se llama a `register()` cuando el usuario enciende el interruptor.
final class SystemLoginItem: LoginItemService {
    private var service: SMAppService { SMAppService.mainApp }
    var status: LoginItemStatus {
        switch service.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .notFound
        default: return .notRegistered
        }
    }
    func register() throws { try service.register() }
    func unregister() throws { try service.unregister() }
    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// Reproduce los cuatro sonidos generados por código (5.6), desde memoria. Cada uno es un `AVAudioPlayer` ya preparado.
final class SoundPlayer: SoundPlaying {
    private var players: [SoundCue: AVAudioPlayer] = [:]
    private let lock = NSLock()

    init() {
        for cue in SoundCue.allCases {
            if let p = try? AVAudioPlayer(data: SoundSynth.wavData(cue)) { p.volume = 1; p.prepareToPlay(); players[cue] = p }
        }
    }

    func play(_ cue: SoundCue) {
        lock.lock(); let p = players[cue]; lock.unlock()
        guard let p else { return }
        p.currentTime = 0; p.play()
    }
}
