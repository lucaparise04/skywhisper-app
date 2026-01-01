import Foundation

/// En la copia pública no hay órdenes de taller: la app arranca siempre por su camino normal.
enum TallerCommands {
    static func run(_ args: [String]) -> Int32? { nil }
}
