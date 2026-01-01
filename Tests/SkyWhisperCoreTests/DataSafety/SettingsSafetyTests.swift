import Foundation
import XCTest
@testable import SkyWhisperCore

/// Ajustes: I8 (copias y recuperación), I9 (dos escritores, instancia única), M2 (sustitución sin id), M7 (sin restos).
final class SettingsSafetyTests: XCTestCase {
    private func settingsDir(_ n: String = "safes") throws -> (URL, URL) {
        let dir = try makeTempDir(n); return (dir, dir.appendingPathComponent("settings.json"))
    }
    private func names(_ dir: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() }

    // MARK: I8

    /// Cada rotura deja su copia, ninguna se pisa (control +: la primera sigue intacta tras la segunda y la tercera).
    func testEveryUnreadableFileKeepsItsOwnCopy() throws {
        let (dir, url) = try settingsDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let t = Date(timeIntervalSince1970: 1_780_000_000)
        let bodies = ["{primera-rotura", "{segunda-rotura", "{tercera-rotura"]
        for b in bodies {
            try Data(b.utf8).write(to: url)
            let c = SettingsController(url: url, now: { t }); try c.update { $0.language = "it" }
            Thread.sleep(forTimeInterval: 1.1)            // las copias fechadas usan la hora de la anterior: que sean distintas
        }
        let copies = names(dir).filter { $0.hasPrefix("settings.json.ilegible") }
        XCTAssertEqual(copies.count, 3, "una copia por rotura: \(copies)")
        let contents = Set(try copies.map { try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8) })
        XCTAssertEqual(contents, Set(bodies), "las tres roturas, completas")
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("settings.json.ilegible"), encoding: .utf8), "{tercera-rotura", "`.ilegible` es la última")
    }

    /// Una copia buena por día, las 7 últimas; la de cada día es el estado bueno más reciente de ese día.
    func testDailyGoodCopyKeepsLastSeven() throws {
        let (dir, url) = try settingsDir(); defer { try? FileManager.default.removeItem(at: dir) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
        let day0 = cal.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))!
        var now = day0
        let c = SettingsController(url: url, now: { now })
        for d in 0..<10 {
            now = cal.date(byAdding: .day, value: d, to: day0)!
            try c.update { $0.vocabulary = ["palabra-del-dia-\(d)"] }
            try c.update { $0.vocabulary.append("segunda-\(d)") }      // dos cambios el mismo día: queda UNA copia, la última
        }
        let good = names(dir).filter { $0.hasPrefix("settings.json.bueno-") }
        XCTAssertEqual(good, (3..<10).map { "settings.json.bueno-2026-06-" + String(format: "%02d", $0 + 1) }, "las 7 últimas: \(good)")
        let last = try String(contentsOf: dir.appendingPathComponent("settings.json.bueno-2026-06-10"), encoding: .utf8)
        XCTAssertTrue(last.contains("segunda-9"), "la copia del día lleva lo último de ese día")
    }

    /// Roto el archivo y con una copia buena: se recupera y se DICE; el roto queda guardado.
    func testRecoveryUsesNewestGoodCopyAndSaysSo() throws {
        let (dir, url) = try settingsDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let c0 = SettingsController(url: url)
        try c0.update { $0.vocabulary = ["uno", "dos"]; $0.language = "it" }
        try Data("{roto".utf8).write(to: url)
        let notices = NoticeCenter()
        let c = SettingsController(url: url, notices: notices)
        XCTAssertEqual(c.settings.vocabulary, ["uno", "dos"]); XCTAssertEqual(c.settings.language, "it")
        XCTAssertNotNil(c.recovery?.goodCopyDay)
        XCTAssertEqual(SettingsStore.load(from: url).settings.vocabulary, ["uno", "dos"], "el archivo vivo vuelve a estar bien en disco")
        let n = try XCTUnwrap(notices.items.first { $0.key == "settings.recovered" })
        XCTAssertTrue(n.message.contains("copia buena") && n.message.contains("settings.json.ilegible"), n.message)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("settings.json.ilegible"), encoding: .utf8), "{roto")
        // Control −: sin ninguna copia buena, se avisa distinto y NO se inventa nada.
        let (dir2, url2) = try settingsDir(); defer { try? FileManager.default.removeItem(at: dir2) }
        try Data("{roto".utf8).write(to: url2)
        let n2 = NoticeCenter(); let c2 = SettingsController(url: url2, notices: n2)
        XCTAssertNil(c2.recovery?.goodCopyDay); XCTAssertEqual(c2.settings, Settings())
        XCTAssertTrue(try XCTUnwrap(n2.items.first).message.contains("no había una copia buena"))
    }

    /// Si falla el guardado, el usuario lo ve (también en las llamadas con `try?`) y los ajustes de antes siguen intactos.
    func testSaveFailureIsShownAndKeepsOldFile() throws {
        let (dir, url) = try settingsDir(); defer { chmod(dir.path, 0o700); try? FileManager.default.removeItem(at: dir) }
        let notices = NoticeCenter(); let c = SettingsController(url: url, notices: notices)
        try c.update { $0.vocabulary = ["a"] }
        chmod(dir.path, 0o500)
        XCTAssertThrowsError(try c.update { $0.vocabulary = ["a", "b"] })
        XCTAssertTrue(notices.items.contains { $0.key == "settings.save-failed" })
        chmod(dir.path, 0o700)
        XCTAssertEqual(SettingsStore.load(from: url).settings.vocabulary, ["a"])
        try c.update { $0.vocabulary = ["a", "b"] }
        XCTAssertFalse(notices.items.contains { $0.key == "settings.save-failed" }, "el aviso se va al guardar bien")
    }

    // MARK: I9

    /// Dos controladores (dos copias de la app) cambian cosas distintas a la vez: no se pierde ninguna de los 50 cambios cruzados.
    func testTwoControllersNeverLoseEachOthersChanges() throws {
        let (dir, url) = try settingsDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = SettingsController(url: url), b = SettingsController(url: url)
        DispatchQueue.concurrentPerform(iterations: 2) { k in
            for i in 0..<25 { try? (k == 0 ? a : b).update { $0.vocabulary.append("\(k)-\(i)") } }
        }
        let disk = SettingsStore.load(from: url).settings.vocabulary
        XCTAssertEqual(Set(disk).count, 50, "50 cambios de dos escritores, todos en disco: \(disk.count)")
    }

    /// El cambio de otro proceso llega también a los ajustes vivos y a los suscriptores (no solo al archivo).
    func testOtherWritersChangeReachesLiveSettingsAndSubscribers() throws {
        let (dir, url) = try settingsDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = SettingsController(url: url), b = SettingsController(url: url)
        try a.update { $0.vocabulary = ["de-a"] }
        var seen: [Settings] = []
        let sub = b.subscribe { seen.append($0) }; defer { sub.cancel() }
        try b.update { $0.language = "en" }
        XCTAssertEqual(b.settings.vocabulary, ["de-a"], "B vive con lo de A")
        XCTAssertEqual(seen.last?.vocabulary, ["de-a"])
    }

    /// El cerrojo es entre procesos: con el cerrojo tomado desde fuera, `update` espera y no se cuela.
    func testUpdateWaitsForTheInterProcessLock() throws {
        let (dir, url) = try settingsDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let c = SettingsController(url: url)
        try c.update { $0.language = "es" }
        let held = try FileLock.acquire(SettingsFiles.lockURL(url))
        let box = FinishBox()
        let t0 = Date()
        let done = expectation(description: "update termina")
        DispatchQueue.global().async { try? c.update { $0.language = "en" }; box.set(Date()); done.fulfill() }
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertNil(box.value, "con el cerrojo tomado por otro, update no escribe")
        XCTAssertEqual(SettingsStore.load(from: url).settings.language, "es")
        held.release()
        wait(for: [done], timeout: 5)
        XCTAssertGreaterThan(box.value!.timeIntervalSince(t0), 0.55)
        XCTAssertEqual(SettingsStore.load(from: url).settings.language, "en")
    }

    private final class FinishBox: @unchecked Sendable {
        private let l = NSLock(); private var d: Date?
        func set(_ x: Date) { l.lock(); d = x; l.unlock() }
        var value: Date? { l.lock(); defer { l.unlock() }; return d }
    }

    /// Instancia única: la segunda copia con los mismos datos no entra; una carpeta de prueba distinta sí.
    func testSingleInstancePerDataFolder() throws {
        let a = try makeTempDir("safei"), b = try makeTempDir("safei"); defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        guard case .acquired(let first) = InstanceGuard.acquire(root: a) else { return XCTFail("la primera debe entrar") }
        guard case .other(let pid) = InstanceGuard.acquire(root: a) else { return XCTFail("la segunda con los mismos datos NO debe entrar") }
        XCTAssertEqual(pid, getpid(), "dice quién la tiene, para traerla delante")
        guard case .acquired(let test) = InstanceGuard.acquire(root: b) else { return XCTFail("una copia de prueba (SW_DATOS distinto) convive") }
        withExtendedLifetime((first, test)) {}
    }

    /// Con OTRO proceso de verdad: mientras vive tiene el cerrojo; si muere de golpe (kill -9) lo suelta el sistema.
    func testLockIsReleasedWhenTheOwnerProcessDies() throws {
        let a = try makeTempDir("safei"); defer { try? FileManager.default.removeItem(at: a) }
        let lockURL = InstanceGuard.lockURL(for: a)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = ["-e", "use Fcntl q(:flock); open(my $f, q(>>), $ARGV[0]) or die; flock($f, LOCK_EX) or die; $|=1; print qq(ok\\n); sleep 30;", lockURL.path]
        let out = Pipe(); p.standardOutput = out
        try p.run(); defer { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        _ = out.fileHandleForReading.availableData                        // «ok»: ya tiene el cerrojo
        guard case .other = InstanceGuard.acquire(root: a) else { return XCTFail("otro proceso lo tiene: no debe entrar") }
        kill(p.processIdentifier, SIGKILL); p.waitUntilExit()
        guard case .acquired = InstanceGuard.acquire(root: a) else { return XCTFail("el proceso murió: el cerrojo debe quedar libre") }
    }

    // MARK: M2

    func testReplacementWithoutIdIsKeptWithAStableId() throws {
        let (dir, url) = try settingsDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let raw = #"{"version":1,"dictionary":{"replacements":[{"original":"a","with":"b"},{"original":"a","with":"b"},{"id":"u1","original":"x","with":"y"},{"original":"z"}]}}"#
        try Data(raw.utf8).write(to: url)
        let first = SettingsStore.load(from: url, assignMissingIds: true), again = SettingsStore.load(from: url, assignMissingIds: true)
        XCTAssertEqual(first.settings.replacements, again.settings.replacements, "el id derivado es el mismo en cada lectura y en cada proceso")
        XCTAssertEqual(Set(first.settings.replacements.map(\.id)).count, 3, "las dos iguales reciben ids distintos")
        XCTAssertEqual(first.issues.filter { if case .replacementIdAssigned = $0 { return true } else { return false } }.count, 2)
        XCTAssertEqual(first.issues.filter { if case .replacementDropped = $0 { return true } else { return false } }.count, 1, "la que no tiene ni `with` sigue descartándose, como antes")
        // Lectura de fábrica (sin asignar): igual que antes, las descarta con su aviso.
        XCTAssertEqual(SettingsStore.load(from: url).settings.replacements.map(\.id), ["u1"])
        let c = SettingsController(url: url)
        try c.update { $0.vocabulary = ["v"] }
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "\"original\" : \"a\"").count - 1, 2, "las dos sustituciones sin id siguen en el archivo")
        let reread = SettingsStore.load(from: url)
        XCTAssertEqual(reread.settings.replacements.count, 3)
        XCTAssertFalse(reread.issues.contains { if case .replacementDropped(_, "missing_id") = $0 { return true } else { return false } }, "y ahora llevan id")
    }

    // MARK: M7

    func testFailedWriteLeavesNoTempFile() throws {
        let (dir, url) = try settingsDir(); defer { chmod(dir.path, 0o700); try? FileManager.default.removeItem(at: dir) }
        let c = SettingsController(url: url)
        try c.update { $0.vocabulary = ["a"] }
        // Un resto de versiones anteriores desaparece con el siguiente guardado.
        FileManager.default.createFile(atPath: dir.appendingPathComponent(".settings.json.tmp").path, contents: Data("viejo".utf8))
        try c.update { $0.vocabulary = ["a", "b"] }
        XCTAssertFalse(names(dir).contains(".settings.json.tmp"))
        // Disco lleno (imagen de 8 MB): el guardado falla y no queda ningún `.tmp`.
        let disk = try SmallDisk(mb: 8); defer { disk.detach() }
        let c2 = SettingsController(url: disk.mount.appendingPathComponent("settings.json"))
        try c2.update { $0.vocabulary = ["a"] }
        // Lleno de verdad (`leaveKB: 0`): con `leaveKB: 1` aún cabía un archivo de 4 KB (medido 20 de 20) y el guardado de 20 KB fallaba o no según
        // lo que APFS liberara al borrar el último relleno a medias (1 de cada 4 veces en la suite entera). Se llena hasta que ni 4 KB caben.
        try disk.fill(leaveKB: 0)
        let probe = disk.mount.appendingPathComponent("sonda.bin")
        let probeFits = FileManager.default.createFile(atPath: probe.path, contents: Data(repeating: 2, count: 4096))
        try? FileManager.default.removeItem(at: probe)
        XCTAssertFalse(probeFits, "el disco de prueba tiene que estar lleno antes de guardar (ni un archivo de 4 KB cabe)")
        XCTAssertThrowsError(try c2.update { $0.vocabulary += (0..<400).map { "otro\($0)-" + String(repeating: "x", count: 40) } })
        let left = ((try? FileManager.default.contentsOfDirectory(atPath: disk.mount.path)) ?? []).filter { $0.contains(".tmp") }
        XCTAssertEqual(left, [], "sin restos tras un guardado fallido")
        XCTAssertEqual(SettingsStore.load(from: disk.mount.appendingPathComponent("settings.json")).settings.vocabulary, ["a"])
    }
}
