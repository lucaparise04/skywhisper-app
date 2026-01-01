import Foundation
import Combine

/// «Audio guardado» (4.6): cuánto tiempo se guarda, cuánto ocupa y el borrado con aviso y confirmación.
public final class AudioStorageModel: ObservableObject, @unchecked Sendable {
    public struct Pending: Equatable, Sendable { public var retention: AudioRetention; public var audios: Int; public var bytes: Int64 }

    @Published public private(set) var retention: AudioRetention
    @Published public private(set) var usage: StorageUsage?
    /// Un cambio que borraría audio y espera el sí del usuario.
    @Published public private(set) var pending: Pending?
    @Published public private(set) var lastDeleted: Int?
    @Published public private(set) var saveFailed = false

    private let settings: SettingsAccess
    private let service: AudioRetentionService?
    private let dispatch: LibraryDispatch
    private let now: () -> Date

    public init(settings: SettingsAccess, service: AudioRetentionService?, dispatch: LibraryDispatch = .live, now: @escaping () -> Date = Date.init) {
        self.settings = settings; self.service = service; self.dispatch = dispatch; self.now = now
        retention = settings.read().audioRetention
    }

    public func reload() { retention = settings.read().audioRetention }

    public func refreshUsage() {
        guard let service else { return }
        dispatch.background { [weak self] in
            guard let self else { return }
            let u = service.usage()
            self.dispatch.main { self.usage = u }
        }
    }

    public var usageText: String {
        guard let u = usage else { return L("settings.audio.calculating") }
        if u.audios == 0 { return L("settings.audio.none") }
        return "\(Lcount("settings.audio.count", u.audios)) · \(Self.size(u.bytes))"
    }

    public static func size(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_048_576
        return mb >= 1024 ? "\(Spanish.decimal(mb / 1024)) GB" : "\(Spanish.decimal(mb)) MB"
    }

    /// Elegir un plazo. Si hay audio que borrar, antes dice cuántos y cuántos MB y espera la confirmación; si no, lo guarda.
    public func choose(_ r: AudioRetention) {
        guard r != retention else { return }
        guard let service, r.days != nil else { commit(r); return }
        let at = now()
        dispatch.background { [weak self] in
            guard let self else { return }
            let plan = try? service.plan(r, now: at)
            self.dispatch.main {
                if let plan, !plan.isEmpty { self.pending = Pending(retention: r, audios: plan.audios, bytes: plan.bytes) }
                else { self.commit(r) }
            }
        }
    }

    public func cancel() { pending = nil }

    /// Lo confirmó: guarda el plazo y borra solo lo que el aviso dijo.
    public func confirm() {
        guard let p = pending else { return }
        pending = nil
        commit(p.retention)
    }

    private func commit(_ r: AudioRetention) {
        do { try settings.update { $0.audioRetention = r }; retention = r; saveFailed = false } catch { saveFailed = true; return }
        sweep(r)
    }

    /// Aplica el plazo vigente (al abrir la app y cada pocas horas). Con «Siempre» no hace nada.
    public func sweepCurrent() { sweep(settings.read().audioRetention) }

    private func sweep(_ r: AudioRetention) {
        guard let service, r.days != nil else { refreshUsage(); return }
        let at = now()
        dispatch.background { [weak self] in
            guard let self else { return }
            let out = try? service.apply(r, now: at)
            self.dispatch.main { self.lastDeleted = out?.deleted; self.refreshUsage() }
        }
    }

    public func confirmationText(_ p: Pending) -> String {
        let what = p.retention == .never ? L("settings.audio.whatAll") : L("settings.audio.whatOlder", p.retention.days ?? 0)
        return L("settings.audio.confirm", Lcount("settings.audio.count", p.audios), Self.size(p.bytes), what)
    }
}
