import Foundation
import SkyWhisperCore

public extension StatusMenuSpec {
    static let welcomeTitle = "Primeros pasos…"
    static let updatesTitle = "Buscar actualizaciones"

    /// Añade «Primeros pasos…» (siempre) y «Buscar actualizaciones» (solo si existe la dirección de la página de versiones)
    /// justo detrás de «Abrir carpeta de datos». Va fuera de `make` para no pisar a quien cambie el resto del menú.
    func withInstallEntries(updatesAvailable: Bool = UpdatesLink.isAvailable) -> StatusMenuSpec {
        var out = self
        guard let i = out.items.firstIndex(where: { $0.action == .openDataFolder }) else { return self }
        var extra = [Item(Self.welcomeTitle, .openWelcome)]
        if updatesAvailable { extra.append(Item(Self.updatesTitle, .checkUpdates)) }
        out.items.insert(contentsOf: extra, at: i + 1)
        return out
    }
}
