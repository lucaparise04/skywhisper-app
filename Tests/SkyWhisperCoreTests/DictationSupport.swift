import Foundation
import XCTest
@testable import SkyWhisperCore

/// Origen de audio falso: entrega un trozo enseguida y espera a `stop()`.
final class FakeAudioSource: AudioSource {
    let sampleRate: Double = 16_000
    private let sem = DispatchSemaphore(value: 0)
    private var delivered = false
    private var stopped = false
    private let lock = NSLock()
    var startDelay: TimeInterval = 0
    func start() throws { if startDelay > 0 { Thread.sleep(forTimeInterval: startDelay) } }
    func stop() { lock.lock(); stopped = true; lock.unlock(); sem.signal() }
    func nextChunk() -> [Float]? {
        lock.lock(); let first = !delivered; delivered = true; let st = stopped; lock.unlock()
        if first { return (0..<8000).map { 0.2 * sin(Float($0) * 0.05) } }     // 0,5 s: con menos de 0,2 s de voz seguida la puerta no deja pasar nada al motor
        if st { return nil }
        sem.wait()
        return nil
    }
}

/// Transcriptor falso: cuenta llamadas y devuelve textos de una lista (con retardo opcional por llamada).
final class FakeTranscriber: Transcriber, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var calls = 0
    private(set) var biases: [String?] = []
    var texts: [String]
    var delays: [TimeInterval]
    var shouldFail = false
    var onTranscribe: (() -> Void)?
    init(texts: [String] = ["hola mundo"], delays: [TimeInterval] = []) { self.texts = texts; self.delays = delays }
    func transcribe(wav: URL, language: String?, bias: String?, timeout: TimeInterval) throws -> TranscriptionResult {
        lock.lock(); let n = calls; calls += 1; biases.append(bias); lock.unlock()
        onTranscribe?()
        if n < delays.count, delays[n] > 0 { Thread.sleep(forTimeInterval: delays[n]) }
        if shouldFail { throw EngineError.timeout(op: "transcribe") }
        return TranscriptionResult(text: texts[min(n, texts.count - 1)], language: "es", engineMs: 5)
    }
}

/// Limpiador falso: devuelve un resultado fijo y apunta el plazo que recibió.
final class FakeCleaner: Cleaner, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var budgets: [Int] = []
    private(set) var inputs: [String] = []
    var result: (String) -> CleanupResult
    init(result: @escaping (String) -> CleanupResult) { self.result = result }
    func clean(_ text: String, language: String?, budgetMs: Int) -> CleanupResult {
        lock.lock(); budgets.append(budgetMs); inputs.append(text); lock.unlock()
        return result(text)
    }
}

final class FakeSink: TextSink, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var inserted: [String] = []
    var outcome: PasteOutcome = .pasted
    func insert(_ text: String) -> PasteOutcome { lock.lock(); inserted.append(text); lock.unlock(); return outcome }
}

/// Temporizador manual: `fire()` ejecuta lo programado.
final class ManualScheduler: GestureScheduler {
    private(set) var deadline: TimeInterval?
    private var action: (() -> Void)?
    func schedule(at deadline: TimeInterval, _ action: @escaping () -> Void) { self.deadline = deadline; self.action = action }
    func cancel() { deadline = nil; action = nil }
    func fire() { let a = action; deadline = nil; action = nil; a?() }
}

/// Todo el cableado de una prueba: tecla → controlador → motor falso → pegado falso → historial real (carpeta temporal).
final class GestureRig {
    let clock = ManualClock(start: 100)
    let scheduler = ManualScheduler()
    let transcriber: FakeTranscriber
    let sink = FakeSink()
    let history: HistoryStore
    let paths: AppPaths
    let controller: DictationController
    let driver: HotkeyDriver
    var sources: [FakeAudioSource] = []

    init(transcriber: FakeTranscriber = FakeTranscriber(), constants: GestureConstants = GestureConstants(),
         config: DictationController.Config = DictationController.Config(), cleaner: Cleaner? = nil) throws {
        let dir = try makeTempDir("rig")
        paths = AppPaths(root: dir)
        try paths.ensureDirectories()
        history = try HistoryStore(url: paths.history, reserveBytes: testReserveBytes)
        self.transcriber = transcriber
        var cfgBox: [FakeAudioSource] = []
        _ = cfgBox
        controller = DictationController(paths: paths, history: history, transcriber: transcriber, sink: sink,
                                         makeSource: { FakeAudioSource() }, clock: clock, config: config, cleaner: cleaner)
        driver = HotkeyDriver(gesture: KeyGesture(constants: constants), controller: controller, scheduler: scheduler, clock: clock)
        cfgBox = []
    }

    var t: TimeInterval { clock.now }
    func down(othersHeld: Bool = false) { driver.feed(.modifierDown(at: t, othersHeld: othersHeld)) }
    func up() { driver.feed(.modifierUp(at: t)) }
    func other() { driver.feed(.otherKeyDown(at: t)) }
    func esc() { driver.feed(.escDown(at: t)) }
    func wait(_ s: TimeInterval) { clock.advance(s) }
    /// Hace vencer el temporizador (la ventana) si ya toca.
    func tick() { if let d = scheduler.deadline, clock.now >= d { scheduler.fire() } }

    /// Un toque de `hold` segundos y espera a que venza la ventana del doble toque.
    func tap(hold: TimeInterval) { down(); wait(hold); up(); wait(0.6); tick() }

    func rows() -> Int { (try? history.count()) ?? -1 }
    func recordingDirs() -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: paths.recordings.path)) ?? []).count
    }
    func settle() { _ = controller.waitIdle(timeout: 10) }
}
