import Foundation

/// Cómo se ve en disco la carpeta de un modelo: los archivos, la marca `.completo` y los parciales de `.descargas/`.
public struct ModelLayout: Sendable {
    public let root: URL           // …/Models/<id>
    public init(root: URL) { self.root = root }

    public var downloads: URL { root.appendingPathComponent(".descargas", isDirectory: true) }
    public var marker: URL { root.appendingPathComponent(".completo") }
    public func finalURL(_ f: ModelFile) -> URL { root.appendingPathComponent(f.ruta) }
    public func partialURL(_ f: ModelFile) -> URL { downloads.appendingPathComponent(Self.flatName(f.ruta) + ".parcial") }
    public func partialMetaURL(_ f: ModelFile) -> URL { downloads.appendingPathComponent(Self.flatName(f.ruta) + ".parcial.json") }
    static func flatName(_ ruta: String) -> String { ruta.replacingOccurrences(of: "/", with: "__") }

    /// ¿Está el archivo final, entero? Solo se renombra a su sitio después de comprobar la huella: el tamaño basta aquí.
    public func hasFile(_ f: ModelFile) -> Bool {
        let a = try? FileManager.default.attributesOfItem(atPath: finalURL(f).path)
        return (a?[.size] as? NSNumber)?.int64Value == f.bytes
    }

    /// Completo = todos sus archivos con el tamaño del manifiesto. Cubre también los modelos que ya estaban puestos a mano.
    public func isComplete(_ spec: ModelSpec) -> Bool { spec.archivos.allSatisfy(hasFile) }

    /// Lo que falta por bajar de este modelo, contando lo ya confirmado en los parciales.
    public func missingBytes(_ spec: ModelSpec) -> Int64 {
        spec.archivos.reduce(into: Int64(0)) { sum, f in
            if hasFile(f) { return }
            sum += f.bytes - min(f.bytes, PartialMeta.read(partialMetaURL(f))?.confirmed ?? 0)
        }
    }

    /// Quita solo lo descargado a medias.
    public func removePartials() { try? FileManager.default.removeItem(at: downloads) }
}

/// Estado de los dos modelos en una carpeta de datos.
public struct InstallProbe: Sendable {
    public let manifest: ModelManifest
    public let modelsRoot: URL
    public init(manifest: ModelManifest, modelsRoot: URL) { self.manifest = manifest; self.modelsRoot = modelsRoot }
    public func layout(_ id: String) -> ModelLayout { ModelLayout(root: modelsRoot.appendingPathComponent(id, isDirectory: true)) }
    public func isComplete(_ id: String) -> Bool { manifest.model(id).map { layout(id).isComplete($0) } ?? false }
    public var voiceReady: Bool { isComplete(ModelID.voice) }
    public var cleanupReady: Bool { isComplete(ModelID.cleanup) }
}

/// Decide si se abre la bienvenida (enganche H2). Función pura: no escribe nada en disco.
public enum WelcomeDecision {
    public static func shouldShow(voiceReady: Bool, saved: InstallState?) -> Bool {
        if !voiceReady { return true }                      // sin voz no se puede dictar: bienvenida (también si ya se hizo y se quitaron los modelos)
        guard let saved else { return false }               // con voz y sin install.json: una instalación de siempre, no hay nada que enseñar
        switch saved.bienvenida {
        case .done: return false
        case .pending, .step: return true                   // se quedó a medias (por ejemplo, la voz ya está y la limpieza sigue bajando)
        }
    }

    /// Paso donde se reanuda: el guardado, o el primero.
    public static func resumeStep(saved: InstallState?, voiceReady: Bool) -> Int {
        if case .step(let n)? = saved?.bienvenida { return n }
        if case .done? = saved?.bienvenida { return 2 }     // reabierta por falta de modelos: va a la descarga
        return 1
    }
}
