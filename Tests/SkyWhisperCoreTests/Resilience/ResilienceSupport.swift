import Foundation
import XCTest
@testable import SkyWhisperCore

/// Evidencia de las pruebas de resistencia: cada escenario deja una línea en `.tmp/pruebas/evidence.log` (nunca datos personales).
enum Harness {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static func note(_ id: String, _ text: String) {
        let url = root.appendingPathComponent(".tmp/pruebas/evidence.log")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let line = "[\(id)] \(text)\n"
        if let h = try? FileHandle(forWritingTo: url) { defer { try? h.close() }; h.seekToEndOfFile(); h.write(Data(line.utf8)) }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
        print("evidencia " + line, terminator: "")
    }

    static func load() -> String { var l = [Double](repeating: 0, count: 3); getloadavg(&l, 3); return String(format: "%.1f", l[0]) }
    static func engine(_ mode: String, state: URL, warmS: Double = 0) -> EngineLaunch {
        let script = root.appendingPathComponent("Tests/Fixtures/resilience_engine.py")
        return EngineLaunch(executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [script.path, "--mode", mode],
                            environment: ["HARNESS_STATE": state.path, "HARNESS_WARM_S": String(warmS)])
    }
    static func ops(_ state: URL) -> [String] {
        ((try? String(contentsOf: state.appendingPathComponent("ops.log"), encoding: .utf8)) ?? "").split(separator: "\n").map { String($0.split(separator: " ")[1]) }
    }
    static func pids(_ state: URL) -> Set<String> {
        Set(((try? String(contentsOf: state.appendingPathComponent("ops.log"), encoding: .utf8)) ?? "").split(separator: "\n").map { String($0.split(separator: " ")[0]) })
    }
}

final class StateRecorder: DictationObserver, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var states: [DictationState] = []
    func dictation(_ state: DictationState) { lock.lock(); states.append(state); lock.unlock() }
    var snapshot: [DictationState] { lock.lock(); defer { lock.unlock() }; return states }
}

/// Un dictado completo con origen de audio falso (1600 muestras) sobre el controlador dado.
struct DictationBench {
    let dir: URL, paths: AppPaths, history: HistoryStore, sink = FakeSink(), rec = StateRecorder()
    let controller: DictationController
    init(transcriber: Transcriber, cleaner: Cleaner? = nil, config: DictationController.Config = .init(), keepHistory: Bool = true, makeSource: @escaping () throws -> AudioSource = { FakeAudioSource() }) throws {
        dir = try makeTempDir("resil")
        paths = AppPaths(root: dir); try paths.ensureDirectories()
        history = try HistoryStore(url: paths.history, reserveBytes: testReserveBytes)
        controller = DictationController(paths: paths, history: keepHistory ? history : nil, transcriber: transcriber, sink: sink,
                                         makeSource: makeSource, config: config, cleaner: cleaner)
        controller.observer = rec
    }
    func dictate(holdMs: Int = 150) {
        controller.perform(.startCapture, at: SystemClock().now)
        Thread.sleep(forTimeInterval: Double(holdMs) / 1000)
        controller.perform(.stopAndTranscribe, at: SystemClock().now)
    }
    var recordingDirs: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: paths.recordings.path)) ?? []).sorted() }
    func cleanup() { try? FileManager.default.removeItem(at: dir) }
}

enum HarnessProc {
    static func rssKB(_ pid: Int32) -> Int { Int((try? SmallDisk.run("/bin/ps", ["-o", "rss=", "-p", String(pid)]))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? -1 }
    static func fds() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd")) ?? []).count }
    static func children(_ pid: Int32) -> [String] {
        ((try? SmallDisk.run("/usr/bin/pgrep", ["-lP", String(pid)])) ?? "").split(separator: "\n").map(String.init)
    }
}
