import XCTest
@testable import SkyWhisperInstall

final class ManifestTests: XCTestCase {
    static let rev = String(repeating: "a", count: 40)
    static let sha = String(repeating: "b", count: 64)
    func spec(files: [ModelFile]? = nil, id: String = "m1", revision: String = ManifestTests.rev) -> ModelSpec {
        ModelSpec(id: id, repo: "o/r", revision: revision, archivos: files ?? [ModelFile(ruta: "a.bin", bytes: 10, sha256: Self.sha)])
    }
    func manifest(_ specs: [ModelSpec], version: Int = 1) -> Data { try! JSONEncoder().encode(ModelManifest(schemaVersion: version, modelos: specs)) }

    /// El archivo real del repositorio: 2 modelos, 13 archivos, los 3 grandes con las huellas de Hugging Face del 16-dic.
    func testRealManifestLoads() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let m = try ModelManifest.load(url: root.appendingPathComponent("assets/modelos/Models.json"))
        XCTAssertEqual(m.modelos.count, 2)
        XCTAssertEqual(m.modelos.flatMap(\.archivos).count, 13)
        XCTAssertEqual(m.model(ModelID.voice)?.archivos.first { $0.ruta == "weights.safetensors" }?.bytes, 1_613_977_612)
        XCTAssertEqual(m.model(ModelID.cleanup)?.archivos.first { $0.ruta == "model.safetensors" }?.bytes, 2_263_022_417)
        XCTAssertTrue(m.model(ModelID.voice)!.archivos.contains { $0.sha256.hasPrefix("951ed3fc1203e6a6") })
    }
    func testValidDecodes() { XCTAssertNoThrow(try ModelManifest.decode(manifest([spec()]))) }
    func testUnknownVersionRejected() {
        XCTAssertThrowsError(try ModelManifest.decode(manifest([spec()], version: 2))) { XCTAssertEqual($0 as? ManifestError, .unsupportedVersion(2)) }
    }
    func testShortFingerprintRejected() {
        let bad = spec(files: [ModelFile(ruta: "a.bin", bytes: 10, sha256: "abc123")])
        XCTAssertThrowsError(try ModelManifest.decode(manifest([bad])))
    }
    func testUppercaseFingerprintRejected() {
        let bad = spec(files: [ModelFile(ruta: "a.bin", bytes: 10, sha256: String(repeating: "B", count: 64))])
        XCTAssertThrowsError(try ModelManifest.decode(manifest([bad])))
    }
    func testBadRevisionRejected() { XCTAssertThrowsError(try ModelManifest.decode(manifest([spec(revision: "main")]))) }
    func testParentPathRejected() {
        let bad = spec(files: [ModelFile(ruta: "../fuera.bin", bytes: 10, sha256: Self.sha)])
        XCTAssertThrowsError(try ModelManifest.decode(manifest([bad])))
    }
    func testAbsolutePathRejected() {
        let bad = spec(files: [ModelFile(ruta: "/etc/passwd", bytes: 10, sha256: Self.sha)])
        XCTAssertThrowsError(try ModelManifest.decode(manifest([bad])))
    }
    func testDuplicateIdsRejected() { XCTAssertThrowsError(try ModelManifest.decode(manifest([spec(), spec()]))) }
    func testZeroSizeRejected() {
        let bad = spec(files: [ModelFile(ruta: "a.bin", bytes: 0, sha256: Self.sha)])
        XCTAssertThrowsError(try ModelManifest.decode(manifest([bad])))
    }
    func testGarbageRejected() { XCTAssertThrowsError(try ModelManifest.decode(Data("no es json".utf8))) { XCTAssertEqual($0 as? ManifestError, .unreadable) } }
    func testURLUsesPinnedRevisionNotMain() {
        let s = spec(); let u = ModelSource.huggingFace.url(model: s, file: s.archivos[0])
        XCTAssertEqual(u.absoluteString, "https://huggingface.co/o/r/resolve/\(Self.rev)/a.bin")
    }
    func testTotalBytes() {
        let s = spec(files: [ModelFile(ruta: "a", bytes: 3, sha256: Self.sha), ModelFile(ruta: "b/c", bytes: 4, sha256: Self.sha)])
        XCTAssertEqual(s.totalBytes, 7)
    }
}
