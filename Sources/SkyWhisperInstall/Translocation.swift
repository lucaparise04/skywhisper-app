import Foundation

/// macOS ejecuta desde una ruta aleatoria de solo lectura una app que trae cuarentena y no se ha movido por el Finder.
/// La app lo detecta y pide moverla a Aplicaciones; nunca intenta quitarse la cuarentena ella sola.
public enum Translocation {
    public static func isTranslocated(bundlePath: String) -> Bool { bundlePath.contains("/AppTranslocation/") }
    public static func isTranslocated(bundle: Bundle = .main) -> Bool { isTranslocated(bundlePath: bundle.bundlePath) }
}
