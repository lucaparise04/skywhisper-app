import Foundation
import CryptoKit
import XCTest
@testable import SkyWhisperInstall

/// Bytes de prueba, siempre los mismos para un tamaño y una semilla (xorshift).
func testBytes(_ n: Int, seed: UInt64 = 0x9E3779B97F4A7C15) -> Data {
    var x = seed; var out = Data(count: n)
    out.withUnsafeMutableBytes { raw in
        let p = raw.bindMemory(to: UInt64.self)
        for i in 0..<(n / 8) { x ^= x << 13; x ^= x >> 7; x ^= x << 17; p[i] = x }
        var rest = n % 8; var off = (n / 8) * 8
        while rest > 0 { x ^= x << 13; x ^= x >> 7; x ^= x << 17; raw[off] = UInt8(truncatingIfNeeded: x); off += 1; rest -= 1 }
    }
    return out
}
func sha256(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

/// Carpetas de `tempDir` creadas mientras corre una prueba: se borran al terminar esa prueba (pase o falle). Las de `setUp` de clase las gestiona su clase.
final class TempDirJanitor: NSObject, XCTestObservation, @unchecked Sendable {
    /// Se crea la primera vez que una prueba pide una carpeta: esa prueba ya empezó (no se oyó su `testCaseWillStart`), así que arranca dentro de una prueba.
    static let shared: TempDirJanitor = { let j = TempDirJanitor(); j.inTest = true; XCTestObservationCenter.shared.addTestObserver(j); return j }()
    private let lock = NSLock()
    private var dirs: [URL] = []
    private var inTest = false
    private var everTracked: [URL] = []   // red de seguridad: una escritura tardía (hilo de fondo) puede recrear la carpeta después de borrarla

    func track(_ url: URL) { lock.lock(); if inTest { dirs.append(url); everTracked.append(url) }; lock.unlock() }
    func testCaseWillStart(_ testCase: XCTestCase) { lock.lock(); inTest = true; lock.unlock() }
    func testBundleDidFinish(_ testBundle: Bundle) {
        lock.lock(); let all = everTracked; everTracked = []; lock.unlock()
        for d in all { try? FileManager.default.removeItem(at: d) }
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        lock.lock(); let mine = dirs; dirs = []; inTest = false; lock.unlock()
        for d in mine {
            for _ in 0..<20 {   // un proceso hijo puede seguir escribiendo un instante
                try? FileManager.default.removeItem(at: d)
                if !FileManager.default.fileExists(atPath: d.path) { break }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
    }
}

func tempDir(_ tag: String = "t", cleanedByTest: Bool = true) -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("swinstall-\(tag)-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    if cleanedByTest { TempDirJanitor.shared.track(u) }
    return u
}

struct FakeFree: FreeSpaceProvider {
    var bytes: Int64
    func availableBytes(at url: URL) -> Int64 { bytes }
}

/// Un servidor en memoria (sin sockets) que habla como el de Hugging Face en lo que importa: Range, ETag, cortes y fallos.
final class MemoryServer: @unchecked Sendable {
    let data: Data
    /// Para varios archivos: lo que se sirve según el último componente de la ruta (si no está, `data`).
    var perName: [String: Data] = [:]
    var corruptOnce = false
    var etag = "\"v1\""
    /// Cada respuesta saca el siguiente corte de la cola: se corta tras N bytes de cuerpo (la conexión se pierde).
    var cutQueue: [Int] = []
    var corruptAt: Int?
    var offlineRequests = 0               // los próximos N pedidos fallan sin conexión
    var ignoreRange = false
    var announcedTotal: Int64?
    var status: Int?
    private(set) var requests: [(range: String?, status: Int)] = []
    private let lock = NSLock()
    init(_ data: Data) { self.data = data }

    func handle(_ req: URLRequest) -> FakeReply {
        lock.lock(); defer { lock.unlock() }
        if offlineRequests > 0 { offlineRequests -= 1; requests.append((req.value(forHTTPHeaderField: "Range"), -1)); return .fail(URLError(.notConnectedToInternet)) }
        if let s = status { requests.append((req.value(forHTTPHeaderField: "Range"), s)); return .reply(status: s, headers: [:], body: Data(), cut: nil) }
        let range = req.value(forHTTPHeaderField: "Range")
        let data = perName[req.url?.lastPathComponent ?? ""] ?? self.data
        var start = 0; var code = 200
        if let r = range, !ignoreRange, r.hasPrefix("bytes="), let s = Int(r.dropFirst(6).split(separator: "-").first ?? "") { start = s; code = 206 }
        let total = announcedTotal ?? Int64(data.count)
        var body = data.subdata(in: min(start, data.count)..<data.count)
        if let c = corruptAt, c >= start, c < data.count { body[c - start] ^= 0xFF; if corruptOnce { corruptAt = nil } }
        var headers = ["ETag": etag, "Content-Length": String(announcedTotal.map { Int($0) - start } ?? body.count)]
        if code == 206 { headers["Content-Range"] = "bytes \(start)-\(data.count - 1)/\(total)" }
        let cut = cutQueue.isEmpty ? nil : cutQueue.removeFirst()
        requests.append((range, code))
        return .reply(status: code, headers: headers, body: body, cut: cut)
    }
    var requestCount: Int { lock.lock(); defer { lock.unlock() }; return requests.count }
    var ranges: [String?] { lock.lock(); defer { lock.unlock() }; return requests.map(\.range) }
}

enum FakeReply { case reply(status: Int, headers: [String: String], body: Data, cut: Int?); case fail(Error) }

final class FakeHTTP: URLProtocol {
    nonisolated(unsafe) static var server: MemoryServer?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let server = FakeHTTP.server else { client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)); return }
        switch server.handle(request) {
        case .fail(let e): client?.urlProtocol(self, didFailWithError: e)
        case .reply(let status, let headers, let body, let cut):
            let resp = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            let limit = cut.map { min($0, body.count) } ?? body.count
            var off = 0
            while off < limit {
                let n = min(64 * 1024, limit - off)
                client?.urlProtocol(self, didLoad: body.subdata(in: off..<(off + n))); off += n
            }
            if let c = cut, c < body.count { Thread.sleep(forTimeInterval: 0.02); client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) }
            else { client?.urlProtocolDidFinishLoading(self) }
        }
    }
}

