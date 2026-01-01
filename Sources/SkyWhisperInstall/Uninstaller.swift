import Foundation
import SQLite3
import SkyWhisperCore

/// Qué se quita (la lista que enseña el diálogo antes de quitar nada).
public enum UninstallKind: String, CaseIterable, Sendable { case models, dictations, data, preferences, caches, loginItem, app }

public struct UninstallItem: Equatable, Sendable {
    public let kind: UninstallKind
    public let paths: [URL]
    public let bytes: Int64
    /// ¿Hay algo que quitar de verdad? (el arranque al encender cuenta aunque no tenga rutas).
    public let present: Bool
}

public struct UninstallPlan: Equatable, Sendable {
    public let items: [UninstallItem]
    /// Lo que se conserva por la casilla «conservar mis dictados» (historial y audio).
    public let keptBytes: Int64
    public let keepDictations: Bool
    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    public func item(_ k: UninstallKind) -> UninstallItem? { items.first { $0.kind == k } }
    public var allPaths: [URL] { items.flatMap(\.paths) }
}

public enum UninstallMode: Equatable, Sendable {
    case modelsOnly
    case everything(keepDictations: Bool)
}

/// Qué hacer con los permisos de privacidad. Quitarlos de verdad solo se puede con `tccutil` y solo con el identificador de la app;
/// en pruebas se usa `.simulate` (escribe el comando exacto y no lo ejecuta).
public enum PermissionReset: Equatable, Sendable { case skip, simulate, run }

/// Todo lo que el desinstalador necesita saber del entorno, inyectable (las pruebas y la casa de prueba lo cambian).
public struct UninstallEnvironment: Sendable {
    public var home: URL
    public var dataRoot: URL
    public var bundleID: String
    /// La app que va a la Papelera (nil = no se mueve ninguna).
    public var appBundle: URL?
    /// nil = la Papelera del sistema; una carpeta = la «Papelera» de una casa de prueba.
    public var trashDirectory: URL?
    /// Casa de prueba: si existe, TODA ruta tiene que caer dentro. `requireHouse` la hace obligatoria (copias de desarrollo y de pruebas).
    public var house: URL?
    public var requireHouse: Bool

    public init(home: URL, dataRoot: URL, bundleID: String, appBundle: URL? = nil, trashDirectory: URL? = nil, house: URL? = nil, requireHouse: Bool = false) {
        self.home = home; self.dataRoot = dataRoot; self.bundleID = bundleID; self.appBundle = appBundle
        self.trashDirectory = trashDirectory; self.house = house; self.requireHouse = requireHouse
    }
}

public struct UninstallResult: Equatable, Sendable {
    public var removedBytes: Int64 = 0
    public var removedCount = 0
    /// Rutas relativas a la carpeta del usuario (sin datos personales: solo nombres de archivo de la app).
    public var removed: [String] = []
    public var kept: [String] = []
    public var failed: [String] = []
    public var loginItemRemoved = false
    public var appTrashedTo: String?
    public var appTrashFailed: String?
    /// El comando de permisos, tal cual (se ejecutó o solo se escribió, según `PermissionReset`).
    public var permissionsCommand: String?
    public var permissionsRan = false
    public var ok: Bool { failed.isEmpty }
}

/// «Desinstalar SkyWhisper…»: quita lo que la app dejó en la carpeta del usuario. Nunca toca otra cosa: cada ruta se verifica antes (`UninstallGuard`).
public final class Uninstaller {
    public let env: UninstallEnvironment
    private let loginItem: LoginItemService?
    private let clearDefaults: (String) -> Void
    private let fm = FileManager.default

    public init(env: UninstallEnvironment, loginItem: LoginItemService? = nil,
                clearDefaults: @escaping (String) -> Void = { UserDefaults.standard.removePersistentDomain(forName: $0) }) {
        self.env = env; self.loginItem = loginItem; self.clearDefaults = clearDefaults
    }

    // MARK: la lista

    private func lib(_ rel: String) -> URL { env.home.appendingPathComponent("Library/" + rel) }
    private func data(_ name: String) -> URL { env.dataRoot.appendingPathComponent(name) }

    static let historyNames = ["history.sqlite", "history.sqlite-wal", "history.sqlite-shm"]

    /// Cachés, estado guardado y restos que macOS crea por identificador de app.
    func cachePaths() -> [URL] {
        let id = env.bundleID
        return [lib("Caches/" + id), lib("HTTPStorages/" + id), lib("HTTPStorages/" + id + ".binarycookies"), lib("WebKit/" + id),
                lib("Saved Application State/" + id + ".savedState"), lib("Application Scripts/" + id), lib("Logs/SkyWhisper")]
            + crashReports()
    }

