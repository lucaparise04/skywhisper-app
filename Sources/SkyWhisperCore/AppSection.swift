import Foundation

/// Los seis apartados de la ventana principal, en el orden de la barra lateral. Dos grupos sin título: los cuatro primeros y
/// los dos últimos. El nombre visible (de la tabla `Section`, en el idioma de la interfaz) y el símbolo viven aquí para que la barra, el menú del rayo y las pruebas lean lo mismo.
public enum AppSection: String, CaseIterable, Identifiable, Sendable {
    case home, library, dictionary, style, settings, logs

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .home: return L("section.home")
        case .library: return L("section.library")
        case .dictionary: return L("section.dictionary")
        case .style: return L("section.style")
        case .settings: return L("section.settings")
        case .logs: return L("section.logs")
        }
    }

    /// Nombre de SF Symbol (todos existen en macOS 14).
    public var symbol: String {
        switch self {
        case .home: return "house"
        case .library: return "books.vertical"
        case .dictionary: return "character.book.closed"
        case .style: return "textformat"
        case .settings: return "gearshape"
        case .logs: return "list.bullet.rectangle"
        }
    }

    /// Los grupos de la barra lateral, separados 14 pt.
    public static let groups: [[AppSection]] = [[.home, .library, .dictionary, .style], [.settings, .logs]]
}
