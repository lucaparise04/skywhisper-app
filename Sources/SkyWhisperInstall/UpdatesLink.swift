import Foundation

/// La página de versiones: una sola constante. Mientras esté vacía, «Buscar actualizaciones» no se muestra (no se enseña un botón
/// que lleve a una página que no existe). La app no consulta la red: el navegador abre la página.
public enum UpdatesLink {
    public static let pageAddress = ""
    public static var url: URL? { pageAddress.isEmpty ? nil : URL(string: pageAddress) }
    public static var isAvailable: Bool { url != nil }
}
