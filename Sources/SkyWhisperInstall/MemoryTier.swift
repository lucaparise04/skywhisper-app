import Foundation

/// Nivel según la memoria del Mac (plano, decisión 4): «Ligero» baja y enciende solo la voz y limpia por reglas;
/// «Completo» baja también la limpieza local. Medido: voz sola 2,2 GB; voz y limpieza 4,4 GB.
public enum MemoryTier: String, Codable, Equatable, Sendable {
    case ligero, completo

    /// Hasta este tamaño (inclusive) el Mac es «Ligero».
    public static let ligeroHasta: UInt64 = 8 * 1024 * 1024 * 1024

    public static func tier(physicalMemory: UInt64) -> MemoryTier {
        physicalMemory <= ligeroHasta ? .ligero : .completo
    }
    public static var current: MemoryTier { tier(physicalMemory: ProcessInfo.processInfo.physicalMemory) }
}
