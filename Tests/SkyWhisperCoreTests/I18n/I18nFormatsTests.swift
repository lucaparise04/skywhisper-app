import XCTest
@testable import SkyWhisperCore

/// (d): ningún formato de fecha o de número se fija a `es_ES`/`de_DE` fuera de `L10n` (salvo en los archivos de otros dueños que la Fase 3
/// migra: `scripts/i18n/fase3.txt`). Y todas las claves que el código pide existen en los tres idiomas.
final class I18nFormatsTests: XCTestCase {
    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }

    /// Archivos `.swift` de `Sources/` (relativos a `base`) con un `Locale` fijo a es_ES o de_DE, sin contar `skip`.
    static func fixedLocaleFiles(in base: URL, skip: Set<String>) -> [String] {
        let re = try! NSRegularExpression(pattern: #"Locale\(identifier:\s*"(es_ES|de_DE)"\)"#)
        var out: [String] = []
        let base = base.resolvingSymlinksInPath()
        guard let en = FileManager.default.enumerator(at: base.appendingPathComponent("Sources"), includingPropertiesForKeys: nil) else { return out }
        for case let u as URL in en where u.pathExtension == "swift" {
            let rel = String(u.resolvingSymlinksInPath().path.dropFirst(base.path.count + 1))
            if skip.contains(rel) || rel.hasSuffix("/L10n.swift") { continue }
            let src = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
            if re.firstMatch(in: src, range: NSRange(src.startIndex..., in: src)) != nil { out.append(rel) }
        }
        return out.sorted()
    }

    private func deferred() throws -> Set<String> {
        let s = try String(contentsOf: root.appendingPathComponent("scripts/i18n/fase3.txt"), encoding: .utf8)
        return Set(s.split(separator: "\n").map(String.init).filter { !$0.hasPrefix("#") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.split(separator: "|")[0].trimmingCharacters(in: .whitespaces) })
    }

    func testNoFixedSpanishOrGermanLocaleOutsideL10nInThisPhasesFiles() throws {
        let bad = Self.fixedLocaleFiles(in: root, skip: try deferred())
        XCTAssertEqual(bad, [], "formato con idioma fijo: debe pasar por L10n (fecha: L10n.date; número: L10n.number / L10n.decimal)")
    }

    /// Control negativo: el mismo escáner, sobre una copia con un `Locale("es_ES")` repuesto, lo encuentra (y el archivo de L10n no cuenta).
    func testScannerFindsAPlantedFixedLocale() throws {
        let dir = try makeTempDir("i18n-locale"); let src = dir.appendingPathComponent("Sources/SkyWhisperCore")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try "let f = DateFormatter(); f.locale = Locale(identifier: \"es_ES\")\n".write(to: src.appendingPathComponent("Plantado.swift"), atomically: true, encoding: .utf8)
        try "let ok = Locale(identifier: \"de_DE\")\n".write(to: src.appendingPathComponent("L10n.swift"), atomically: true, encoding: .utf8)
        XCTAssertEqual(Self.fixedLocaleFiles(in: dir, skip: []), ["Sources/SkyWhisperCore/Plantado.swift"])
        XCTAssertEqual(Self.fixedLocaleFiles(in: dir, skip: ["Sources/SkyWhisperCore/Plantado.swift"]), [])
    }

    /// Cada `L("clave")`, `Lcount("clave", …)` y `L10n.string("clave")` literal del código existe en es, it y en (un error de escritura sería una clave ⟦ ⟧ en pantalla).
    func testEveryKeyUsedInCodeExistsInTheThreeLanguages() throws {
        let re = try NSRegularExpression(pattern: #"(?<![\w.])(?:L|Lcount|L10n\.string)\(\s*"([a-z][A-Za-z0-9]*(?:\.[A-Za-z0-9]+)+)""#)
        var used: [String: String] = [:]
        let en = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil))
        for case let u as URL in en where u.pathExtension == "swift" && u.lastPathComponent != "L10n.swift" {      // L10n.swift cita claves de ejemplo en sus comentarios
            let src = try String(contentsOf: u, encoding: .utf8)
            for m in re.matches(in: src, range: NSRange(src.startIndex..., in: src)) { used[String(src[Range(m.range(at: 1), in: src)!])] = u.lastPathComponent }
        }
        XCTAssertGreaterThan(used.count, 150, "el escáner de claves debe encontrar las del código")
        var missing: [String] = []
        for (k, file) in used.sorted(by: { $0.key < $1.key }) { for l in ["es", "it", "en"] where L10n.raw(k, language: l) == nil { missing.append("\(k) (\(l), en \(file))") } }
        XCTAssertEqual(missing, [])
    }
}
