import Foundation
import Combine
import SkyWhisperCore

/// Cómo se escribe un tamaño en el diálogo y en la fila «Modelos»: decimal (1 GB = 1.000 MB, como lo cuenta el Finder), con la coma o el punto del idioma.
public enum UninstallFormat {
    public static func size(_ bytes: Int64) -> String {
        // Las unidades (GB, MB, KB) se escriben igual en los tres idiomas: solo cambia el separador decimal, que pone L10n.
        if bytes >= 1_000_000_000 { return L10n.decimal(Double(bytes) / 1e9) + " GB" }   // i18n:no unidad de medida, igual en es, it y en
        if bytes >= 1_000_000 { return L10n.number(Int((Double(bytes) / 1e6).rounded())) + " MB" }   // i18n:no unidad de medida
        if bytes >= 1_000 { return L10n.number(Int((Double(bytes) / 1e3).rounded())) + " KB" }   // i18n:no unidad de medida
        return bytes == 0 ? "0 KB" : L("uninstall.size.small")   // i18n:no unidad de medida
    }

    /// La línea de cada cosa que se quita (título del idioma elegido).
    public static func title(_ k: UninstallKind) -> String { L("uninstall.item.\(k.rawValue)") }
}

/// El diálogo «Desinstalar SkyWhisper…»: enseña la lista, deja elegir y quita. Sin AppKit: la vista y las pruebas lo usan igual.
public final class UninstallModel: ObservableObject {
    public enum Phase: Equatable {
        case idle
        case reviewing
        case working
        case finished(modelsOnly: Bool, trashFailed: Bool, failedCount: Int)
        /// El desinstalador se negó (casa de prueba que falta o ruta fuera de sitio): no se borró nada.
        case refused(String)
    }

    @Published public private(set) var phase: Phase = .idle
    @Published public private(set) var plan: UninstallPlan?
    /// «Conservar mis dictados e historial»: marcada de fábrica.
    @Published public var keepDictations = true { didSet { if oldValue != keepDictations, phase == .reviewing { refreshPlan() } } }
    /// «Quitar también mis permisos»: apagada de fábrica.
    @Published public var resetPermissions = false

    private let makeUninstaller: () -> Uninstaller
    private let permissionMode: (Bool) -> PermissionReset
    private let work: DispatchQueue?
    /// La app se cierra al terminar (la ponen la app y el canal de pruebas; las pruebas no cierran nada).
    public var onFinished: (() -> Void)?

    /// `work` nil = todo en el hilo que llama (pruebas); la app pasa una cola de fondo para no congelar la ventana al medir miles de archivos.
    public init(makeUninstaller: @escaping () -> Uninstaller, permissionMode: @escaping (Bool) -> PermissionReset = { $0 ? .run : .skip }, work: DispatchQueue? = nil) {
        self.makeUninstaller = makeUninstaller; self.permissionMode = permissionMode; self.work = work
    }

    public func begin() { phase = .reviewing; refreshPlan() }
    public func cancel() { if phase != .working { phase = .idle; plan = nil } }

    private func refreshPlan() {
        let keep = keepDictations
        let compute = { [weak self] in
            guard let self else { return }
            let p = self.makeUninstaller().plan(keepDictations: keep)
            self.publish { if self.phase == .reviewing { self.plan = p } }
        }
        if let work { work.async(execute: compute) } else { compute() }
    }

    public func removeModelsOnly() { remove(.modelsOnly) }
    public func removeEverything() { remove(.everything(keepDictations: keepDictations)) }

    private func remove(_ mode: UninstallMode) {
        guard phase == .reviewing else { return }
        phase = .working
        let reset = permissionMode(resetPermissions)
        let go = { [weak self] in
            guard let self else { return }
            do {
                let r = try self.makeUninstaller().run(mode: mode, permissions: reset)
                var only = false; if case .modelsOnly = mode { only = true }
                self.publish { self.phase = .finished(modelsOnly: only, trashFailed: r.appTrashFailed != nil, failedCount: r.failed.count); self.onFinished?() }
            } catch let refusal as UninstallRefusal {
                self.publish { self.phase = .refused(refusal.code) }
            } catch {
                self.publish { self.phase = .refused("error") }
            }
        }
        if let work { work.async(execute: go) } else { go() }
    }

    private func publish(_ f: @escaping () -> Void) { if work == nil || Thread.isMainThread { f() } else { DispatchQueue.main.async(execute: f) } }
}

/// La fila «Modelos» de Ajustes: qué hay bajado y cuánto ocupa.
public final class ModelsRowModel: ObservableObject {
    public enum State: Equatable { case none, voiceOnly, both, partial }
    @Published public private(set) var state: State = .none
    @Published public private(set) var bytes: Int64 = 0

    private let probe: () -> (voice: Bool, cleanup: Bool)?
    private let root: URL
    private let work: DispatchQueue?

    /// `probe` dice qué modelos están completos (nil = sin manifiesto: se mira solo si existe la carpeta de cada uno).
    public init(modelsRoot: URL, probe: @escaping () -> (voice: Bool, cleanup: Bool)?, work: DispatchQueue? = nil) {
        root = modelsRoot; self.probe = probe; self.work = work
    }

    public func refresh() {
        let compute = { [weak self] in
            guard let self else { return }
            let p = self.probe() ?? (voice: false, cleanup: false)
            let size = Uninstaller.size(of: self.root)
            let s: State = p.voice && p.cleanup ? .both : p.voice ? .voiceOnly : size > 0 ? .partial : .none
            let apply = { self.state = s; self.bytes = size }
            if self.work == nil || Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
        }
        if let work { work.async(execute: compute) } else { compute() }
    }

    public var summary: String {
        switch state {
        case .none: return L("uninstall.models.none")
        case .voiceOnly: return L("uninstall.models.voiceOnly", UninstallFormat.size(bytes))
        case .both: return L("uninstall.models.both", UninstallFormat.size(bytes))
        case .partial: return L("uninstall.models.partial", UninstallFormat.size(bytes))
        }
    }
    public static var title: String { L("uninstall.models.title") }
    public static var subtitle: String { L("uninstall.models.subtitle") }
}
