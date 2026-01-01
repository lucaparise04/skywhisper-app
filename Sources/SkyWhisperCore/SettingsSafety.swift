import Foundation
// i18n:no-archivo errores internos de escritura atómica: no salen en pantalla

/// Lo que protege `settings.json`: escritura atómica sin restos, copias de lo ilegible, copia buena diaria,
/// recuperación y la transacción «cerrojo → releer → aplicar el cambio → escribir».
public enum SettingsFiles {
    public static let keepGoodCopies = 7

    // MARK: nombres

    static func asideURL(_ url: URL) -> URL { url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".ilegible") }
    static func lockURL(_ url: URL) -> URL { url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".lock") }
    static let goodPrefix = ".bueno-"
    static func goodURL(_ url: URL, day: String) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + goodPrefix + day)
    }

    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = pattern; return f
    }
    static func day(_ d: Date) -> String { formatter("yyyy-MM-dd").string(from: d) }
    static func stamp(_ d: Date) -> String { formatter("yyyyMMdd-HHmmss").string(from: d) }

    // MARK: escritura atómica (M7: no queda ningún `.tmp` si falla)

    /// Archivo temporal con nombre propio en la misma carpeta + reemplazo. Si algo falla, el temporal se borra y el archivo bueno no se toca.
    /// El modo es 600 desde que se crea.
    static func writeAtomically(_ data: Data, to url: URL, replacing: Bool = true) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp-\(getpid())-\(UUID().uuidString.prefix(6))")
        var ok = false
        defer { if !ok { try? FileManager.default.removeItem(at: tmp) } }
        guard FileManager.default.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "no se pudo escribir el archivo temporal (¿disco lleno?)"])
        }
        // `createFile` no dice por qué falla ni si escribió todo: se comprueba que el tamaño sea el esperado.
        let written = (try? FileManager.default.attributesOfItem(atPath: tmp.path)[.size] as? Int) ?? -1
        guard written == data.count else {
            throw CocoaError(.fileWriteOutOfSpace, userInfo: [NSLocalizedDescriptionKey: "el archivo temporal quedó incompleto (¿disco lleno?)"])
        }
        if FileManager.default.fileExists(atPath: url.path) { _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp) }
        else { try FileManager.default.moveItem(at: tmp, to: url) }
        ok = true
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        // Restos de versiones anteriores (`.settings.json.tmp`): nadie más escribe mientras se tiene el cerrojo.
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(".\(url.lastPathComponent).tmp"))
    }

    // MARK: lo ilegible (I8)

    /// Guarda lo que no se pudo leer. `…ilegible` es siempre la última; la anterior pasa a `…ilegible-<fecha>` (la de cuando se guardó): ninguna
    /// se pisa. Devuelve el nombre de la copia, o `nil` si no se pudo escribir.
    @discardableResult
    static func setAsideUnreadable(_ data: Data, for url: URL) -> String? {
        let latest = asideURL(url)
        let fm = FileManager.default
        if fm.fileExists(atPath: latest.path) {
            if let prev = try? Data(contentsOf: latest), prev == data { return latest.lastPathComponent }      // esta rotura ya está guardada
            let when = ((try? fm.attributesOfItem(atPath: latest.path)[.modificationDate]) as? Date) ?? Date()
            var dated = latest.deletingLastPathComponent().appendingPathComponent(latest.lastPathComponent + "-" + stamp(when))
            var n = 2
            while fm.fileExists(atPath: dated.path) {
                dated = latest.deletingLastPathComponent().appendingPathComponent(latest.lastPathComponent + "-" + stamp(when) + "-\(n)"); n += 1
            }
            do { try fm.moveItem(at: latest, to: dated) } catch { return nil }       // sin sitio donde dejar la anterior: no se pisa
        }
        do { try writeAtomically(data, to: latest, replacing: false) } catch { return nil }
        return latest.lastPathComponent
    }

    // MARK: copia buena diaria

    /// Copias buenas, de la más nueva a la más vieja.
    static func goodCopies(of url: URL) -> [URL] {
        let dir = url.deletingLastPathComponent()
        let prefix = url.lastPathComponent + goodPrefix
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix(prefix) }.sorted(by: >)
        return names.map { dir.appendingPathComponent($0) }
    }

    /// Tras cada escritura buena: la copia de hoy pasa a ser el archivo recién escrito (la última versión buena del día) y solo se
    /// guardan las `keepGoodCopies` últimas. Mejor esfuerzo: si no hay sitio, no impide guardar el ajuste.
    static func refreshGoodCopy(_ data: Data, for url: URL, now: Date) {
        try? writeAtomically(data, to: goodURL(url, day: day(now)), replacing: true)
        for old in goodCopies(of: url).dropFirst(keepGoodCopies) { try? FileManager.default.removeItem(at: old) }
    }

    /// La copia buena más nueva que se entienda (JSON válido), con su fecha.
    static func newestGoodCopy(of url: URL) -> (settings: Settings, day: String, data: Data)? {
        for c in goodCopies(of: url) {
            guard let data = try? Data(contentsOf: c), !SettingsStore.parse(data).issues.contains(.unreadable) else { continue }
            return (SettingsStore.parse(data, assignMissingIds: true).settings, String(c.lastPathComponent.dropFirst(url.lastPathComponent.count + goodPrefix.count)), data)
        }
        return nil
    }

    // MARK: transacción

    public struct Outcome {
        public var settings: Settings
        public var issues: [SettingsIssue]
        /// El archivo existía y no se pudo leer (se apartó una copia).
        public var foundUnreadable = false
        /// Nombre de la copia apartada (`nil` si no se pudo guardar o no hizo falta).
        public var unreadableCopy: String?
        public var wrote = false
    }

    private static func isAssigned(_ i: SettingsIssue) -> Bool { if case .replacementIdAssigned = i { return true } else { return false } }

    /// Cerrojo → releer el archivo → aplicar `change` sobre lo que HAY en disco (no sobre lo que se leyó al arrancar) → escribir → copia buena.
    /// Si otro proceso cambió algo mientras tanto, su cambio sobrevive (I9). Si el archivo no se lee, se aparta una copia y se parte de `live`.
    static func transact(url: URL, live: Settings, now: Date, change: (inout Settings) -> Void) throws -> Outcome {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = try FileLock.acquire(lockURL(url))
        defer { lock.release() }

        var base = live
        var out = Outcome(settings: live, issues: [])
        var existing: [String: Any] = [:]
        let fileExists = FileManager.default.fileExists(atPath: url.path)
        var readable = true
        if let data = try? Data(contentsOf: url) {
            if let any = try? JSONSerialization.jsonObject(with: data), let root = any as? [String: Any] {
                existing = root
                let load = SettingsStore.parse(data, assignMissingIds: true)
                base = load.settings; out.issues = load.issues
            } else {
                readable = false; out.foundUnreadable = true; out.issues = [.unreadable]
                out.unreadableCopy = setAsideUnreadable(data, for: url)
            }
        } else if fileExists { readable = false; out.foundUnreadable = true; out.issues = [.unreadable] }

        var next = base
        change(&next)
        for i in next.replacements.indices where next.replacements[i].id.isEmpty { next.replacements[i].id = UUID().uuidString }
        out.settings = next
        if next == base, readable, fileExists, !out.issues.contains(where: isAssigned) { return out }
        let data = try SettingsStore.mergedData(for: next, existing: existing)
        try writeAtomically(data, to: url, replacing: true)
        refreshGoodCopy(data, for: url, now: now)
        out.issues.removeAll(where: isAssigned)        // lo escrito ya lleva `id` en todas las sustituciones
        out.wrote = true
        return out
    }

    // MARK: recuperación al arrancar (I8)

    public struct Recovery: Equatable, Sendable {
        /// Fecha (AAAA-MM-DD) de la copia buena que se recuperó; `nil` = no había ninguna y se parte de los valores de fábrica.
        public var goodCopyDay: String?
        /// Nombre de la copia del archivo ilegible; `nil` = no se pudo guardar.
        public var unreadableCopy: String?
    }

    /// El archivo existe y no se lee: se aparta una copia fechada y se recupera la última copia buena (que se vuelve a escribir en su sitio).
    /// Devuelve los ajustes vivos y qué pasó. Nunca borra nada.
    static func recoverUnreadable(url: URL, data: Data, now: Date) -> (settings: Settings, recovery: Recovery) {
        let lock = try? FileLock.acquire(lockURL(url))
        defer { lock?.release() }
        let name = setAsideUnreadable(data, for: url)
        if let good = newestGoodCopy(of: url) {
            try? writeAtomically(good.data, to: url, replacing: true)
            return (good.settings, Recovery(goodCopyDay: good.day, unreadableCopy: name))
        }
        return (Settings(), Recovery(goodCopyDay: nil, unreadableCopy: name))
    }
}

extension SettingsStore {
    /// Los bytes que se escriben: lo que este código conoce, mezclado con lo desconocido que ya había en el archivo.
    static func mergedData(for settings: Settings, existing: [String: Any]) throws -> Data {
        let merged = merge(existing: existing, with: knownObject(for: settings))
        return try JSONSerialization.data(withJSONObject: merged, options: [.prettyPrinted, .sortedKeys])
    }
}
