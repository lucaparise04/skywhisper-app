import Foundation
import Combine

/// «Tecla para dictar» con «Cambiar…» (4.7): escucha la siguiente tecla, la valida y la guarda. Vale al momento (la app aplica el cambio al tap).
public final class HotkeyPickerModel: ObservableObject {
    @Published public private(set) var hotkey: HotkeySetting
    @Published public private(set) var isListening = false
    /// Por qué no valió la última tecla (se sigue escuchando).
    @Published public private(set) var rejection: String?
    @Published public private(set) var saveFailed = false
    /// La app lo usa para que, mientras se escucha, la tecla de siempre no empiece un dictado.
    public var onListeningChanged: ((Bool) -> Void)?

    private let settings: SettingsAccess
    public init(settings: SettingsAccess) { self.settings = settings; hotkey = settings.read().hotkey }

    public func reload() { hotkey = settings.read().hotkey }

    public var name: String { hotkey.displayName }
    public var advice: [String] { HotkeyCapture.advice(for: hotkey) }
    /// La de siempre (⌘ derecho; es el valor por defecto al restaurar).
    public static let restoreTarget = HotkeySetting.rightCommand
    public var canRestore: Bool { hotkey != Self.restoreTarget }

    public func startListening() { rejection = nil; setListening(true) }
    public func stopListening() { setListening(false) }
    private func setListening(_ on: Bool) {
        guard isListening != on else { return }
        isListening = on; onListeningChanged?(on)
    }

    public func receiveFlagsChanged(keyCode: Int, rawFlags: UInt64) { handle(HotkeyCapture.flagsChanged(keyCode: keyCode, rawFlags: rawFlags)) }
    public func receiveKeyDown(keyCode: Int, autorepeat: Bool) { handle(HotkeyCapture.keyDown(keyCode: keyCode, autorepeat: autorepeat)) }

    private func handle(_ r: HotkeyCaptureResult) {
        guard isListening else { return }
        switch r {
        case .accepted(let k): rejection = nil; set(k); setListening(false)
        case .rejected(let why): rejection = why
        case .cancelled: rejection = nil; setListening(false)
        case .ignored: break
        }
    }

    public func restoreDefault() { rejection = nil; setListening(false); set(Self.restoreTarget) }

    private func set(_ k: HotkeySetting) {
        do { try settings.update { $0.hotkey = k }; hotkey = k; saveFailed = false } catch { saveFailed = true }
    }
}
