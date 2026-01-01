import Foundation
import Combine
import SkyWhisperCore

/// Por qué no se trajo nada. El texto lo pone la pantalla; aquí solo el motivo.
public enum ImportRejection: Equatable, Sendable {
    /// `settings.json` o la base no son los de WhisperMax 0.1.3.
    case format
    /// WhisperMax escribió mientras se copiaba y no se estabilizó.
    case unstable
    /// No hay carpeta de WhisperMax o no tiene nada que traer.
    case nothing
    /// Cualquier otro fallo: no se tocó nada.
    case other

    init(_ error: Error) {
        switch error as? ImportError {
        case .unknownFormat: self = .format
        case .unstable: self = .unstable
        case .nothingToImport: self = .nothing
        default: self = .other
        }
    }
}

/// «Traer mis datos de WhisperMax»: las fases de la pantalla (mirar, vista previa, traer, hecho, rechazado) y lo que la persona elige. Sin AppKit:
/// la bienvenida y Ajustes lo usan igual. **Antes de pulsar el botón no se lee nada de la carpeta de WhisperMax**: solo se pregunta si existe.
public final class ImportModel: ObservableObject {
    public enum Phase: Equatable {
        case idle
        case looking
        case preview(ImportPreview)
        case bringing
        case done(ImportReport)
        case rejected(ImportRejection)
    }

    @Published public private(set) var phase: Phase = .idle
    /// ¿Existe la carpeta de WhisperMax? Solo entonces se enseña la tarjeta (bienvenida) y la caja (Ajustes).
    @Published public private(set) var isAvailable: Bool
    /// ¿Sigue abierta WhisperMax? Se mira al terminar y mientras se enseña el resultado (por si la cierras).
    @Published public private(set) var whisperMaxOpen = false

    @Published public var bringDictionary = true
    @Published public var bringCleanupPrompt = true
    @Published public var bringHistory = true
    /// Los audios pesan: de fábrica apagados.
    @Published public var bringAudios = false

    private let folderExists: () -> Bool
    private let inspect: () throws -> ImportPreview
    private let run: (ImportOptions) throws -> ImportReport
    private let isWhisperMaxRunning: () -> Bool
    private let sharesKey: () -> Bool
    private let afterBringing: () -> Void
    private let work: DispatchQueue?

    /// `folderExists` solo hace `stat` de la carpeta. `inspect` y `run` son los del importador (con las instancias de la app, ya inyectadas).
    /// `work` nil = todo en el hilo que llama (pruebas); la app pasa una cola de fondo para no congelar la ventana.
    public init(folderExists: @escaping () -> Bool, inspect: @escaping () throws -> ImportPreview, run: @escaping (ImportOptions) throws -> ImportReport,
                isWhisperMaxRunning: @escaping () -> Bool = { false }, sharesKey: @escaping () -> Bool = { true },
                afterBringing: @escaping () -> Void = {}, work: DispatchQueue? = nil) {
        self.folderExists = folderExists; self.inspect = inspect; self.run = run; self.isWhisperMaxRunning = isWhisperMaxRunning
        self.sharesKey = sharesKey; self.afterBringing = afterBringing; self.work = work
        isAvailable = folderExists()
    }

    public func refreshAvailability() { isAvailable = folderExists() }

    /// ¿La tecla de SkyWhisper es la misma que usa WhisperMax (⌘ derecho)? Cambia el texto del final.
    public var sharesKeyWithWhisperMax: Bool { sharesKey() }

    public func refreshRunning() { if case .done = phase { whisperMaxOpen = isWhisperMaxRunning() } }

    // MARK: mirar

    /// Pulsar «Traer mis datos de WhisperMax»: mira sin escribir nada y enseña cifras.
    public func begin() {
        guard phase == .idle else { return }
        phase = .looking
        let go = { [weak self] in
            guard let self else { return }
            let result = Result { try self.inspect() }
            self.publish {
                switch result {
                case .success(let p): self.setDefaults(for: p); self.phase = .preview(p)
                case .failure(let e): self.phase = .rejected(ImportRejection(e))
                }
            }
        }
        if let work { work.async(execute: go) } else { go() }
    }

    /// Lo elegible depende de lo que hay: una parte sin nada nuevo no se marca, y los audios solo si caben en el disco.
    private func setDefaults(for p: ImportPreview) {
        bringDictionary = p.newReplacements + p.newVocabulary > 0
        bringCleanupPrompt = p.cleanupPromptOffered
        bringHistory = p.historyNew > 0
        bringAudios = false
    }

    // MARK: traer

    public func canBring(audios: Bool) -> Bool {
        guard case .preview(let p) = phase else { return false }
        return audios ? p.diskEnough && p.audiosToCopy > 0 : true
    }

    public var options: ImportOptions {
        ImportOptions(dictionary: bringDictionary, cleanupPrompt: bringCleanupPrompt, history: bringHistory,
                      audios: bringAudios && canBring(audios: true))
    }

    /// Hay algo marcado que traer.
    public var hasSelection: Bool { let o = options; return o.dictionary || o.cleanupPrompt || o.history || o.audios }

    public func bring() {
        guard case .preview = phase, hasSelection else { return }
        let options = options
        phase = .bringing
        let go = { [weak self] in
            guard let self else { return }
            let result = Result { try self.run(options) }
            self.publish {
                switch result {
                case .success(let r): self.whisperMaxOpen = self.isWhisperMaxRunning(); self.phase = .done(r)
                case .failure(let e): self.phase = .rejected(ImportRejection(e))
                }
                self.afterBringing()
            }
        }
        if let work { work.async(execute: go) } else { go() }
    }

    /// Cerrar el resultado o la vista previa. No hace nada mientras se mira o se trae.
    public func dismiss() {
        switch phase {
        case .preview, .done, .rejected: phase = .idle
        default: break
        }
    }

    private func publish(_ f: @escaping () -> Void) { if work == nil || Thread.isMainThread { f() } else { DispatchQueue.main.async(execute: f) } }
}