func fakeSession() -> URLSessionConfiguration {
    let c = URLSessionConfiguration.ephemeral
    c.protocolClasses = [FakeHTTP.self]
    return c
}

struct Rig {
    let dir: URL
    let layout: ModelLayout
    let file: ModelFile
    let server: MemoryServer
    let url = URL(string: "https://fake.test/o/r/resolve/\(String(repeating: "a", count: 40))/weights.safetensors")!
    let data: Data
    let stats = DownloadStats()
    var config = DownloadConfig()

    init(size: Int, seed: UInt64 = 1) {
        dir = tempDir("dl")
        layout = ModelLayout(root: dir.appendingPathComponent("modelo"))
        data = testBytes(size, seed: seed)
        file = ModelFile(ruta: "weights.safetensors", bytes: Int64(size), sha256: sha256(data))
        server = MemoryServer(data)
        FakeHTTP.server = server
        config.checkpointBytes = 1 << 16        // puntos de confirmación pequeños para archivos de prueba pequeños
    }
    func downloader(free: Int64 = 1 << 40, sleep: @escaping (TimeInterval) -> Void = { _ in }, cancel: CancelToken = CancelToken(),
                    progress: @escaping (DownloadProgress) -> Void = { _ in }) -> FileDownloader {
        FileDownloader(url: url, file: file, layout: layout, config: config, sessionConfiguration: fakeSession(),
                       freeSpace: FakeFree(bytes: free), sleep: sleep, stats: stats, cancel: cancel, progress: progress)
    }
    func cleanup() { FakeHTTP.server = nil; try? FileManager.default.removeItem(at: dir) }
    var finalData: Data? { try? Data(contentsOf: layout.finalURL(file)) }
    /// Todo lo que hay bajo la carpeta del modelo.
    func listing() -> [String] {
        let fm = FileManager.default
        guard let e = fm.enumerator(atPath: layout.root.path) else { return [] }
        return (e.allObjects as? [String] ?? []).sorted()
    }
}
