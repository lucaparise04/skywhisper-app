import Foundation

/// Un archivo de un modelo, con su tamaño y su huella (SHA-256) fijados.
public struct ModelFile: Codable, Equatable, Sendable {
    public let ruta: String
    public let bytes: Int64
    public let sha256: String
    public init(ruta: String, bytes: Int64, sha256: String) { self.ruta = ruta; self.bytes = bytes; self.sha256 = sha256 }
}

/// Un modelo: de qué repositorio sale, en qué revisión exacta y qué archivos lleva.
public struct ModelSpec: Codable, Equatable, Sendable {
    public let id: String
    public let repo: String
    public let revision: String
    public let archivos: [ModelFile]
    public init(id: String, repo: String, revision: String, archivos: [ModelFile]) {
        self.id = id; self.repo = repo; self.revision = revision; self.archivos = archivos
    }
    public var totalBytes: Int64 { archivos.reduce(0) { $0 + $1.bytes } }
}

public enum ManifestError: Error, Equatable, CustomStringConvertible {
    case unreadable
    case unsupportedVersion(Int)
    case invalid(String)
    public var description: String {
        switch self {
        case .unreadable: return "El manifiesto de modelos no se puede leer."
        case .unsupportedVersion(let v): return "El manifiesto de modelos es de una versión que esta app no conoce (\(v))."
        case .invalid(let why): return "El manifiesto de modelos no es válido: \(why)."
        }
    }
}

/// `Models.json`: la lista cerrada de lo que la app puede bajar. Nada que no esté aquí, con esa huella, entra en la carpeta de modelos.
public struct ModelManifest: Codable, Equatable, Sendable {
    public static let supportedVersion = 1
    public let schemaVersion: Int
    public let origen: String
    public let modelos: [ModelSpec]

    public init(schemaVersion: Int = ModelManifest.supportedVersion, origen: String = "huggingface.co", modelos: [ModelSpec]) {
        self.schemaVersion = schemaVersion; self.origen = origen; self.modelos = modelos
    }

    /// Lee y valida. Cualquier irregularidad (versión, revisión, huella, ruta con `..`) rechaza el manifiesto entero.
    public static func decode(_ data: Data) throws -> ModelManifest {
        let m: ModelManifest
        do { m = try JSONDecoder().decode(ModelManifest.self, from: data) } catch { throw ManifestError.unreadable }
        try m.validate()
        return m
    }

    public static func load(url: URL) throws -> ModelManifest {
        guard let d = try? Data(contentsOf: url) else { throw ManifestError.unreadable }
        return try decode(d)
    }

    public func validate() throws {
        guard schemaVersion == Self.supportedVersion else { throw ManifestError.unsupportedVersion(schemaVersion) }
        guard !modelos.isEmpty else { throw ManifestError.invalid("no hay modelos") }
        var ids = Set<String>()
        for m in modelos {
            guard Self.isSafeName(m.id), ids.insert(m.id).inserted else { throw ManifestError.invalid("identificador de modelo \(m.id)") }
            guard Self.isHex(m.revision, length: 40) else { throw ManifestError.invalid("la revisión de \(m.id) no es una huella de 40 caracteres") }
            guard m.repo.split(separator: "/").count == 2, !m.repo.contains("..") else { throw ManifestError.invalid("repositorio de \(m.id)") }
            guard !m.archivos.isEmpty else { throw ManifestError.invalid("\(m.id) no lleva archivos") }
            var paths = Set<String>()
            for f in m.archivos {
                guard Self.isSafePath(f.ruta), paths.insert(f.ruta).inserted else { throw ManifestError.invalid("ruta \(f.ruta)") }
                guard f.bytes > 0 else { throw ManifestError.invalid("tamaño de \(f.ruta)") }
                guard Self.isHex(f.sha256, length: 64) else { throw ManifestError.invalid("huella de \(f.ruta)") }
            }
        }
    }

    public func model(_ id: String) -> ModelSpec? { modelos.first { $0.id == id } }

    private static func isHex(_ s: String, length: Int) -> Bool {
        s.count == length && s.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
    private static func isSafeName(_ s: String) -> Bool {
        !s.isEmpty && s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." || $0 == "_" } && !s.hasPrefix(".")
    }
    private static func isSafePath(_ p: String) -> Bool {
        guard !p.isEmpty, !p.hasPrefix("/"), !p.hasPrefix(".") else { return false }
        return !p.split(separator: "/", omittingEmptySubsequences: false).contains { $0.isEmpty || $0 == ".." || $0.hasPrefix(".") }
    }
}

/// Los dos modelos de SkyWhisper por su nombre de carpeta (coinciden con `AppPaths.whisperModel` y `AppPaths.cleanModel`).
public enum ModelID {
    public static let voice = "whisper-large-v3-turbo"
    public static let cleanup = "qwen3-4b-instruct-2507-4bit"
}

/// De dónde se baja. La dirección base es inyectable: la prueba apunta a un espejo local; la app, a Hugging Face.
public struct ModelSource: Sendable {
    public var base: URL
    public init(base: URL) { self.base = base }
    public static let huggingFace = ModelSource(base: URL(string: "https://huggingface.co")!)
    /// `<base>/<repo>/resolve/<revisión>/<ruta>`: la revisión fijada, nunca `main`.
    public func url(model: ModelSpec, file: ModelFile) -> URL {
        var u = base
        for part in model.repo.split(separator: "/") { u.appendPathComponent(String(part)) }
        u.appendPathComponent("resolve"); u.appendPathComponent(model.revision)
        for part in file.ruta.split(separator: "/") { u.appendPathComponent(String(part)) }
        return u
    }
}
