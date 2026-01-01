import XCTest
@testable import SkyWhisperCore

final class BiasTests: XCTestCase {
    /// Contador determinista: 2 tokens por palabra (como el ayudante falso).
    private func count(_ s: String) -> Int { 2 * s.split(whereSeparator: { $0 == " " || $0 == "," }).count }

    func testJoinsLikeTheOtherAppWhenItFits() {
        let r = BiasBuilder.build(vocabulary: ["alfa", " Beta ", "gamma", "ALFA", ""], countTokens: count)
        XCTAssertEqual(r.text, "alfa, Beta, gamma")           // sin vacíos ni repetidos, orden original
        XCTAssertFalse(r.truncated); XCTAssertEqual(r.dropped, [])
    }

    func test300TermsOverTheCapAreTrimmedByFrequencyAndReported() {
        let vocab = (0..<300).map { "termino\($0)" }                                   // inventados; 300 × 2 = 600 tokens > 223
        // Los 10 últimos son los más frecuentes: si se recortara «por delante» (lo que haría el modelo) se perderían.
        var freq: [String: Int] = [:]
        for i in 290..<300 { freq["termino\(i)"] = 100 + i }
        let r = BiasBuilder.build(vocabulary: vocab, frequencies: freq, countTokens: count)
        XCTAssertTrue(r.truncated)
        XCTAssertLessThanOrEqual(r.tokens, 223)
        XCTAssertLessThanOrEqual(count(r.text), 223)
        XCTAssertEqual(r.kept.count + r.dropped.count, 300)
        for i in 290..<300 { XCTAssertTrue(r.kept.contains("termino\(i)"), "se perdió un término frecuente") }
        XCTAssertEqual(r.kept.count, 111)                                              // 111 × 2 = 222 ≤ 223 < 224
        XCTAssertEqual(r.kept, r.kept.sorted { Int($0.dropFirst(7))! < Int($1.dropFirst(7))! }, "se conserva el orden original")
    }

    func testControlSameVocabularyWithoutTheBuilderWouldExceedTheCap() {
        // Control −: sin recortar, el texto pasaría del tope (la prueba sabe fallar).
        let vocab = (0..<300).map { "termino\($0)" }
        XCTAssertGreaterThan(count(vocab.joined(separator: ", ")), BiasBuilder.defaultMaxTokens)
    }

    func testEmptyVocabularyAndSingleHugeTerm() {
        XCTAssertEqual(BiasBuilder.build(vocabulary: [], countTokens: count).text, "")
        let huge = String(repeating: "palabra ", count: 200)                            // un solo término de 400 tokens: no cabe
        let r = BiasBuilder.build(vocabulary: [huge, "corto"], frequencies: ["corto": 5], countTokens: count)
        XCTAssertEqual(r.kept, ["corto"]); XCTAssertEqual(r.dropped.count, 1)
    }

    func testRealEngineCounterIsUsedThroughTheClient() throws {
        let c = EngineClient(launch: fakeEngineLaunch(mode: "ok")); defer { c.shutdown() }
        XCTAssertEqual(try c.countTokens("uno dos tres"), 6)
        let r = try BiasBuilder.build(vocabulary: (0..<300).map { "t\($0)" }) { try c.countTokens($0) }
        XCTAssertLessThanOrEqual(r.tokens, 223)
    }
}
