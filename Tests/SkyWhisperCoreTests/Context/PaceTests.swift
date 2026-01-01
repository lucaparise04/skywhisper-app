import XCTest
@testable import SkyWhisperCore

/// F3b · 5.7 onda y palabras por minuto, sin micrófono ni pantalla.
final class PaceTests: XCTestCase {
    private let sr = 16_000

    /// Un audio con «habla» (ráfagas de tono con pausas entre palabras) de `speechSec` segundos, con silencio de `lead`/`tail` segundos fuera.
    private func audio(speechSec: Double, lead: Double, tail: Double, words: Int) -> [Float] {
        var out = [Float](repeating: 0, count: Int(lead * Double(sr)))
        let perWord = speechSec / Double(words), gap = perWord * 0.2
        for w in 0..<words {
            let n = Int((perWord - (w == words - 1 ? 0 : gap)) * Double(sr))
            for i in 0..<n { out.append(0.15 * sin(Float(i) * 0.09 + Float(w))) }
            if w < words - 1 { out += [Float](repeating: 0, count: Int(gap * Double(sr))) }
        }
        out += [Float](repeating: 0, count: Int(tail * Double(sr)))
        return out
    }

    /// 10 audios de duración de habla conocida y palabras conocidas: la cuenta sale dentro de ±15 % de la real.
    func testWordsPerMinuteWithin15PercentOnTenKnownAudios() {
        let cases: [(sec: Double, words: Int, lead: Double, tail: Double)] = [
            (6, 15, 0.4, 0.5), (8, 22, 0.6, 0.3), (10, 28, 0.35, 0.8), (12, 30, 0.5, 0.5), (15, 41, 0.9, 0.4),
            (20, 52, 0.3, 0.6), (25, 70, 0.7, 0.7), (30, 85, 0.4, 0.4), (4, 11, 0.5, 0.5), (45, 120, 0.6, 0.9),
        ]
        for c in cases {
            let samples = audio(speechSec: c.sec, lead: c.lead, tail: c.tail, words: c.words)
            let span = WordsPerMinute.speechSeconds(samples: samples)
            let got = WordsPerMinute.compute(words: c.words, speechSeconds: span)
            let real = Double(c.words) / c.sec * 60
            XCTAssertNotNil(got)
            XCTAssertEqual(Double(got ?? 0), real, accuracy: real * 0.15, "\(c.words) palabras en \(c.sec) s")
        }
    }

    /// Control −: contando todo el audio (sin quitar el silencio de los extremos) los audios con extremos largos se salen del ±15 %.
    func testControlNegativeCountingTheWholeFileMisses() {
        let samples = audio(speechSec: 4, lead: 0.9, tail: 0.9, words: 11)
        let whole = Double(samples.count) / Double(sr)
        let naive = Double(11) / whole * 60, real = 11.0 / 4 * 60
        XCTAssertGreaterThan(abs(naive - real) / real, 0.15)
        XCTAssertLessThanOrEqual(abs(Double(WordsPerMinute.compute(words: 11, speechSeconds: WordsPerMinute.speechSeconds(samples: samples)) ?? 0) - real) / real, 0.15)
    }

    func testNoFigureForSilenceOrTooShort() {
        XCTAssertNil(WordsPerMinute.speechSeconds(samples: [Float](repeating: 0, count: 32_000)))
        XCTAssertNil(WordsPerMinute.compute(words: 3, speechSeconds: 0.8), "menos de 1,5 s hablando: no se enseña")
        XCTAssertNil(WordsPerMinute.compute(words: 0, speechSeconds: 10))
        XCTAssertEqual(WordsPerMinute.wordCount("uno  dos\ntres"), 3)
    }

    func testPillTextShowsPaceOnlyWhenThereIsOne() {
        XCTAssertEqual(PillTexts.pasted(words: 12, wpm: 140), "12 palabras · 140 ppm")
        XCTAssertEqual(PillTexts.pasted(words: 1, wpm: nil), "1 palabra")
    }

    // MARK: onda

    private final class LevelObserver: DictationObserver {
        private let lock = NSLock(); private var all: [Float] = []
        var levels: [Float] { lock.lock(); defer { lock.unlock() }; return all }
        func dictation(_ state: DictationState) {}
        func dictationLevel(_ rms: Float) { lock.lock(); all.append(rms); lock.unlock() }
    }

    private final class ChunkSource: AudioSource {
        let sampleRate = 16_000.0
        private let chunks: [[Float]]; private var i = 0; private let sem = DispatchSemaphore(value: 0)
        init(_ chunks: [[Float]]) { self.chunks = chunks }
        func start() throws {}
        func stop() { sem.signal() }
        func nextChunk() -> [Float]? { if i < chunks.count { i += 1; return chunks[i - 1] }; sem.wait(); return nil }
    }

    private func levelsFor(_ chunks: [[Float]]) throws -> [Float] {
        let dir = try makeTempDir("context-wave"); let paths = AppPaths(root: dir); try paths.ensureDirectories()
        let obs = LevelObserver()
        let c = DictationController(paths: paths, history: nil, transcriber: FakeTranscriber(), sink: FakeSink(), makeSource: { ChunkSource(chunks) })
        c.observer = obs
        c.perform(.startCapture, at: 1)
        let deadline = Date().addingTimeInterval(3)
        while obs.levels.count < chunks.count, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        c.perform(.cancel, at: 2)
        return obs.levels
    }

    func testWaveWithVoiceDiffersAtLeast10dBFromSilenceAndSilenceIsFlat() throws {
        let voice = (0..<40).map { k in (0..<320).map { 0.05 * sin(Float($0 + k * 320) * 0.11) } }          // voz suave: RMS ≈ 0,035
        let quiet = (0..<40).map { _ in (0..<320).map { _ in Float.random(in: -0.0008...0.0008) } }          // ruido de fondo de una sala callada
        let v = try levelsFor(voice), s = try levelsFor(quiet)
        XCTAssertEqual(v.count, 40); XCTAssertEqual(s.count, 40)
        let diff = LevelMeter.meanDb(v) - LevelMeter.meanDb(s)
        print("F3B-ONDA voz \(LevelMeter.meanDb(v)) dB · silencio \(LevelMeter.meanDb(s)) dB · diferencia \(diff) dB · relieve voz \(WaveShape.relief(levels: Array(v.suffix(26)))) pt · relieve silencio \(WaveShape.relief(levels: Array(s.suffix(26)))) pt")
        XCTAssertGreaterThanOrEqual(diff, 10, "voz \(LevelMeter.meanDb(v)) dB frente a silencio \(LevelMeter.meanDb(s)) dB")
        XCTAssertLessThan(WaveShape.relief(levels: Array(s.suffix(26))), 0.1, "con silencio la onda queda plana (≤ 0,1 pt de relieve)")
        XCTAssertGreaterThan(WaveShape.relief(levels: Array(v.suffix(26))), 1.5, "con voz se mueve")
        XCTAssertEqual(WaveShape.relief(levels: [Float](repeating: 0, count: 26)), 0)
    }

    /// Control −: una onda «dibujada al azar» (mismo nivel con silencio que con voz) no pasa la medida.
    func testControlNegativeSameLevelBothWaysFails() {
        let flatVoice = [Float](repeating: 0.2, count: 40), flatSilence = [Float](repeating: 0.2, count: 40)
        XCTAssertLessThan(LevelMeter.meanDb(flatVoice) - LevelMeter.meanDb(flatSilence), 10)
    }
}
