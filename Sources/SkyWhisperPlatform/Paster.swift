import AppKit
import Carbon
import SkyWhisperCore

/// El pegado: camino único, ⌘V sintético con el portapapeles guardado y restaurado.
/// 1) entrada segura → no pega ni toca nada · 2) instantánea (si es demasiado grande para guardarla entera, no se toca nada)
/// 3) texto temporal con tipos transitorios y `currentHostOnly` · 4) espera `preDelayMs` · 5) ⌘V
/// 6) espera `restoreDelayMs` y, si la app todavía no ha leído el texto, sigue esperando hasta `maxRestoreWaitMs`
/// 7) restaura SOLO si el `changeCount` sigue siendo el nuestro. Un solo pegado a la vez: dictar dos veces seguidas (o «volver a pegar»
/// durante un dictado) no toma como «lo del usuario» el texto temporal del pegado anterior.
public final class Paster: TextSink, @unchecked Sendable {
    public var constants: PasteConstants
    fileprivate let board: PasteboardAccess
    private let secureInput: () -> Bool
    fileprivate let postPaste: () -> Bool
    private let frontBundleID: () -> String?
    fileprivate let sleep: (TimeInterval) -> Void
    fileprivate let log: Log?
    private let one = NSLock()
    public private(set) var lastSnapshotTruncated = false

    public init(board: PasteboardAccess = RealPasteboard(), constants: PasteConstants = PasteConstants(),
                secureInput: @escaping () -> Bool = SecureInput.isEnabled,
                postPaste: @escaping () -> Bool = SyntheticInput.postCommandV,
                sleep: @escaping (TimeInterval) -> Void = Paster.pause, log: Log? = nil,
                frontBundleID: @escaping () -> String? = { FrontApp.bundleID }) {
        self.board = board; self.constants = constants; self.secureInput = secureInput
        self.postPaste = postPaste; self.sleep = sleep; self.log = log; self.frontBundleID = frontBundleID
    }

    /// Espera sin bloquear el bucle de eventos si se llama desde el hilo principal (el aviso de «ya leyó» llega por ahí).
    public static func pause(_ s: TimeInterval) {
        guard Thread.isMainThread else { Thread.sleep(forTimeInterval: s); return }
        RunLoop.current.run(until: Date().addingTimeInterval(s))
    }

    /// ¿Ya pidió el texto alguna app **después** de ⌘V? Lo que se pida antes (gestores de portapapeles que miran al cambiar) no cuenta.
    fileprivate final class ReadSignal: @unchecked Sendable {
        private let lock = NSLock(); private var armed = false; private var seen = false
        func arm() { lock.lock(); armed = true; lock.unlock() }
        func mark() { lock.lock(); if armed { seen = true }; lock.unlock() }
        var isSeen: Bool { lock.lock(); defer { lock.unlock() }; return seen }
    }

    public func insert(_ text: String) -> PasteOutcome {
        one.lock(); defer { one.unlock() }
        if secureInput() { log?.info("paste_secure_input", [:]); return .secureInput }
        let snap = board.snapshot(maxBytes: constants.snapshotMaxBytes)
        lastSnapshotTruncated = snap.truncated
        if snap.truncated {
            // Guardarlo entero no se puede: restaurar a medias destruiría lo que el usuario tenía copiado. No se toca nada.
            log?.error("paste_clipboard_too_large", ["bytes": .int(snap.totalBytes)])
            return .clipboardTooLarge
        }
        // F3a · 5.1: en una terminal, un texto largo va en trozos (todos menos el último aquí; el último sigue el camino de siempre).
        let parts = PasteChunker.plan(text, frontBundleID: frontBundleID(), chunking: constants.chunking)
        if parts.count > 1 { log?.info("paste_chunked", ["chunks": .int(parts.count), "chars": .int(text.count)]) }
        for part in parts.dropLast() { if let early = pasteIntermediate(part, restoring: snap) { return early } }
        let text = parts.last ?? text
        let read = ReadSignal()
        let ours = board.writeTemporaryText(text, onRead: { read.mark() })
        sleep(Double(constants.preDelayMs) / 1000)
        read.arm()
        guard postPaste() else {
            if board.changeCount == ours { board.restore(snap) }
            return .failed
        }
        let minWait = Double(constants.restoreDelayMs) / 1000
        sleep(minWait)
        // Una app lenta (Electron, máquina virtual, escritorio remoto) puede tardar más de un segundo en pedir el texto: mientras no lo haya
        // pedido (y el usuario no haya copiado otra cosa) no se restaura. El tiempo se cuenta con lo que se duerme, no con el reloj de pared.
        var waited = minWait, polled = false
        let ceiling = Double(constants.maxRestoreWaitMs) / 1000
        while !read.isSeen, waited < ceiling, board.changeCount == ours { sleep(0.05); waited += 0.05; polled = true }
        // Margen tras la lectura solo si hubo que esperarla: una app rápida (leyó antes de los 350 ms) restaura a los ≈ 390 ms, como siempre.
        if read.isSeen { if polled { sleep(Double(constants.afterReadMs) / 1000) } }
        else if board.changeCount == ours { log?.info("paste_no_read_signal", ["waitedMs": .int(Int(waited * 1000))]) }
        if board.changeCount == ours { board.restore(snap); return .pasted }
        log?.info("paste_clipboard_changed", [:])
        return .clipboardChanged
    }
}

extension Paster {
    /// Un trozo que no es el último: se escribe, se pega y se espera a que la app lo lea; el portapapeles NO se restaura todavía (lo hace el último).
    /// Devuelve `nil` para seguir con el siguiente trozo, o el resultado si hay que parar (no se pudo pegar, o el usuario copió otra cosa a medias).
    fileprivate func pasteIntermediate(_ part: String, restoring snap: PasteboardSnapshot) -> PasteOutcome? {
        let read = ReadSignal()
        let ours = board.writeTemporaryText(part, onRead: { read.mark() })
        sleep(Double(constants.preDelayMs) / 1000)
        read.arm()
        guard postPaste() else {
            if board.changeCount == ours { board.restore(snap) }
            return .failed
        }
        var waited = 0.0
        let ceiling = Double(constants.maxRestoreWaitMs) / 1000
        while !read.isSeen, waited < ceiling, board.changeCount == ours { sleep(0.05); waited += 0.05 }
        if board.changeCount != ours { log?.info("paste_clipboard_changed", [:]); return .clipboardChanged }
        if !read.isSeen { log?.info("paste_no_read_signal", ["waitedMs": .int(Int(waited * 1000))]) }
        sleep(Double(constants.chunking.gapMs) / 1000)
        return nil
    }
}

public enum SecureInput {
    public static func isEnabled() -> Bool { IsSecureEventInputEnabled() }
}

public enum FrontApp {
    public static var bundleID: String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    public static var pid: Int32? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
}
