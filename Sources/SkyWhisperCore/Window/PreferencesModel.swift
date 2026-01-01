import Foundation
import Combine

/// Las dos teclas que ofrece Ajustes (la tecla de dictado es de un solo modificador derecho).
public enum HotkeyChoice: String, CaseIterable, Identifiable, Sendable {
    case rightCommand, rightOption
    public var id: String { rawValue }
    public var title: String { setting.displayName }
    public var setting: HotkeySetting { self == .rightCommand ? .rightCommand : .rightOption }
    public init?(_ s: HotkeySetting) {
        if s == HotkeyChoice.rightCommand.setting { self = .rightCommand } else if s == HotkeyChoice.rightOption.setting { self = .rightOption } else { return nil }
    }
    /// Cómo se llama la tecla puesta, aunque no sea una de las dos (a mano en el archivo).
    public static func title(for s: HotkeySetting) -> String { HotkeyChoice(s)?.title ?? (s.isSupported ? s.displayName : L("hotkey.numbered", s.keyCode)) }
}

/// Ajustes: la tecla, el micrófono (solo se lee) y la carpeta de datos.
public final class PreferencesModel: ObservableObject {
    @Published public private(set) var hotkey: HotkeySetting
    @Published public private(set) var saveFailed = false
    /// «Aprender de mis correcciones».
    @Published public private(set) var learnFromCorrections: Bool
    @Published public private(set) var microphoneName: String?

    /// Sonidos del dictado (5.6): apagados de fábrica.
    @Published public private(set) var soundsEnabled: Bool

    private let settings: SettingsAccess
    private let readMicrophone: () -> String?
    public let paths: AppPaths
    /// «Cambiar…» (4.7), «Abrir al encender» (4.8) y «Audio guardado» (4.6), cada uno con su modelo.
    public let hotkeyPicker: HotkeyPickerModel
    public let launchAtLogin: LaunchAtLoginModel
    public let audioStorage: AudioStorageModel
    /// Un `ObservableObject` dentro de otro no avisa a la vista: se reenvía el aviso de cada modelo hijo.
    private var forwarding: [AnyCancellable] = []

    public init(settings: SettingsAccess, paths: AppPaths, microphoneName: @escaping () -> String? = { nil },
                loginItem: LoginItemService = InertLoginItem(), retention: AudioRetentionService? = nil,
                dispatch: LibraryDispatch = .live, now: @escaping () -> Date = Date.init) {
        self.settings = settings; self.paths = paths; self.readMicrophone = microphoneName
        hotkey = settings.read().hotkey
        soundsEnabled = settings.read().sounds.enabled
        learnFromCorrections = settings.read().learnFromCorrections
        self.microphoneName = microphoneName()
        hotkeyPicker = HotkeyPickerModel(settings: settings)
        launchAtLogin = LaunchAtLoginModel(service: loginItem)
        audioStorage = AudioStorageModel(settings: settings, service: retention, dispatch: dispatch, now: now)
        forwarding = [hotkeyPicker.objectWillChange, launchAtLogin.objectWillChange, audioStorage.objectWillChange]
            .map { $0.sink { [weak self] _ in self?.objectWillChange.send() } }
        audioStorage.refreshUsage()
    }

    public func reload() {
        hotkey = settings.read().hotkey; microphoneName = readMicrophone(); soundsEnabled = settings.read().sounds.enabled
        learnFromCorrections = settings.read().learnFromCorrections
        hotkeyPicker.reload(); launchAtLogin.refresh(); audioStorage.reload()
    }

    public func setSounds(_ on: Bool) {
        do { try settings.update { $0.sounds.enabled = on }; soundsEnabled = on; saveFailed = false } catch { saveFailed = true }
    }

    /// Vale al momento: el observador de correcciones lo lee en cada pasada y con el interruptor apagado no mira nada.
    public func setLearnFromCorrections(_ on: Bool) {
        do { try settings.update { $0.learnFromCorrections = on }; learnFromCorrections = on; saveFailed = false } catch { saveFailed = true }
    }

    public static var learnTitle: String { L("settings.learn.title") }
    public static var learnHelp: String { L("settings.learn.help") }

    public var choice: HotkeyChoice? { HotkeyChoice(hotkey) }

    /// El cambio vale al momento: lo guarda el controlador de ajustes y la app reinicia su tap de teclado.
    public func choose(_ c: HotkeyChoice) {
        do { try settings.update { $0.hotkey = c.setting }; hotkey = c.setting; saveFailed = false } catch { saveFailed = true }
    }

    public static let micSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension?input")!
    public var hasMicrophone: Bool { !(microphoneName ?? "").isEmpty }
    public var microphoneLabel: String { hasMicrophone ? microphoneName! : L("settings.mic.none") }
    public static var microphoneHelp: String { L("settings.mic.help") }
    public static var noMicrophoneWarning: String { L("settings.mic.missing") }
    public static var coexistenceNote: String { L("settings.coexistence") }
    /// Pie: los modelos que hay en las rutas de `Paths` (nunca un nombre escrito a mano que pueda quedar viejo).
    public var footer: String {
        let w = paths.whisperModel.lastPathComponent, c = paths.cleanModel.lastPathComponent
        var whisper = w
        if w.hasPrefix("whisper-") { whisper = "Whisper " + w.dropFirst(8).replacingOccurrences(of: "-turbo", with: " turbo") }   // i18n:no nombre del modelo, no se traduce
        var clean = c
        let parts = c.split(separator: "-")
        if parts.count >= 2, parts[0].lowercased().hasPrefix("qwen") { clean = parts[0].prefix(1).uppercased() + parts[0].dropFirst() + " " + parts[1].uppercased() }
        return L("settings.footer", whisper, clean)
    }
}
