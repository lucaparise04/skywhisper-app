import Foundation
import XCTest
@testable import SkyWhisperCore

/// Apoyo de las pruebas de plazos (motor, dictado y micrófono).
enum DeadlineHarness {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func engine(_ mode: String, state: URL) -> EngineLaunch {
        EngineLaunch(executable: URL(fileURLWithPath: "/usr/bin/python3"),
                     arguments: [root.appendingPathComponent("Tests/Fixtures/deadline_engine.py").path, "--mode", mode],
                     environment: ["DEADLINE_STATE": state.path])
    }
    static func ops(_ state: URL) -> [String] {
        ((try? String(contentsOf: state.appendingPathComponent("ops.log"), encoding: .utf8)) ?? "").split(separator: "\n").map { String($0.split(separator: " ")[1]) }
    }
    static func pids(_ state: URL) -> [String] {
        var seen: [String] = []
        for l in ((try? String(contentsOf: state.appendingPathComponent("ops.log"), encoding: .utf8)) ?? "").split(separator: "\n") {
            let p = String(l.split(separator: " ")[0]); if !seen.contains(p) { seen.append(p) }
        }
        return seen
    }
    static func alive(_ pid: String) -> Bool { Int32(pid).map { kill($0, 0) == 0 } ?? false }

    /// Espera (en primer plano) a que se cumpla algo; falla si pasa el plazo.
    static func wait(_ seconds: TimeInterval = 5, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if cond() { return true }; Thread.sleep(forTimeInterval: 0.02) }
        return cond()
    }
}

/// Transcriptor con guion: apunta el plazo que recibe y falla o contesta según la lista (cuando se acaba, repite el último).
final class ScriptedTranscriber: Transcriber, @unchecked Sendable {
    enum Step { case fail(Error), text(String) }
    private let lock = NSLock()
    private var steps: [Step]
    private(set) var timeouts: [TimeInterval] = []
    private(set) var wavs: [URL] = []
    init(_ steps: [Step]) { self.steps = steps }
    var calls: Int { lock.lock(); defer { lock.unlock() }; return timeouts.count }
    func transcribe(wav: URL, language: String?, bias: String?, timeout: TimeInterval) throws -> TranscriptionResult {
        lock.lock(); let n = timeouts.count; timeouts.append(timeout); wavs.append(wav); let step = steps[min(n, steps.count - 1)]; lock.unlock()
        switch step {
        case .fail(let e): throw e
        case .text(let t): return TranscriptionResult(text: t, language: "es", engineMs: 3)
        }
    }
}

/// Origen que entrega un segundo de audio cada `paceMs` milisegundos hasta que lo paran (para probar el tope de duración sin esperar tiempo real).
final class PacedSource: AudioSource {
    let sampleRate: Double = 16_000
    private let lock = NSLock()
    private var stopped = false
    private let paceMs: Int
    init(paceMs: Int = 10) { self.paceMs = paceMs }
    func start() throws {}
    func stop() { lock.lock(); stopped = true; lock.unlock() }
    func nextChunk() -> [Float]? {
        lock.lock(); let st = stopped; lock.unlock()
        if st { return nil }
        Thread.sleep(forTimeInterval: Double(paceMs) / 1000)
        return (0..<16_000).map { 0.2 * sin(Float($0) * 0.05) }
    }
}

final class NoticeRecorder: DictationObserver, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var states: [DictationState] = []
    private(set) var notices: [String?] = []
    func dictation(_ state: DictationState) { lock.lock(); states.append(state); lock.unlock() }
    func dictationNotice(_ text: String?) { lock.lock(); notices.append(text); lock.unlock() }
    var errors: [String] { lock.lock(); defer { lock.unlock() }; return states.compactMap { if case .error(let m) = $0 { return m } else { return nil } } }
    var noticeTexts: [String] { lock.lock(); defer { lock.unlock() }; return notices.compactMap { $0 } }
}
