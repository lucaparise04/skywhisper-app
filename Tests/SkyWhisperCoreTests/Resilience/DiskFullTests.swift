import Foundation
import XCTest
@testable import SkyWhisperCore

/// Imagen de disco pequeña (nunca el disco real): se crea, se monta en una carpeta aparte y se llena a voluntad.
final class SmallDisk {
    let mount: URL, dmg: URL
    init(mb: Int) throws {
        let base = Harness.root.appendingPathComponent(".tmp/pruebas/disk-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        dmg = base.appendingPathComponent("d.dmg"); mount = base.appendingPathComponent("mnt")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try SmallDisk.run("/usr/bin/hdiutil", ["create", "-size", "\(mb)m", "-fs", "APFS", "-volname", "TESTDISK", dmg.path])
        try SmallDisk.run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-mountpoint", mount.path])
    }
    @discardableResult static func run(_ exe: String, _ args: [String]) throws -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        let out = Pipe(); p.standardOutput = out; p.standardError = out
        try p.run(); p.waitUntilExit()
        let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        if p.terminationStatus != 0 { throw NSError(domain: "resil", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: s]) }
        return s
    }
    /// Llena el disco con archivos de 256 KB hasta ENOSPC y libera después `leaveKB` KB (APFS no libera al truncar un archivo recién escrito).
    func fill(leaveKB: Int) throws {
        let block = Data(repeating: 0xAB, count: 256 * 1024)
        var n = 0
        while true {
            let f = mount.appendingPathComponent(String(format: "relleno-%04d.bin", n))
            FileManager.default.createFile(atPath: f.path, contents: nil)
            do { let h = try FileHandle(forWritingTo: f); try h.write(contentsOf: block); try h.synchronize(); try h.close(); n += 1 }
            catch { try? FileManager.default.removeItem(at: f); break }
        }
        if leaveKB == 0 {       // hasta que ni un archivo pequeño quepa (el «disco lleno» de verdad)
            var k = 0
            while true {
                let f = mount.appendingPathComponent(String(format: "pequeno-%05d.bin", k))
                guard FileManager.default.createFile(atPath: f.path, contents: Data(repeating: 1, count: 4096)) else { try? FileManager.default.removeItem(at: f); break }
                k += 1
            }
            return
        }
        for j in stride(from: n - 1, through: max(0, n - leaveKB / 256), by: -1) {
            try? FileManager.default.removeItem(at: mount.appendingPathComponent(String(format: "relleno-%04d.bin", j)))
        }
    }
    func freeKB() -> Int {
        var st = statfs(); statfs(mount.path, &st); return Int(UInt64(st.f_bavail) * UInt64(st.f_bsize) / 1024)
    }
    func detach() { _ = try? SmallDisk.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]); try? FileManager.default.removeItem(at: dmg.deletingLastPathComponent()) }
}

/// Origen que vuelca mucho audio de golpe (para llenar un disco pequeño mientras «graba»).
final class BurstSource: AudioSource {
    let sampleRate: Double = 16_000
    private let sem = DispatchSemaphore(value: 0)
    private var n = 0, stopped = false
    private let lock = NSLock()
    let chunks: Int
    init(chunks: Int) { self.chunks = chunks }
    func start() throws {}
    func stop() { lock.lock(); stopped = true; lock.unlock(); sem.signal() }
    func nextChunk() -> [Float]? {
        lock.lock(); let i = n; n += 1; lock.unlock()
        if i < chunks { return (0..<16_000).map { 0.2 * sin(Float($0) * 0.05) } }     // 1 s por trozo (32 KB)
        sem.wait(); return nil
    }
}

