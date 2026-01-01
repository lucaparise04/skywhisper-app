import Foundation

/// El **único escritor** de `settings.json` mientras la app corre. Cada cambio:
///  1. toma el cerrojo del archivo (entre procesos), **relee lo que hay en disco** y aplica el cambio sobre eso: si otra copia o una
///     herramienta cambió algo mientras tanto, su cambio sobrevive,
///  2. escribe de forma atómica (archivo temporal propio + reemplazo, modo 600, sin restos si falla) **conservando todo lo que este código
///     no conoce** (claves de otras versiones, de otras apps o de una importación, también dentro de cada sustitución),
///  3. deja la copia buena del día (se guardan las 7 últimas) y avisa a los suscriptores, que lo aplican al motor y al gesto sin reiniciar.
/// Si el archivo no se lee, se aparta una copia fechada (nunca se pisa) y, al arrancar, se recupera la última copia buena y se dice.
/// Una sustitución sin `id` (formato de otras apps) conserva su sitio: recibe uno.
public final class SettingsController: @unchecked Sendable {
    public let url: URL
    private let lock = NSLock()
    private var current: Settings
    private var loadIssues: [SettingsIssue]
    private var subscribers: [UUID: (Settings) -> Void] = [:]
    private let notices: NoticeCenter?
    private let now: () -> Date
    /// Qué se recuperó al arrancar (`nil` si el archivo se leyó bien).
    public private(set) var recovery: SettingsFiles.Recovery?

    public init(url: URL, notices: NoticeCenter? = nil, now: @escaping () -> Date = Date.init) {
        self.url = url; self.notices = notices; self.now = now
        let load = SettingsStore.load(from: url, assignMissingIds: true)
        if load.issues.contains(.unreadable), let data = try? Data(contentsOf: url) {
            let r = SettingsFiles.recoverUnreadable(url: url, data: data, now: now())
            current = r.settings; loadIssues = load.issues; recovery = r.recovery
            Self.announce(r.recovery, notices: notices)
        } else {
            current = load.settings; loadIssues = load.issues
        }
    }

    private static func announce(_ r: SettingsFiles.Recovery, notices: NoticeCenter?) {
        let kept = r.unreadableCopy.map { L("settings.recovered.kept", $0) } ?? L("settings.recovered.notKept")
        if let day = r.goodCopyDay {
            notices?.post(key: "settings.recovered", L("settings.recovered.withCopy", day, kept))
        } else {
            notices?.post(key: "settings.recovered", L("settings.recovered.factory", kept))
        }
    }

    /// Los ajustes vivos.
    public var settings: Settings { lock.lock(); defer { lock.unlock() }; return current }
    /// Qué no se pudo leer la última vez que se leyó el archivo (códigos y posiciones, nunca contenido).
    public var issues: [SettingsIssue] { lock.lock(); defer { lock.unlock() }; return loadIssues }

    /// Cambia los ajustes y los escribe. Si la escritura falla, los ajustes vivos **no** cambian, se avisa al usuario y se lanza el error.
    @discardableResult
    public func update(_ change: (inout Settings) -> Void) throws -> Settings {
        lock.lock()
        let out: SettingsFiles.Outcome
        do { out = try SettingsFiles.transact(url: url, live: current, now: now(), change: change) }
        catch {
            lock.unlock()
            notices?.post(key: "settings.save-failed", L("settings.saveFailed.notice"))
            throw error
        }
        notices?.resolve(key: "settings.save-failed")
        if out.foundUnreadable {
            let kept = out.unreadableCopy.map { L("settings.unreadable.kept", $0) } ?? L("settings.unreadable.notKept")
            notices?.post(key: "settings.unreadable", L("settings.unreadable.notice", kept))
        }
        let changed = out.settings != current
        current = out.settings; loadIssues = out.issues
        let targets = changed ? Array(subscribers.values) : []
        lock.unlock()
        targets.forEach { $0(out.settings) }
        return out.settings
    }

    /// Vuelve a leer el archivo (lo cambió otra mano) y avisa si lo leído difiere de lo vivo.
    public func reload() {
        let load = SettingsStore.load(from: url, assignMissingIds: true)
        if load.issues.contains(.unreadable) { return }          // un archivo que no se lee NO sustituye lo vivo por valores de fábrica
        lock.lock()
        let changed = load.settings != current
        current = load.settings; loadIssues = load.issues
        let targets = changed ? Array(subscribers.values) : []
        lock.unlock()
        targets.forEach { $0(load.settings) }
    }

