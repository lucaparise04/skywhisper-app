import Foundation
import SkyWhisperCore

/// Trae a SkyWhisper lo que una persona tiene hecho en WhisperMax 0.1.3. Sin pantallas: `inspect()` mira y `run(_:)` trae.
///
/// Reglas que no se rompen:
///  - **WhisperMax es de solo lectura.** Nunca se abre su base: se copian sus tres archivos a una carpeta de trabajo propia
///    (`importar-tmp/`, dentro del destino) y se abre la copia. Nada se escribe en su carpeta. **No se lee el Llavero** (ahí guarda la
///    clave de su servicio de transcripción y su sesión): este código no importa nada de Seguridad.
///  - **Solo añade y se puede repetir.** Lo que el destino ya tenía no se pisa; una segunda pasada deja 0 nuevas.
///  - **Cada parte entra entera o no entra** (diccionario, instrucción de limpieza, historial, audios).
///  - **Formato desconocido:** si `settings.json` o la base no son los de WhisperMax 0.1.3, se aborta antes de escribir nada.
///  - **Ni una palabra dictada sale:** el informe y el registro llevan solo cifras y códigos.
public final class WhisperMaxImporter {
    /// `settings.json` de WhisperMax 0.1.3 lleva `version: 1`; la base, una sola migración `v1_initial`.
    public static let supportedSettingsVersion = 1
    static let supportedMigrations: Set<String> = ["v1_initial"]

    /// Puntos de enganche de las pruebas (fallos y cambios del origen a mitad de la copia). En uso normal no hacen nada.
    public struct Hooks {
        public var afterStableCopy: (Int) -> Void = { _ in }
        public var beforeAudioCopy: (Int) throws -> Void = { _ in }
        public init() {}
    }

    let origin: URL
    let paths: AppPaths
    let freeSpace: FreeSpaceProvider
    let now: () -> Date
    let hooks: Hooks
    let linkConfig = AudioLinkConfig()
    /// Con la app viva, las instancias que ella ya tiene abiertas (nunca dos escritores sobre la misma base o el mismo `settings.json`). Sin ellas, el importador abre las suyas.
    let liveSettings: SettingsController?
    let liveHistory: HistoryStore?

    public init(origin: URL = WhisperMaxGuard.folder, destination: AppPaths, freeSpace: FreeSpaceProvider = SystemFreeSpace(),
                now: @escaping () -> Date = Date.init, hooks: Hooks = Hooks(), settings: SettingsController? = nil, history: HistoryStore? = nil) {
        self.origin = origin; self.paths = destination; self.freeSpace = freeSpace; self.now = now; self.hooks = hooks
        self.liveSettings = settings; self.liveHistory = history
    }

    // MARK: lo que se lee del origen (en una carpeta de trabajo; nada se escribe fuera de ella)

    struct Context {
        var settings: Settings
        var rows: [RawRecording]
        var links: [String: AudioFolder]       // fila → carpeta, solo las de duración coherente
        var createdMs: [String: Int]
        var incoherent = 0, orphans = 0
        var attempts = 0
    }

    private var workDirectory: URL { paths.root.appendingPathComponent("importar-tmp", isDirectory: true) }

    private func checkPaths() throws {
        let targets: [(URL, String)] = [(paths.root, "destination"), (workDirectory, "work"), (paths.settings, "settings"), (paths.history, "history")]
        for (url, what) in targets {
            do { try WhisperMaxGuard.refuse(url, what: what, folder: origin); try WhisperMaxGuard.refuse(url, what: what) }
            catch { throw ImportError.refused(what) }
        }
    }

