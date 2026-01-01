import Foundation

/// Un atajo de teclado global: una tecla y sus modificadores (5.4). Los modificadores son un conjunto propio, sin AppKit ni Carbon:
/// la capa de plataforma los traduce.
public struct ShortcutKey: Equatable, Sendable {
    public struct Mods: OptionSet, Equatable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Mods(rawValue: 1), option = Mods(rawValue: 2), shift = Mods(rawValue: 4), command = Mods(rawValue: 8)
    }
    public var keyCode: Int
    public var mods: Mods
    public init(keyCode: Int, mods: Mods) { self.keyCode = keyCode; self.mods = mods }

    /// De fábrica: ⌃⇧V. No usa ⌘ ni ⌥ (las dos teclas que pueden dictar), no es de ninguna función del sistema y su letra recuerda a «pegar».
    public static let factory = ShortcutKey(keyCode: 9, mods: [.control, .shift])

    public var displayName: String {
        var s = ""
        if mods.contains(.control) { s += "⌃" }
        if mods.contains(.option) { s += "⌥" }
        if mods.contains(.shift) { s += "⇧" }
        if mods.contains(.command) { s += "⌘" }
        return s + (ShortcutKeys.names[keyCode] ?? PasteLastText.unknownKey(keyCode))
    }
}

/// Las teclas que valen en un atajo (letras, cifras y F1…F20) con su nombre; Esc, Tab, Espacio, Retorno y flechas se quedan fuera.
public enum ShortcutKeys {
    public static let names: [Int: String] = {
        var m: [Int: String] = [
            0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K", 37: "L", 46: "M", 45: "N", 31: "O",
            35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U", 9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z",
            29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        ]
        for (code, name) in HotkeyKeys.functionKeys { m[code] = name }
        return m
    }()
}

public enum ShortcutCheck: Equatable, Sendable {
    case valid
    case rejected(String)
    case cancelled
}

public enum ShortcutRules {
    /// Atajos de macOS y de casi todas las apps que no se pueden quitar (⌘C, ⌘V, ⌘Z… y los de ventanas y apps).
    static let reserved: [ShortcutKey] = {
        let cmd = ShortcutKey.Mods.command
        let letters: [Int] = [8, 9, 7, 6, 0, 12, 13, 4, 46, 1, 45, 17, 3, 35, 31, 14, 15]       // C V X Z A Q W H M S N T F P O E R
        var out = letters.map { ShortcutKey(keyCode: $0, mods: cmd) }
        out.append(ShortcutKey(keyCode: 6, mods: [cmd, .shift]))                                   // ⌘⇧Z (rehacer)
        out.append(ShortcutKey(keyCode: 12, mods: [cmd, .control]))                                // ⌃⌘Q (bloquear)
        out.append(ShortcutKey(keyCode: 3, mods: [cmd, .control]))                                 // ⌃⌘F (pantalla completa)
        return out
    }()

    /// ¿Vale `key` como atajo para pegar el último dictado? `dictation` es la tecla de dictar: un atajo que lleve su misma tecla modificadora
    /// la pulsaría mientras se teclea y empezaría un dictado.
    public static func check(_ key: ShortcutKey, dictation: HotkeySetting) -> ShortcutCheck {
        if key.keyCode == HotkeyKeys.escape { return .cancelled }
        guard ShortcutKeys.names[key.keyCode] != nil else { return .rejected(rejectionKey) }
        if key.mods.intersection([.control, .option, .command]).isEmpty { return .rejected(rejectionNoModifier) }
        if reserved.contains(key) { return .rejected(rejectionReserved(key.displayName)) }
        if let m = dictationModifier(dictation), key.mods.contains(m) { return .rejected(rejectionDictation(dictation.displayName)) }
        return .valid
    }

    /// La familia de modificador de la tecla de dictar (`nil` si es una tecla de función).
    public static func dictationModifier(_ h: HotkeySetting) -> ShortcutKey.Mods? {
        switch h.keyCode {
        case 54, 55: return .command
        case 58, 61: return .option
        case 59, 62: return .control
        case 56, 60: return .shift
        default: return nil
        }
    }

    public static let rejectionKey = PasteLastText.rejectionKey
    public static let rejectionNoModifier = PasteLastText.rejectionNoModifier
    public static func rejectionReserved(_ name: String) -> String { PasteLastText.rejectionReserved(name) }
    public static func rejectionDictation(_ name: String) -> String { PasteLastText.rejectionDictation(name) }
}