/// Disco lleno (imagen de 8 MB).
final class DiskFullTests: XCTestCase {
    /// E15 · disco lleno MIENTRAS se graba: Esperado, aviso al usuario y que lo ya grabado se conserve legible.
    func testDiskFullDuringRecording() throws {
        let disk = try SmallDisk(mb: 8); defer { disk.detach() }
        let paths = AppPaths(root: disk.mount.appendingPathComponent("datos")); try paths.ensureDirectories()
        try disk.fill(leaveKB: 2560); Harness.note("E15", "libre real tras preparar: \(disk.freeKB()) KB")
        let rec = StateRecorder(); let sink = FakeSink()
        let t = FakeTranscriber(texts: ["texto"])
        let c = DictationController(paths: paths, history: nil, transcriber: t, sink: sink, makeSource: { BurstSource(chunks: 100) })   // 40 s = 1,3 MB > lo libre
        c.observer = rec
        c.perform(.startCapture, at: SystemClock().now); Thread.sleep(forTimeInterval: 1.0)
        c.perform(.stopAndTranscribe, at: SystemClock().now); _ = c.waitIdle(timeout: 20)
        let dir = try FileManager.default.contentsOfDirectory(atPath: paths.recordings.path).first.map { paths.recordings.appendingPathComponent($0) }
        let size = dir.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0.appendingPathComponent("output.wav").path)[.size] as? Int) } ?? -1
        let read = dir.flatMap { try? WAVReader.read($0.appendingPathComponent("output.wav")).durationSeconds }
        Harness.note("E15", "libre antes≈3500 KB; grabados 100 s pedidos (3,2 MB): WAV en disco=\(size) bytes, lectura=\(String(describing: read)) s; estados=\(rec.snapshot); pegado=\(sink.inserted); transcripciones=\(t.calls)")
        let warned = rec.snapshot.contains { if case .error(let m) = $0 { return m.lowercased().contains("disco") } else { return false } }
        XCTAssertTrue(warned, "disco lleno a media grabación: nadie se lo dice al usuario (DictationController.swift:163 guarda writeError y nadie lo lee)")
    }


    /// E15b · disco lleno AL EMPEZAR a grabar: el mensaje que ve el usuario no puede culpar al micrófono.
    func testDiskFullAtStartBlamesMicrophone() throws {
        let disk = try SmallDisk(mb: 8); defer { disk.detach() }
        let paths = AppPaths(root: disk.mount.appendingPathComponent("datos")); try paths.ensureDirectories()
        try disk.fill(leaveKB: 0)
        let rec = StateRecorder()
        let c = DictationController(paths: paths, history: nil, transcriber: FakeTranscriber(texts: ["x"]), sink: FakeSink(), makeSource: { FakeAudioSource() })
        c.observer = rec
        c.perform(.startCapture, at: SystemClock().now); Thread.sleep(forTimeInterval: 0.3); c.perform(.stopAndTranscribe, at: SystemClock().now); _ = c.waitIdle(timeout: 10)
        let msgs = rec.snapshot.compactMap { s -> String? in if case .error(let m) = s { return m } else { return nil } }
        Harness.note("E15b", "disco sin espacio al pulsar la tecla: libre=\(disk.freeKB()) KB; mensaje mostrado=\(msgs)")
        XCTAssertFalse(msgs.contains("No se pudo abrir el micrófono"), "el fallo es del disco, el mensaje culpa al micrófono (DictationController.swift:~139)")
    }

    /// E16 · disco lleno al guardar la fila: el dictado se pega pero la fila se pierde sin aviso.
    func testDiskFullOnHistoryInsert() throws {
        let disk = try SmallDisk(mb: 8); defer { disk.detach() }
        let store = try HistoryStore(url: disk.mount.appendingPathComponent("history.sqlite"))
        try store.insert(RecordingRow(durationMs: 1, modelName: "m", rawResult: "a"))
        try disk.fill(leaveKB: 0)
        let normal = try makeTempDir("resiln")
        let paths = AppPaths(root: normal); try paths.ensureDirectories()
        let big = String(repeating: "palabra ", count: 20_000)         // 160 KB de texto por fila (un dictado largo)
        let sink = FakeSink(); let rec = StateRecorder()
        let c = DictationController(paths: paths, history: store, transcriber: FakeTranscriber(texts: [big]), sink: sink, makeSource: { FakeAudioSource() })
        c.observer = rec
        for _ in 0..<3 { c.perform(.startCapture, at: SystemClock().now); Thread.sleep(forTimeInterval: 0.1); c.perform(.stopAndTranscribe, at: SystemClock().now); _ = c.waitIdle(timeout: 10) }
        let n = try? store.count()
        Harness.note("E16", "disco sin espacio: pegados=\(sink.inserted.count)/3 filas_en_historial=\(String(describing: n)) (1 al inicio) estados=\(rec.snapshot.suffix(3))")
        XCTAssertEqual(n, 4, "se pegó el dictado pero la fila no se guardó y el usuario no recibe ningún aviso (solo `history_insert_failed` en el registro)")
        try? FileManager.default.removeItem(at: normal)
    }

    /// E17 · disco lleno al guardar un ajuste: `createFile` ignora el error y `replaceItemAt` sustituye el archivo bueno por uno truncado.
    func testDiskFullOnSettingsSave() throws {
        let disk = try SmallDisk(mb: 8); defer { disk.detach() }
        let url = disk.mount.appendingPathComponent("settings.json")
        let c = SettingsController(url: url)
        try c.update { $0.vocabulary = (0..<50).map { "termino\($0)" } }                       // ajustes buenos, ya en disco
        let good = SettingsStore.load(from: url)
        XCTAssertEqual(good.settings.vocabulary.count, 50)
        try disk.fill(leaveKB: 1)
        var threw = false
        do { try c.update { $0.vocabulary += (0..<300).map { "otro\($0)-" + String(repeating: "x", count: 40) } } } catch { threw = true }
        let after = SettingsStore.load(from: url)
        Harness.note("E17", "disco lleno al guardar: update lanzó error=\(threw); tras el fallo el archivo: vocabulario=\(after.settings.vocabulary.count) (antes 50) avisos=\(after.issues)")
        XCTAssertEqual(after.settings.vocabulary.count, 50, "el archivo bueno se perdió")
    }
}