    public final class Subscription: @unchecked Sendable {
        private let cancelBlock: () -> Void
        init(_ cancel: @escaping () -> Void) { cancelBlock = cancel }
        public func cancel() { cancelBlock() }
    }

    /// `handler` se llama en el hilo de quien cambió los ajustes (cada suscriptor salta al suyo si lo necesita).
    public func subscribe(_ handler: @escaping (Settings) -> Void) -> Subscription {
        let id = UUID()
        lock.lock(); subscribers[id] = handler; lock.unlock()
        return Subscription { [weak self] in
            guard let self else { return }
            self.lock.lock(); self.subscribers[id] = nil; self.lock.unlock()
        }
    }
}

public extension SettingsStore {
    /// Escritura que **conserva lo desconocido** (la misma transacción que `SettingsController.update`, con estos ajustes enteros).
    static func saveMerging(_ settings: Settings, to url: URL) throws {
        _ = try SettingsFiles.transact(url: url, live: settings, now: Date()) { $0 = settings }
    }

    /// Lo que este código conoce, con la forma del archivo.
    static func knownObject(for s: Settings) -> [String: Any] {
        var obj: [String: Any] = [
            "version": s.version,
            "mode": ["key": s.modeKey, "name": s.modeName, "route": s.route, "language": s.language,
                     "cleanupEnabled": s.cleanupEnabled, "cleanupPrompt": s.cleanupPrompt,
                     "autocapitalize": s.autocapitalize] as [String: Any],
            "languages": s.languages,
            "dictionary": ["vocabulary": s.vocabulary,
                           "replacements": s.replacements.map { ["id": $0.id, "original": $0.original, "with": $0.with] }] as [String: Any],
            "hotkey": ["keyCode": s.hotkey.keyCode, "deviceMask": s.hotkey.deviceMask],
            "sounds": ["enabled": s.sounds.enabled],
            "audio": ["retention": s.audioRetention.rawValue],
            "limits": ["diskDropGB": s.limits.diskDropGB, "diskWindowSec": s.limits.diskWindowSec, "minFreeGiB": s.limits.minFreeGiB],
            "cleanup": ["maxMs": s.cleanup.maxMs, "ceilingMs": s.cleanup.ceilingMs, "pasteReserveMs": s.cleanup.pasteReserveMs,
                        "onlyFor": s.cleanup.onlyFor, "prefixCache": s.cleanup.prefixCache] as [String: Any],
            "engine": ["restartMax": s.engine.restartMax, "restartWindowSec": s.engine.restartWindowSec,
                       "requestTimeoutSec": s.engine.requestTimeoutSec],
            "style": ["fixNames": s.fixNames, "keepLast": s.keepLast, "categories": s.categoryPrompts, "endings": s.categoryEndings] as [String: Any],
            "privacy": ["noSave": s.privateMode, "readContext": s.readAppContext],
            "names": ["exceptions": s.nameExceptions, "learn": s.learnFromCorrections,
                      "learned": s.learned.map(LearnedCoding.encode), "blocked": s.learnedBlocked] as [String: Any],
        ]
        if let p = s.importedCleanupPrompt { obj["migration"] = ["importedCleanupPrompt": p] }
        obj["voiceShortcuts"] = s.voiceShortcuts.map(F3aCoding.encode)
        obj["shortcuts"] = F3aCoding.encode(pasteLast: s.pasteLast)
        return obj
    }

    /// Mezcla en profundidad: gana lo nuevo donde coincide; lo que solo está en lo viejo se queda. Las sustituciones se mezclan por `id`
    /// (así sus claves desconocidas sobreviven); el resto de las listas se reemplaza entera.
    static func merge(existing: [String: Any], with new: [String: Any]) -> [String: Any] {
        var out = existing
        for (k, v) in new {
            if let nd = v as? [String: Any], let od = existing[k] as? [String: Any] {
                var inner = merge(existing: od, with: nd)
                if k == "dictionary", let reps = nd["replacements"] as? [[String: Any]], let old = od["replacements"] as? [Any] {
                    let byId = Dictionary(old.compactMap { $0 as? [String: Any] }.compactMap { d in (d["id"] as? String).map { ($0, d) } },
                                          uniquingKeysWith: { a, _ in a })
                    inner["replacements"] = reps.map { r -> [String: Any] in
                        guard let id = r["id"] as? String, let o = byId[id] else { return r }
                        return o.merging(r) { _, new in new }
                    }
                }
                out[k] = inner
            } else { out[k] = v }
        }
        return out
    }
}
