import AppKit
import SkyWhisperCore
import SkyWhisperInstall

/// Une el importador con la app: de dónde salen la carpeta y las instancias vivas, y qué pasa al terminar.
enum ImportRuntime {
    static func folderExists(_ url: URL = WhisperMaxGuard.folder) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    /// El importador con las instancias que la app ya tiene abiertas: nunca dos escritores sobre la misma base o el mismo `settings.json`.
    static func importer(app: AppModel) -> WhisperMaxImporter {
        WhisperMaxImporter(destination: app.paths, settings: app.settings, history: app.history)
    }

    /// ¿Está WhisperMax abierta? Se mira por el nombre de la app en marcha; no se lee nada de ella.
    static func isWhisperMaxRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.localizedName == "WhisperMax" || $0.bundleURL?.lastPathComponent == "WhisperMax.app" }
    }

    static func makeModel(app: AppModel) -> ImportModel {
        ImportModel(folderExists: { folderExists() },
                    inspect: { try importer(app: app).inspect() },
                    run: { try importer(app: app).run($0) },
                    isWhisperMaxRunning: { isWhisperMaxRunning() },
                    sharesKey: { app.settings.settings.hotkey == .rightCommand },
                    afterBringing: { app.settings.reload(); app.reloadLatest() },     // por si algo escribió fuera de las instancias vivas
                    work: DispatchQueue.global(qos: .userInitiated))
    }
}
