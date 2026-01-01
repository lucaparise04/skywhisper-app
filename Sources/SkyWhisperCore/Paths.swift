import Foundation

/// Rutas de datos. Inyectable: las pruebas usan carpetas temporales.
/// La app instalada usa `SkyWhisper/`; la de desarrollo, `SkyWhisper-dev/`.
public struct AppPaths: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }

    public static func applicationSupport(dev: Bool) -> AppPaths {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return AppPaths(root: base.appendingPathComponent(dev ? "SkyWhisper-dev" : "SkyWhisper", isDirectory: true))
    }

    public var settings: URL { root.appendingPathComponent("settings.json") }
    public var history: URL { root.appendingPathComponent("history.sqlite") }
    public var recordings: URL { root.appendingPathComponent("recordings", isDirectory: true) }
    public var models: URL { root.appendingPathComponent("Models", isDirectory: true) }   // i18n:no nombre de una carpeta del disco, no sale en pantalla
    public var engineDir: URL { root.appendingPathComponent("engine", isDirectory: true) }
    /// El motor del paquete (`Contents/Resources/Engine/python`) si existe; si no, el de desarrollo (`engine/venv`), como siempre.
    public var enginePython: URL {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Engine/python/bin/python3.12"),
           FileManager.default.isExecutableFile(atPath: bundled.path) { return bundled }
        return engineDir.appendingPathComponent("venv/bin/python")
    }
    public var logs: URL { root.appendingPathComponent("logs", isDirectory: true) }
    public var measureLock: URL { root.appendingPathComponent("medida.lock") }
    public var whisperModel: URL { models.appendingPathComponent("whisper-large-v3-turbo", isDirectory: true) }
    public var cleanModel: URL { models.appendingPathComponent("qwen3-4b-instruct-2507-4bit", isDirectory: true) }

    /// Crea la carpeta de datos con modo 700 (los archivos de dentro van en 600).
    public func ensureDirectories() throws {
        let fm = FileManager.default
        for dir in [root, recordings, models, logs] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        }
    }
}
