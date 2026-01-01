import Foundation
import SkyWhisperCore

public enum DiskError: Error, Equatable, CustomStringConvertible {
    case insufficient(missingBytes: Int64)
    public var description: String {
        switch self {
        case .insufficient(let m): return L("disk.missing", DiskGuard.gigabytesText(m))
        }
    }
}

/// Espacio libre del volumen donde se baja. Inyectable: la prueba finge el disco.
public protocol FreeSpaceProvider: Sendable {
    func availableBytes(at url: URL) -> Int64
}

public struct SystemFreeSpace: FreeSpaceProvider {
    public init() {}
    public func availableBytes(at url: URL) -> Int64 {
        // Sube hasta una carpeta que exista (la de modelos puede no estar creada todavía).
        var dir = url
        while !FileManager.default.fileExists(atPath: dir.path), dir.pathComponents.count > 1 { dir.deleteLastPathComponent() }
        let v = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        return DiskGuard.pick(important: v?.volumeAvailableCapacityForImportantUsage, plain: v.flatMap { $0.volumeAvailableCapacity }.map(Int64.init))
    }
}

/// Se dice antes del primer byte: lo que falta por bajar más un margen. Si no cabe, no se crea nada.
public enum DiskGuard {
    public static let margin: Int64 = 500_000_000

    /// En un volumen de imagen de disco (o de red) la cifra «importante» llega como 0 o nada aunque haya sitio: entonces vale la
    /// cifra simple. Con un disco de verdad lleno las dos son 0 y sigue faltando espacio.
    static func pick(important: Int64?, plain: Int64?) -> Int64 {
        if let i = important, i > 0 { return i }
        return max(plain ?? 0, 0)
    }

    public static func check(neededBytes: Int64, free: Int64, margin: Int64 = DiskGuard.margin) throws {
        let required = neededBytes + margin
        if free < required { throw DiskError.insufficient(missingBytes: required - free) }
    }

    /// «1,6 GB» / «1.6 GB»: el separador decimal es el del idioma de la interfaz.
    public static func gigabytesText(_ bytes: Int64) -> String {
        "\(L10n.decimal(Double(bytes) / 1_000_000_000)) GB"
    }
}