/// Qué hace el atajo y qué dice cuando no hay nada que pegar.
public enum PasteLastResult: Equatable, Sendable {
    case pasted(PasteOutcome)
    case nothingToPaste
}

public extension RecordingRow {
    /// El texto final de una fila: lo que el usuario corrigió, si lo hay; si no, lo limpiado; si no, lo transcrito.
    var finalText: String {
        if let e = editedResult, !e.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return e }
        guard let llm = llmResult, !llm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return result }
        return llm
    }
}

public enum PasteLast {
    /// El último dictado **con texto**: una fila «Sin transcribir» o vacía no tapa a los dictados anteriores.
    public static func latestText(in history: HistoryStore, scan: Int = 200) -> String? {
        var cursor: HistoryCursor?
        var seen = 0
        while seen < scan, let page = try? history.page(after: cursor, limit: 25, filter: .library), !page.rows.isEmpty {
            if let t = page.rows.map(\.finalText).first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { return t }
            seen += page.rows.count
            guard let next = page.next else { break }
            cursor = next
        }
        return nil
    }
    public static let noHistoryMessage = PasteLastText.noHistory

    /// Pega el último dictado entero por el mismo camino que el resto (`TextSink`: portapapeles guardado y devuelto). Con el historial vacío
    /// (o con un último texto en blanco) no toca nada y devuelve `nothingToPaste`. `waitReleased` espera a que se suelten las teclas del atajo
    /// antes de pulsar ⌘V (si no, el ⌃⇧ de quien aún las tiene abajo se mezcla con el pegado).
    public static func run(lastText: () -> String?, sink: TextSink, waitReleased: () -> Void = {}) -> PasteLastResult {
        guard let text = lastText(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .nothingToPaste }
        waitReleased()
        return .pasted(sink.insert(text))
    }
}

/// Ajuste de «Pegar el último dictado»: encendido o no, y su combinación.
public struct PasteLastSetting: Equatable, Sendable {
    public var enabled = true
    public var key = ShortcutKey.factory
    public init(enabled: Bool = true, key: ShortcutKey = .factory) { self.enabled = enabled; self.key = key }
}

/// La fila de Ajustes: elegir la combinación, quitarla y volver a la de fábrica. Vale al momento (la app la registra de nuevo).
public final class PasteLastPickerModel: ObservableObject {
    @Published public private(set) var setting: PasteLastSetting
    @Published public private(set) var isListening = false
    @Published public private(set) var rejection: String?
    @Published public private(set) var saveFailed = false
    private let settings: SettingsAccess
    /// Mientras se escucha, la combinación vieja no debe saltar sola.
    public var onListeningChanged: ((Bool) -> Void)?

    public static let title = PasteLastText.title
    public static let help = PasteLastText.help
    public static let listeningText = PasteLastText.listening

    public init(settings: SettingsAccess) { self.settings = settings; setting = settings.read().pasteLast }
    public func reload() { setting = settings.read().pasteLast }
    public var name: String { setting.enabled ? setting.key.displayName : PasteLastText.noShortcut }
    public var canRestore: Bool { setting != PasteLastSetting() }

    public func startListening() { rejection = nil; setListening(true) }
    public func stopListening() { setListening(false) }
    private func setListening(_ on: Bool) { guard isListening != on else { return }; isListening = on; onListeningChanged?(on) }

    public func receiveKeyDown(keyCode: Int, mods: ShortcutKey.Mods, autorepeat: Bool) {
        guard isListening, !autorepeat else { return }
        let key = ShortcutKey(keyCode: keyCode, mods: mods)
        switch ShortcutRules.check(key, dictation: settings.read().hotkey) {
        case .valid: rejection = nil; save(PasteLastSetting(enabled: true, key: key)); setListening(false)
        case .rejected(let why): rejection = why
        case .cancelled: rejection = nil; setListening(false)
        }
    }

    public func turnOff() { rejection = nil; setListening(false); var s = setting; s.enabled = false; save(s) }
    public func restoreDefault() { rejection = nil; setListening(false); save(PasteLastSetting()) }

    private func save(_ s: PasteLastSetting) {
        do { try settings.update { $0.pasteLast = s }; setting = s; saveFailed = false } catch { saveFailed = true }
    }
}
