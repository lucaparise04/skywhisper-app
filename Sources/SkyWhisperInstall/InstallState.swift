import Foundation

/// Dónde va la bienvenida: no empezada, en un paso o terminada.
public enum WelcomeProgress: Codable, Equatable, Sendable {
    case pending
    case step(Int)
    case done

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        if s == "pendiente" { self = .pending }
        else if s == "hecha" { self = .done }
        else if s.hasPrefix("paso "), let n = Int(s.dropFirst(5)), (1...6).contains(n) { self = .step(n) }
        else { self = .pending }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .pending: try c.encode("pendiente")
        case .done: try c.encode("hecha")
        case .step(let n): try c.encode("paso \(n)")
        }
    }
}

public struct ModelRecord: Codable, Equatable, Sendable {
    public var revision: String
    public var estado: String           // "pendiente" | "descargando" | "listo"
    public init(revision: String, estado: String) { self.revision = revision; self.estado = estado }
}

/// `install.json`: sin datos personales; solo en qué punto de la bienvenida va la persona, el nivel y el estado de cada modelo.
public struct InstallState: Codable, Equatable, Sendable {
    public static let currentSchema = 1
    public var schemaVersion: Int = InstallState.currentSchema
    public var bienvenida: WelcomeProgress = .pending
    public var nivel: MemoryTier = .completo
    public var modelos: [String: ModelRecord] = [:]
    public init() {}
}

public enum InstallStateStore {
    public static func load(url: URL) -> InstallState? {
        guard let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(InstallState.self, from: d) else { return nil }
        return s
    }

    /// Escritura atómica (archivo temporal y renombrado), modo 600.
    public static func save(_ state: InstallState, to url: URL) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(state)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let tmp = url.appendingPathExtension("tmp")
        try data.write(to: tmp, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
    }
}
