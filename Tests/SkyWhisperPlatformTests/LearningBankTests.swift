import XCTest
import SkyWhisperCore
@testable import SkyWhisperPlatform

/// (c), criterio 1: el banco de 60 pares inventados (Tests/Fixtures/aprender/banco.tsv), con el corrector ortográfico REAL del sistema
/// (castellano, italiano e inglés). 30 correcciones de nombres (debe aprender ≥ 27) y 30 que no enseñan (0 o 1).
final class LearningBankTests: XCTestCase {
    struct Case { let line: Int; let lang: String; let teaches: Bool; let pasted: String; let corrected: String; let expected: [Lesson] }

    static func loadBank() throws -> [Case] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/aprender/banco.tsv")
        let text = try String(contentsOf: url, encoding: .utf8)
        var out: [Case] = []
        for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: true).enumerated() where !line.hasPrefix("#") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 5 else { XCTFail("línea \(i + 1) mal formada"); continue }
            let exp = f[4] == "-" ? [] : f[4].split(separator: ";").map { p -> Lesson in
                let ft = p.split(separator: ">", maxSplits: 1).map(String.init); return Lesson(from: ft[0], to: ft[1]) }
            out.append(Case(line: i + 1, lang: f[0], teaches: f[1] == "ensena", pasted: f[2], corrected: f[3], expected: exp))
        }
        return out
    }

    private func run(_ cases: [Case], _ cfg: CorrectionLearner.Config) -> [(Case, [Lesson])] {
        let lex = SpellLexicon()
        return cases.map { ($0, CorrectionLearner.lessons(pasted: $0.pasted, corrected: $0.corrected, lexicon: lex, config: cfg)) }
    }

    private func report(_ name: String, _ rows: [(Case, [Lesson])]) {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".tmp/n2")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let txt = rows.map { c, l in "\(c.line)\t\(c.lang)\t\(c.teaches ? "ensena" : "no")\t\(l.map { "\($0.from)>\($0.to)" }.joined(separator: ";"))" }.joined(separator: "\n")
        try? txt.write(to: dir.appendingPathComponent("banco-\(name).txt"), atomically: true, encoding: .utf8)
    }

    func testBankHas30AndThirtyAndThreeLanguages() throws {
        let cases = try Self.loadBank()
        XCTAssertEqual(cases.count, 60)
        XCTAssertEqual(cases.filter { $0.teaches }.count, 30); XCTAssertEqual(cases.filter { !$0.teaches }.count, 30)
        XCTAssertEqual(Set(cases.map { $0.lang }), ["es", "it", "en"])
    }

    func testLearnsAtLeast27OfThe30NameCorrectionsAndAtMostOneOfTheOther30() throws {
        let rows = run(try Self.loadBank(), CorrectionLearner.Config())
        report("real", rows)
        let teach = rows.filter { $0.0.teaches }, other = rows.filter { !$0.0.teaches }
        let learned = teach.filter { $0.1 == $0.0.expected }
        let missed = teach.filter { $0.1 != $0.0.expected }.map { "l.\($0.0.line) → \($0.1.map { "\($0.from)>\($0.to)" })" }
        let wrong = other.filter { !$0.1.isEmpty }.map { "l.\($0.0.line) → \($0.1.map { "\($0.from)>\($0.to)" })" }
        print("BANCO aprende \(learned.count)/30 · de las 30 que no enseñan aprende \(other.count - other.filter { $0.1.isEmpty }.count) · falla: \(missed) · de más: \(wrong)")
        XCTAssertGreaterThanOrEqual(learned.count, 27, "falla: \(missed)")
        XCTAssertLessThanOrEqual(other.filter { !$0.1.isEmpty }.count, 1, "de más: \(wrong)")
    }

    /// Control −: sin la regla de parecido, de las 30 que no enseñan aprende ≥ 10 (la regla es la que las frena).
    func testControlNegative_withoutTheSimilarityRuleItLearnsAtLeast10OfThe30() throws {
        var cfg = CorrectionLearner.Config(); cfg.requireSimilarity = false
        let rows = run(try Self.loadBank().filter { !$0.teaches }, cfg)
        report("sin-parecido", rows)
        let n = rows.filter { !$0.1.isEmpty }.count
        print("BANCO control sin parecido: aprende \(n) de las 30 que no enseñan")
        XCTAssertGreaterThanOrEqual(n, 10)
    }
}
