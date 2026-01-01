import AppKit
import SkyWhisperCore
import SkyWhisperPlatform

/// «Pegar el último dictado» con un atajo global (5.4): registra la combinación de Ajustes, y al pulsarla pega el último dictado por el mismo
/// camino que el resto (portapapeles guardado y devuelto). Con el historial vacío no pega nada y lo dice en la píldora.
final class PasteLastBinding {
    private let shortcut: GlobalShortcut
    private let queue = DispatchQueue(label: "skywhisper.pastelast")
    private let lastText: () -> String?
    private let sink: TextSink
    private let say: (String) -> Void
    private let log: Log?
    private var current: ShortcutKey?

    /// `lastText` se llama en el hilo principal. `say` también.
    init(lastText: @escaping () -> String?, sink: TextSink, say: @escaping (String) -> Void, log: Log?) {
        self.lastText = lastText; self.sink = sink; self.say = say; self.log = log
        var press: (() -> Void)?
        shortcut = GlobalShortcut { press?() }
        press = { [weak self] in self?.pressed() }
    }

    /// Pone la combinación de los ajustes (o la quita). Una que choca con la tecla de dictar o con el sistema no se registra.
    func apply(_ s: Settings) {
        guard s.pasteLast.enabled, ShortcutRules.check(s.pasteLast.key, dictation: s.hotkey) == .valid else {
            if current != nil { shortcut.unregister(); current = nil }
            if s.pasteLast.enabled { log?.error("paste_last_shortcut_rejected", [:]) }
            return
        }
        if current == s.pasteLast.key, shortcut.isRegistered { return }
        if shortcut.register(s.pasteLast.key) { current = s.pasteLast.key; log?.info("paste_last_shortcut_set", [:]) }
        else { current = nil; log?.error("paste_last_shortcut_taken", [:]) }
    }

    /// Mientras Ajustes escucha una combinación nueva, la de siempre no debe saltar.
    func suspend(_ on: Bool) { if on { shortcut.unregister(); current = nil } }

    private func pressed() {
        queue.async { [self] in
            let result = PasteLast.run(lastText: { DispatchQueue.main.sync { lastText() } }, sink: sink, waitReleased: { HeldModifiers.waitUntilReleased() })
            switch result {
            case .nothingToPaste: DispatchQueue.main.async { [say] in say(PasteLast.noHistoryMessage) }; log?.info("paste_last_empty", [:])
            case .pasted(let outcome): log?.info("paste_last_done", ["outcome": .code(outcome.rawValue)])
            }
        }
    }
}
