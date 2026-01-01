import Foundation
import XCTest
@testable import SkyWhisperCore

/// Audio de mentira: voz = una senoidal a −17 dBFS (pasa los −40 de la puerta), silencio = ceros.
enum Synth {
    static func audio(_ parts: [(voiced: Bool, s: Double)]) -> [Float] {
        var out: [Float] = []
        for p in parts {
            let n = Int(p.s * 16_000)
            if p.voiced { out += (0..<n).map { 0.2 * sin(Float($0 + out.count) * 0.05) } } else { out += [Float](repeating: 0, count: n) }
        }
        return out
    }
    static func feedAll(_ c: LiveChunker, _ x: [Float], step: Int = 1600) -> [ChunkSpan] {
        var spans: [ChunkSpan] = []
        var i = 0
        while i < x.count { let e = min(x.count, i + step); spans += c.feed(Array(x[i..<e])); i = e }
        return spans
    }
    /// La configuración de las pruebas de cortes: trozos desde 2 s (la de la app pide 15 s) y sin especulación.
    static func noSpec() -> StreamingConfig { var c = StreamingConfig(); c.enabled = true; c.speculate = false; c.minChunkS = 2.0; return c }
    static func short() -> StreamingConfig { var c = StreamingConfig(); c.enabled = true; c.minChunkS = 2.0; return c }
}

/// Motor de mentira que sabe de tramos: apunta cada petición y contesta con un texto por tramo.
final class FakeRangeEngine: RangeTranscriber, @unchecked Sendable {
    struct Call: Equatable { var start: Int, count: Int, context: String?, prior: [String: Double], weight: Double }
    private let lock = NSLock()
    private(set) var calls: [Call] = []
    private(set) var wholeFileCalls = 0
    /// Texto que devuelve cada tramo (por orden de llamada); si se acaba, «t<n>».
    var texts: [String] = []
    var langProbs: [String: Double] = [:]
    var failOnCall: Int?
    var delay: TimeInterval = 0
    var delayFirstOnly = false
    var signals: ((Int) -> SpeechSignals?)?
    var wholeText = "texto entero"

    func transcribe(wav: URL, language: String?, bias: String?, timeout: TimeInterval) throws -> TranscriptionResult {
        lock.lock(); wholeFileCalls += 1; lock.unlock()
        return TranscriptionResult(text: wholeText, language: "es", engineMs: 5)
    }

    func transcribeRange(wav: URL, startSample: Int, sampleCount: Int, language: String?, bias: String?, context: String?,
                         languagePrior: [String: Double], weight: Double, timeout: TimeInterval) throws -> RangeTranscription {
        lock.lock()
        let n = calls.count
        calls.append(Call(start: startSample, count: sampleCount, context: context, prior: languagePrior, weight: weight))
        lock.unlock()
        if delay > 0, !delayFirstOnly || n == 0 { Thread.sleep(forTimeInterval: delay) }
        if failOnCall == n { throw EngineError.timeout(op: "transcribe") }
        let text = n < texts.count ? texts[n] : "t\(n)"
        let sig = signals?(n) ?? SpeechSignals(segments: [SegmentSignal(start: 0, end: Double(sampleCount) / 16_000, noSpeechProb: 0, avgLogprob: -0.2)],
                                              durationS: Double(sampleCount) / 16_000, voicedS: Double(sampleCount) / 16_000,
                                              voicedFrac: 1, voicedRunS: Double(sampleCount) / 16_000, languageProb: 0.99, languageTop: "es", languageTopProb: 0.99)
        return RangeTranscription(result: TranscriptionResult(text: text, language: "es", engineMs: 7, signals: sig), languageProbs: langProbs)
    }
}

/// Un micrófono que entrega un audio ya preparado de golpe (por trozos de 100 ms) y espera a `stop()`.
final class ScriptedSource: AudioSource {
    let sampleRate: Double = 16_000
    private let samples: [Float]
    private var next = 0
    private let lock = NSLock()
    private var stopped = false
    private let sem = DispatchSemaphore(value: 0)
    let delivered = DispatchSemaphore(value: 0)
    private var signalled = false
    init(_ samples: [Float]) { self.samples = samples }
    func start() throws {}
    func stop() { lock.lock(); stopped = true; lock.unlock(); sem.signal() }
    func nextChunk() -> [Float]? {
        lock.lock(); let st = stopped; lock.unlock()
        if st { return nil }
        if next >= samples.count {
            if !signalled { signalled = true; delivered.signal() }
            sem.wait()
            return nil
        }
        let e = min(samples.count, next + 1600); defer { next = e }
        return Array(samples[next..<e])
    }
}
