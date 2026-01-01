import XCTest
@testable import SkyWhisperCore

/// Todos los `.stringsdict` con 0, 1, 2, 5, 21, 100 y 1.000 en es/en/it, leídos con el L10n real.
final class PluralsEveryLanguageTests: XCTestCase {
    private let numbers = [0, 1, 2, 5, 21, 100, 1000]
    private let langs = ["en", "es", "it"]
    private func say(_ lang: String, _ key: String, _ args: [CVarArg]) -> String { L10n.withLanguage(lang) { L10n.string(key, args) } }

    private func resourcesDir() -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/SkyWhisperCore/Resources")
    }

    /// (tabla, clave, dos argumentos?) leídos de los stringsdict del repo.
    private func keys(_ lang: String) throws -> [(String, String, Bool)] {
        let dir = resourcesDir().appendingPathComponent("\(lang).lproj")
        var out: [(String, String, Bool)] = []
        for f in try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() where f.hasSuffix(".stringsdict") {
            let d = NSDictionary(contentsOfFile: dir.appendingPathComponent(f).path) as? [String: Any] ?? [:]
            for k in d.keys.sorted() { let fmt = (d[k] as? [String: Any])?["NSStringLocalizedFormatKey"] as? String ?? ""; out.append((f, k, fmt.contains("%2$"))) }
        }
        return out
    }

    /// Imprime la tabla entera y exige: ningún «%», ningún «⟦», el número aparece en el texto (salvo «un'altra»/«1 more» con 1 que también lo lleva o no).
    func testEveryPluralKeyEveryNumberEveryLanguage() throws {
        var rows: [String] = []
        for l in langs {
            for (t, k, two) in try keys(l) {
                for n in numbers {
                    let s = say(l, k, two ? ["Marta", n] : [n])
                    rows.append("\(l)\t\(t)\t\(k)\t\(n)\t\(s)")
                    XCTAssertFalse(s.contains("%"), "[\(l)] \(k) \(n): «\(s)»")
                    XCTAssertFalse(s.contains("⟦"), "[\(l)] \(k) \(n): «\(s)»")
                    XCTAssertFalse(s.isEmpty, "[\(l)] \(k) \(n)")
                    if n != 1 { XCTAssertTrue(s.contains(n == 1000 ? "1.000" : String(n)) || s.contains("1,000") || s.contains("1000"), "[\(l)] \(k) \(n) sin número: «\(s)»") }
                }
            }
        }
        if let out = ProcessInfo.processInfo.environment["PLURALS_TABLE"] { try rows.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8) }
        XCTAssertGreaterThan(rows.count, 300)
    }

    /// La concordancia del italiano: lo que se aprende son palabras (femenino); píldora y Biblioteca dicen lo mismo con 1, 2, 5, 21 y 100.
    private func itAgrees(_ s: String) -> Bool { !s.contains(" altri") && !s.contains("un altro") }
    func testPillAndLibraryMoreAgreeInEveryLanguage() {
        for n in [1, 2, 5, 21, 100] {
            let pillIt = say("it", "pill.more", ["Marta", n]), libIt = say("it", "library.learned.more", ["Marta", n])
            XCTAssertTrue(itAgrees(pillIt), pillIt); XCTAssertTrue(libIt.contains(pillIt.replacingOccurrences(of: "«Marta» ", with: "")), "it \(n): «\(pillIt)» vs «\(libIt)»")
            let pillEs = say("es", "pill.more", ["Marta", n]), libEs = say("es", "library.learned.more", ["Marta", n]); XCTAssertTrue(libEs.contains("y \(n) más") || (n == 1 && libEs.contains("y 1 más")), libEs); XCTAssertTrue(pillEs.hasSuffix("\(n) más"), pillEs)
            let pillEn = say("en", "pill.more", ["Marta", n]); XCTAssertTrue(pillEn.hasSuffix("\(n) more"), pillEn)
        }
    }

    /// Control negativo del instrumento: el lector de concordancia sí rechaza el masculino.
    func testAgreementReaderRejectsMasculine() {
        XCTAssertFalse(itAgrees("«Marta» e altri 2")); XCTAssertFalse(itAgrees("«Marta» e un altro")); XCTAssertTrue(itAgrees("«Marta» e altre 2")); XCTAssertTrue(itAgrees("«Marta» e un'altra"))
    }
}

/// La política de la ventana de la píldora solo vale si `Pill.swift` la aplica y nadie le cambia el comportamiento a mano después.
final class PillUsesPolicyTests: XCTestCase {
    func testPillSwiftAppliesThePolicyAndSetsNoBehaviorByHand() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let src = try String(contentsOf: root.appendingPathComponent("Sources/SkyWhisper/Pill.swift"), encoding: .utf8)
        XCTAssertTrue(src.contains("PillWindowPolicy.current.apply(to: panel)"))
        XCTAssertFalse(src.contains("collectionBehavior"), "Pill.swift no debe tocar collectionBehavior: lo fija PillWindowPolicy")
        XCTAssertFalse(src.contains(".stationary"))
        XCTAssertFalse(src.contains("panel.level ="))
    }
}
