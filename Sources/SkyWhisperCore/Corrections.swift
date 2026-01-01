import Foundation

/// Lo que SkyWhisper corrigió por reglas sobre lo transcrito, tal como se guarda en la fila del historial (`correctionsJson`).
/// `name`: un nombre mal oído que se escribió bien (`from` → `to`). `rectification`: lo que el usuario rectificó hablando y se quitó
/// (`from` = lo quitado, `to` vacío). Es texto del usuario: vive solo en su historial, nunca en el registro ni en un documento.
public struct CorrectionItem: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case name, rectification }
    public var kind: Kind
    public var from: String
    public var to: String
    public init(kind: Kind, from: String, to: String = "") { self.kind = kind; self.from = from; self.to = to }
}

public enum Corrections {
    public static func encode(_ items: [CorrectionItem]) -> String? {
        guard !items.isEmpty, let d = try? JSONEncoder().encode(items) else { return nil }
        return String(data: d, encoding: .utf8)
    }

    public static func decode(_ json: String?) -> [CorrectionItem] {
        guard let json, let d = json.data(using: .utf8), let a = try? JSONDecoder().decode([CorrectionItem].self, from: d) else { return [] }
        return a
    }

    public static func names(_ json: String?) -> [CorrectionItem] { decode(json).filter { $0.kind == .name } }
}