    /// Informes de cierre inesperado de la app (`SkyWhisper-2026-…ips`); nunca los de otra app ni los de la copia de desarrollo.
    func crashReports() -> [URL] {
        let dir = lib("Logs/DiagnosticReports")
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let isDev = env.bundleID.hasSuffix(".dev"), prefix = isDev ? "SkyWhisper-dev" : "SkyWhisper"
        return names.filter { n in
            guard n.hasPrefix(prefix), n.hasSuffix(".ips") || n.hasSuffix(".crash") else { return false }
            let rest = n.dropFirst(prefix.count)
            guard let c = rest.first, c == "-" || c == "_", let d = rest.dropFirst().first, d.isNumber else { return false }
            return true
        }.map { dir.appendingPathComponent($0) }
    }

    func existing(_ urls: [URL]) -> [URL] { urls.filter { (try? $0.checkResourceIsReachable()) == true || fm.fileExists(atPath: $0.path) || isDanglingLink($0) } }
    private func isDanglingLink(_ u: URL) -> Bool { (try? fm.destinationOfSymbolicLink(atPath: u.path)) != nil }

    /// Tamaño lógico de un archivo o de todo lo que cuelga de una carpeta (no sigue enlaces).
    public static func size(of url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue { return ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0 }
        var total: Int64 = 0
        let en = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [])
        while let f = en?.nextObject() as? URL {
            if let v = try? f.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), v.isRegularFile == true { total += Int64(v.fileSize ?? 0) }
        }
        return total
    }

    private func dataOthers() -> [URL] {
        let skip = Set(["Models", "recordings"] + Self.historyNames)
        let names = (try? fm.contentsOfDirectory(atPath: env.dataRoot.path)) ?? []
        return names.filter { !skip.contains($0) }.sorted().map { data($0) }
    }

    /// La lista de lo que se quita con su tamaño. No escribe nada.
    public func plan(keepDictations: Bool) -> UninstallPlan {
        func item(_ k: UninstallKind, _ urls: [URL], present: Bool? = nil) -> UninstallItem {
            let e = existing(urls)
            return UninstallItem(kind: k, paths: e, bytes: e.reduce(0) { $0 + Self.size(of: $1) }, present: present ?? !e.isEmpty)
        }
        let history = Self.historyNames.map(data) + [data("recordings")]
        var items = [item(.models, [data("Models")])]
        items.append(item(.dictations, keepDictations ? [] : history))
        // Con «conservar», lo de la base en WAL se limpia aparte (se vuelca antes); aquí solo cuenta lo demás de la carpeta de datos.
        var dataPaths = dataOthers()
        if keepDictations { dataPaths += [data("history.sqlite-wal"), data("history.sqlite-shm")] }
        items.append(item(.data, dataPaths))
        items.append(item(.preferences, [lib("Preferences/" + env.bundleID + ".plist")]))
        items.append(item(.caches, cachePaths()))
        let loginOn = loginItem.map { $0.status != .notRegistered && $0.status != .notFound } ?? false
        items.append(UninstallItem(kind: .loginItem, paths: [], bytes: 0, present: loginOn))
        if let app = env.appBundle { items.append(item(.app, [app])) }
        let kept = keepDictations ? existing(Array(history.prefix(1)) + [data("recordings")]).reduce(0) { $0 + Self.size(of: $1) } : 0
        return UninstallPlan(items: items, keptBytes: kept, keepDictations: keepDictations)
    }

    // MARK: quitar

    /// Quita lo que dice `mode`. Se niega (y no borra NADA) si una ruta no pasa la comprobación. Lo que falla se anota y se sigue con lo demás.
    @discardableResult
    public func run(mode: UninstallMode, permissions: PermissionReset = .skip) throws -> UninstallResult {
        let keep: Bool; if case .everything(let k) = mode { keep = k } else { keep = true }
        let full = plan(keepDictations: keep)
        var targets: [UninstallItem]
        switch mode {
        case .modelsOnly: targets = full.items.filter { $0.kind == .models }
        case .everything: targets = full.items.filter { $0.kind != .app && $0.kind != .loginItem }
        }
        // 1 · comprobar TODO antes de escribir nada
        var toCheck = targets.flatMap(\.paths)
        if case .everything = mode { toCheck.append(env.dataRoot); if let t = env.trashDirectory { toCheck.append(t) } }
        try UninstallGuard.verify(toCheck, home: env.home, house: env.house, requireHouse: env.requireHouse)
        if case .everything = mode, let app = env.appBundle { try verifyApp(app) }

        var result = UninstallResult()
        let rel: (URL) -> String = { u in
            let h = UninstallGuard.resolved(self.env.home).path, p = UninstallGuard.resolved(u).path
            return p.hasPrefix(h + "/") ? String(p.dropFirst(h.count + 1)) : p
        }
        // 2 · el arranque al encender
        if case .everything = mode, let li = loginItem, li.status != .notRegistered, li.status != .notFound {
            do { try li.unregister(); result.loginItemRemoved = true } catch { result.failed.append("loginItem") }
        }
        // 3 · con «conservar», la base se vuelca al archivo principal antes de quitar su `-wal` y su `-shm`
        if keep, case .everything = mode { checkpointHistory() }
        // 4 · las preferencias: primero se vacía el dominio (si no, el sistema las vuelve a escribir al cerrar la app)
        if case .everything = mode { clearDefaults(env.bundleID) }
        var skipWal = false
        if keep, case .everything = mode, (Self.size(of: data("history.sqlite-wal")) > 0) { skipWal = true }   // un volcado que no pudo: el -wal tiene datos y no se toca
        for t in targets {
            for p in t.paths {
                if skipWal && p.lastPathComponent.hasPrefix("history.sqlite-") { result.kept.append(rel(p)); continue }
                let b = Self.size(of: p)
                do { try fm.removeItem(at: p); result.removedBytes += b; result.removedCount += 1; result.removed.append(rel(p)) }
                catch { result.failed.append(rel(p)) }
            }
        }
        // 5 · la carpeta de datos, si quedó vacía (sin «conservar»)
        if case .everything(let k) = mode, !k {
            if (try? fm.contentsOfDirectory(atPath: env.dataRoot.path))?.isEmpty == true { try? fm.removeItem(at: env.dataRoot) }
        } else if case .everything = mode {
            result.kept += [data("history.sqlite"), data("recordings")].filter { fm.fileExists(atPath: $0.path) }.map(rel)
        }
        // 6 · los permisos de privacidad: solo con ese identificador
        if case .everything = mode, permissions != .skip {
            let cmd = ["/usr/bin/tccutil", "reset", "All", env.bundleID]
            result.permissionsCommand = cmd.joined(separator: " ")
            if permissions == .run {
                let p = Process(); p.executableURL = URL(fileURLWithPath: cmd[0]); p.arguments = Array(cmd.dropFirst())
                p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                if (try? p.run()) != nil { p.waitUntilExit(); result.permissionsRan = p.terminationStatus == 0 }
            }
        }
        // 7 · la app, a la Papelera (al final: es lo que está corriendo)
        if case .everything = mode, let app = env.appBundle, fm.fileExists(atPath: app.path) {
            do { result.appTrashedTo = try moveToTrash(app) } catch { result.appTrashFailed = "\(error)" }
        }
        return result
    }

    // MARK: piezas

    /// La app solo va a la Papelera si es un paquete `.app` de SkyWhisper (y, en una casa de prueba, si está dentro de ella).
    private func verifyApp(_ app: URL) throws {
        let name = app.lastPathComponent
        guard app.pathExtension == "app", name.hasPrefix("SkyWhisper"), UninstallGuard.resolved(app).pathComponents.count >= 3
        else { throw UninstallRefusal.unsafePath(app.path) }
        if env.requireHouse && env.house == nil { throw UninstallRefusal.noTestHouse }
        if let h = env.house, !UninstallGuard.isInside(app, of: h) { throw UninstallRefusal.outsideTestHouse(app.path) }
    }

    private func moveToTrash(_ app: URL) throws -> String {
        if let t = env.trashDirectory {
            try fm.createDirectory(at: t, withIntermediateDirectories: true)
            var dest = t.appendingPathComponent(app.lastPathComponent); var n = 2
            while fm.fileExists(atPath: dest.path) { dest = t.appendingPathComponent("\(app.deletingPathExtension().lastPathComponent) \(n).app"); n += 1 }
            try fm.moveItem(at: app, to: dest)
            return dest.lastPathComponent
        }
        var out: NSURL?
        try fm.trashItem(at: app, resultingItemURL: &out)
        return (out as URL?)?.lastPathComponent ?? app.lastPathComponent
    }

    /// Vuelca el `-wal` al archivo principal (TRUNCATE) para que quitar el `-wal` y el `-shm` no pierda ni una fila.
    private func checkpointHistory() {
        let path = data("history.sqlite").path
        guard fm.fileExists(atPath: path) else { return }
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { sqlite3_close(db); return }
        sqlite3_busy_timeout(db, 3000)
        // `PRAGMA` y no `sqlite3_wal_checkpoint_v2` a secas: la conexión recién abierta aún no ha leído la cabecera y daría «no es WAL» (-1) sin volcar nada.
        sqlite3_exec(db, "PRAGMA wal_checkpoint(TRUNCATE)", nil, nil, nil)
        sqlite3_close(db)
    }
}