    /// `settings.json` del origen: ausente = nada que traer del diccionario; presente, tiene que ser el de la versión 1.
    private func readSettings() throws -> Settings {
        let url = origin.appendingPathComponent("settings.json")
        guard StableCopy.stat(url) != nil else { return Settings() }
        guard let data = try? Data(contentsOf: url), let any = try? JSONSerialization.jsonObject(with: data), let root = any as? [String: Any] else {
            throw ImportError.unknownFormat(reason: "settings-unreadable", foundVersion: nil)
        }
        guard let n = root["version"] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), let v = Int(exactly: n.doubleValue), v >= 0 else {
            throw ImportError.unknownFormat(reason: "settings-version", foundVersion: nil)
        }
        guard v <= Self.supportedSettingsVersion else { throw ImportError.unknownFormat(reason: "settings-version", foundVersion: v) }
        if let d = root["dictionary"], !(d is [String: Any]) { throw ImportError.unknownFormat(reason: "settings-dictionary", foundVersion: nil) }
        return SettingsStore.parse(data, assignMissingIds: true).settings
    }

    private func readHistory(from copy: StableCopy) throws -> [RawRecording] {
        func format(_ reason: String) -> ImportError { .unknownFormat(reason: reason, foundVersion: nil) }
        let db: WhisperMaxCopy
        do { db = try WhisperMaxCopy(url: copy.database) } catch { throw format("db-unreadable") }
        let integrity: String
        do { integrity = try db.integrityCheck() } catch { throw format("db-unreadable") }
        guard integrity == "ok" else { throw format("db-integrity") }
        let migrations: [String]
        do { migrations = try db.migrationIdentifiers() } catch { throw format("db-migrations") }
        guard !migrations.isEmpty, Set(migrations).isSubset(of: Self.supportedMigrations) else { throw format("db-migrations") }
        do { return try db.rows() } catch let e as MigrationError { if case .invalid = e { throw format("db-columns") }; throw format("db-unreadable") }
        catch { throw format("db-unreadable") }
    }

    /// Enlaza cada fila con su carpeta de audio por tiempo. Solo valen los enlaces cuya duración coincide con la del WAV dentro del rango
    /// de `AudioLinkConfig`: un audio enlazado a la fila equivocada es peor que ninguno.
    private func link(_ rows: [RawRecording]) -> (links: [String: AudioFolder], created: [String: Int], incoherent: Int, orphans: Int) {
        let folders = AudioScan.folders(in: origin)
        var created: [String: Int] = [:], linkable: [LinkableRow] = []
        for r in rows { if let ms = AudioLinker.epochMs(fromCreatedAt: r.createdAt) { created[r.id] = ms; linkable.append(LinkableRow(id: r.id, createdAtMs: ms, durationMs: r.durationMs)) } }
        let result = AudioLinker.link(rows: linkable, folders: folders, config: linkConfig)
        let duration = Dictionary(rows.map { ($0.id, $0.durationMs) }, uniquingKeysWith: { a, _ in a })
        var good: [String: AudioFolder] = [:], bad = 0
        for (id, f) in result.links {
            let diff = Int((Double(duration[id] ?? 0) - f.wavMs).rounded())
            if diff >= linkConfig.coherentMinMs && diff <= linkConfig.coherentMaxMs { good[id] = f } else { bad += 1 }
        }
        return (good, created, bad, result.orphans.count)
    }

    private func withContext<T>(_ body: (Context) throws -> T) throws -> T {
        try checkPaths()
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: origin.path, isDirectory: &isDir), isDir.boolValue else { throw ImportError.nothingToImport }
        let rootExisted = fm.fileExists(atPath: paths.root.path)
        let work = workDirectory
        defer {
            try? fm.removeItem(at: work)
            if !rootExisted { rmdir(paths.root.path) }       // solo si la creamos nosotros y quedó vacía
        }
        let settings = try readSettings()
        var rows: [RawRecording] = [], attempts = 0
        if StableCopy.stat(origin.appendingPathComponent("history.sqlite")) != nil {
            let copy = try StableCopy.make(from: origin, into: work.appendingPathComponent(UUID().uuidString, isDirectory: true), afterCopy: hooks.afterStableCopy)
            attempts = copy.attempts
            rows = try readHistory(from: copy)
        } else if settings == Settings() { throw ImportError.nothingToImport }
        let l = link(rows)
        return try body(Context(settings: settings, rows: rows, links: l.links, createdMs: l.created, incoherent: l.incoherent, orphans: l.orphans, attempts: attempts))
    }

    // MARK: mirar

    /// Cifras de lo que se traería. No escribe nada en el destino ni en WhisperMax (la copia de trabajo se borra al terminar).
    public func inspect() throws -> ImportPreview {
        try withContext { ctx in
            var p = ImportPreview()
            let dest = SettingsStore.load(from: paths.settings).settings
            let all = DictionaryImport.merge(into: Settings(), sources: [ctx.settings]).report
            p.replacements = all.addedReplacements; p.vocabulary = all.addedVocabulary
            let fresh = DictionaryImport.merge(into: dest, sources: [ctx.settings]).report
            p.newReplacements = fresh.addedReplacements; p.newVocabulary = fresh.addedVocabulary; p.replacementConflicts = fresh.conflicts
            p.cleanupPromptOffered = !ctx.settings.cleanupPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && dest.importedCleanupPrompt == nil
            p.historyRows = ctx.rows.count
            var known = Set<String>()
            if FileManager.default.fileExists(atPath: paths.history.path), let store = try? HistoryStore(url: paths.history, readOnly: true) {
                known = (try? store.ids(filter: .all)) ?? []
            }
            p.historyNew = ctx.rows.filter { !known.contains($0.id) }.count
            let plan = audioPlan(ctx, retention: dest.audioRetention, known: Set(ctx.rows.map(\.id)))
            p.audiosLinked = ctx.links.count; p.audioBytes = ctx.links.values.reduce(0) { $0 + Int64($1.bytes) }
            p.audiosInWindow = plan.items.count; p.audiosOutsideWindow = plan.outside; p.audiosIncoherent = ctx.incoherent
            p.audiosToCopy = plan.toCopy; p.audiosToCopyBytes = plan.needed; p.unfinishedDictations = ctx.orphans
            p.freeBytes = freeSpace.availableBytes(at: paths.root)
            do { try DiskGuard.check(neededBytes: plan.needed, free: p.freeBytes) } catch DiskError.insufficient(let m) { p.diskEnough = false; p.diskMissingBytes = m }
            return p
        }
    }

    // MARK: traer

    public func run(_ options: ImportOptions) throws -> ImportReport {
        let report: ImportReport = try withContext { ctx in
            var rep = ImportReport()
            rep.stableCopyAttempts = ctx.attempts
            let settings = liveSettings ?? SettingsController(url: paths.settings)
            if options.dictionary { importDictionary(ctx, settings, &rep) }
            if options.cleanupPrompt { importCleanupPrompt(ctx, settings, &rep) }
            if options.history { importHistory(ctx, &rep) }
            if options.audios {
                if case .failed = rep.history { rep.audios = .skipped("history-failed") } else { importAudios(ctx, &rep) }
            }
            return rep
        }
        let log = Log(category: .storage, directory: paths.logs)
        log.info("import.done", ["dictionary": .code(report.dictionary.code), "cleanup": .code(report.cleanupPrompt.code),
                                 "history": .code(report.history.code), "audios": .code(report.audios.code),
                                 "rows": .int(report.historyInserted), "replacements": .int(report.addedReplacements),
                                 "vocabulary": .int(report.addedVocabulary), "audiosCopied": .int(report.audiosCopied)])
        return report
    }

    private func importDictionary(_ ctx: Context, _ settings: SettingsController, _ rep: inout ImportReport) {
        guard !ctx.settings.replacements.isEmpty || !ctx.settings.vocabulary.isEmpty else { rep.dictionary = .skipped("nothing-to-bring"); return }
        var applied = DictionaryImport.merge(into: settings.settings, sources: [ctx.settings]).report
        do {
            if applied.addedReplacements + applied.addedVocabulary > 0 {
                try settings.update { s in let r = DictionaryImport.merge(into: s, sources: [ctx.settings]); s = r.settings; applied = r.report }
            }
        } catch { rep.dictionary = .failed("settings-write"); return }
        rep.addedReplacements = applied.addedReplacements; rep.skippedReplacements = applied.skippedReplacements
        rep.replacementConflicts = applied.conflicts
        rep.addedVocabulary = applied.addedVocabulary; rep.skippedVocabulary = applied.skippedVocabulary
        rep.dictionary = .done
    }

    /// La instrucción de limpieza de WhisperMax se **ofrece**, no se activa: se guarda aparte y `mode.cleanupPrompt` no se toca.
    private func importCleanupPrompt(_ ctx: Context, _ settings: SettingsController, _ rep: inout ImportReport) {
        let prompt = ctx.settings.cleanupPrompt
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { rep.cleanupPrompt = .skipped("nothing-to-bring"); return }
        guard settings.settings.importedCleanupPrompt == nil else { rep.cleanupPrompt = .skipped("destination-has-one"); return }
        do { try settings.update { $0.importedCleanupPrompt = prompt } } catch { rep.cleanupPrompt = .failed("settings-write"); return }
        rep.cleanupPromptSaved = true; rep.cleanupPrompt = .done
    }

    private func openStore() throws -> HistoryStore { try liveHistory ?? HistoryStore(url: paths.history, reserveBytes: 0) }

    /// El historial entra en **una transacción**, con un respaldo antes si el destino ya tenía filas. Una fila que ya está (mismo `id`) no se toca.
    private func importHistory(_ ctx: Context, _ rep: inout ImportReport) {
        guard !ctx.rows.isEmpty else { rep.history = .skipped("nothing-to-bring"); return }
        let fm = FileManager.default
        var backup: URL?
        do {
            let store = try openStore()
            let existing = Dictionary(try store.fetch(ids: ctx.rows.map(\.id)).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var toInsert: [RawRecording] = []
            for var row in ctx.rows {
                if let e = existing[row.id] {
                    rep.historyAlreadyThere += 1
                    if e.rawResult != row.rawResult || e.result != row.result || e.llmResult != row.llmResult { rep.historyKeptDifferent += 1 }
                    continue
                }
                if let f = ctx.links[row.id] { row.durationMs = Int(f.wavMs.rounded()); rep.durationsCorrected += 1 } else { rep.durationsKept += 1 }
                toInsert.append(row)
            }
            guard !toInsert.isEmpty else { rep.history = .done; return }
            if try store.count() > 0 {
                let dir = paths.root.appendingPathComponent("respaldos", isDirectory: true)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let stamp = DateFormatter(); stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.timeZone = TimeZone(identifier: "UTC"); stamp.dateFormat = "yyyyMMdd-HHmmss"
                backup = dir.appendingPathComponent("history-antes-importar-\(stamp.string(from: now())).sqlite")
                try store.backup(to: backup!)
                rep.backedUp = true
            }
            let r = try store.insertMigrated(toInsert)
            rep.historyInserted = r.inserted
            rep.history = .done
        } catch {
            if let b = backup { try? fm.removeItem(at: b) }
            rep = rep.resettingHistory()
            rep.history = .failed("history-write")
        }
    }

    // MARK: audios

    struct AudioPlan {
        var items: [(id: String, folder: AudioFolder, sourceRoot: URL, label: String)] = []
        var outside = 0, toCopy = 0
        var needed: Int64 = 0
    }

    /// Qué audios entrarían: los de filas conocidas y **dentro del plazo de retención** del destino (el barrido borra por la antigüedad de la fila).
    private func audioPlan(_ ctx: Context, retention: AudioRetention, known: Set<String>) -> AudioPlan {
        let cutoffMs: Int? = retention.days.map { Int(now().timeIntervalSince1970 * 1000) - $0 * 86_400_000 }
        var plan = AudioPlan()
        for (id, f) in ctx.links.sorted(by: { $0.value.folderMs < $1.value.folderMs }) {
            guard known.contains(id) else { continue }
            if let cutoff = cutoffMs, let created = ctx.createdMs[id], created < cutoff { plan.outside += 1; continue }
            plan.items.append((id, f, origin, "origen"))
            if !FileManager.default.fileExists(atPath: paths.root.appendingPathComponent(AudioMigration.relativePath(folderMs: f.folderMs)).path) {
                plan.toCopy += 1; plan.needed += Int64(f.bytes)
            }
        }
        return plan
    }

    /// Antes del primer byte se mide el disco con el margen de siempre; si no cabe, no se copia nada. Después, todo o nada.
    private func importAudios(_ ctx: Context, _ rep: inout ImportReport) {
        do {
            let store = try openStore()
            let retention = SettingsStore.load(from: paths.settings).settings.audioRetention
            let plan = audioPlan(ctx, retention: retention, known: try store.ids(filter: .all))
            rep.audiosOutsideWindow = plan.outside; rep.audiosIncoherent = ctx.incoherent
            rep.audiosRowsMissing = ctx.links.count - plan.items.count - plan.outside
            guard !plan.items.isEmpty else { rep.audios = .skipped("nothing-to-bring"); return }
            do { try DiskGuard.check(neededBytes: plan.needed, free: freeSpace.availableBytes(at: paths.root)) }
            catch DiskError.insufficient(let m) { rep.audiosMissingBytes = m; rep.audios = .rejected("disk-short"); return }
            var out = AudioCopyReport()
            try AudioMigration.copyItems(plan.items, destination: paths.root, store: store, into: &out, beforeCopy: hooks.beforeAudioCopy)
            rep.audiosCopied = out.copied; rep.audiosAlreadyThere = out.alreadyThere; rep.audiosBytes = out.bytes
            rep.audiosLinkedRows = out.linkedRows; rep.audiosMismatched = out.mismatches.count
            rep.audios = .done
        } catch { rep.audios = .failed("audio-copy") }
    }
}

private extension ImportReport {
    /// Si el historial falla a medias, sus cifras no valen: la parte no entró.
    func resettingHistory() -> ImportReport {
        var r = self
        r.historyInserted = 0; r.historyAlreadyThere = 0; r.historyKeptDifferent = 0; r.durationsCorrected = 0; r.durationsKept = 0; r.backedUp = false
        return r
    }
}
