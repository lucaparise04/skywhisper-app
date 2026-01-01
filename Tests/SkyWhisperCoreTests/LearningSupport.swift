import Foundation
import XCTest
@testable import SkyWhisperCore

/// Léxico de pruebas: lo que está en la lista es una palabra corriente (y de diccionario).
final class ListLexicon: WordLexicon, @unchecked Sendable {
    let words: Set<String>
    init(_ words: [String]) { self.words = Set(words.map { $0.lowercased() }) }
    func isCommonWord(_ word: String) -> Bool { words.contains(word.lowercased()) }
}

/// Las palabras corrientes de todas las frases de las pruebas de aprender.
let learningLexicon = ListLexicon(["dile", "a", "que", "revise", "el", "contrato", "abre", "proyecto", "hoy", "esta", "tarde", "habla", "con", "sobre", "la",
                                   "factura", "marta", "pedro", "juan", "rápido", "veloz", "las", "en", "oficina", "quedamos", "hola", "cómo", "estás",
                                   "mañana", "usa", "modelo", "para", "limpiar", "texto", "tail", "scale", "es", "muy", "esca", "perfecto", "perfetto",
                                   "dos", "tres", "cuatro", "cinco", "gracias", "thank", "you", "hasta", "luego", "mándale", "presupuesto", "dictado",
                                   "uno", "no", "puedo", "ir", "dile", "hola", "ok", "vamos", "ahora", "mismo", "revisa", "repositorio", "de", "sky"])

/// Un campo de texto falso: su valor lo cambia la prueba; cuenta las veces que se leyó el contenido.
final class FakeField: FieldHandle, @unchecked Sendable {
    var value: String?
    var isSecure: Bool
    private(set) var reads = 0
    init(_ value: String?, secure: Bool = false) { self.value = value; self.isSecure = secure }
    func readValue() -> String? { reads += 1; return value }
}

/// Accesibilidad falsa: la app de delante, el campo con el foco y la entrada segura.
final class FakeAccess: FieldAccess, @unchecked Sendable {
    var pid: Int32? = 100
    var secureInput = false
    var field: FakeField?
    private(set) var focusQueries = 0
    func frontPid() -> Int32? { pid }
    func secureInputEnabled() -> Bool { secureInput }
    func focusedField() -> FieldHandle? { focusQueries += 1; return field }
}

/// Todo lo que hay bajo `dir` (archivos y su contenido), para buscar una palabra canario donde no debe estar.
enum LeakScanner {
    static func hits(of canary: String, in dir: URL) -> [String] {
        let needle = Data(canary.utf8)
        var found: [String] = []
        guard let it = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        for case let url as URL in it {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let d = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
            if d.range(of: needle) != nil { found.append(url.lastPathComponent) }
        }
        return found
    }
}
