import Foundation
import XCTest
@testable import SkyWhisperCore

/// 4. Ajustes: un ajuste del usuario nunca se pierde.
final class SettingsResilienceTests: XCTestCase {
    private func goodFile(_ dir: URL, vocab: Int = 40, reps: Int = 12) throws -> URL {
        let url = dir.appendingPathComponent("settings.json")
        let c = SettingsController(url: url)
        try c.update { $0.vocabulary = (0..<vocab).map { "palabra\($0)" }; $0.replacements = (0..<reps).map { Replacement(original: "o\($0)", with: "c\($0)") }; $0.language = "it" }
        return url
    }

    /// S01 · archivo truncado (un corte de luz a media escritura): se pierde TODO el diccionario en el siguiente ajuste.
    func testTruncatedJSONThenAnyChange() throws {
        let dir = try makeTempDir("resils"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try goodFile(dir)
        let data = try Data(contentsOf: url)
        try data.prefix(data.count - 3).write(to: url)                              // sin la llave final
        let c = SettingsController(url: url)
        let issues = c.issues
        try c.update { $0.autocapitalize = true }                                    // El usuario cambia un interruptor cualquiera
        let after = SettingsStore.load(from: url).settings
        let aside = (try? Data(contentsOf: dir.appendingPathComponent("settings.json.ilegible")))?.count ?? -1
        Harness.note("S01", "JSON truncado: avisos al cargar=\(issues); tras cambiar un interruptor: vocabulario=\(after.vocabulary.count) (era 40), sustituciones=\(after.replacements.count) (era 12), idioma=\(after.language) (era it); copia .ilegible=\(aside) bytes")
        XCTAssertEqual(after.vocabulary.count, 40, "el diccionario del usuario desaparece del archivo vivo; solo queda en .ilegible, que nadie le enseña")
    }

    /// S02 · segunda corrupción: `.ilegible` ya existe y NO se vuelve a escribir (la primera copia se conserva, la segunda se pierde).
    func testSecondCorruptionIsNotKept() throws {
        let dir = try makeTempDir("resils"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        try Data("{\"dictionary\": {\"vocabulary\": [\"primera\"".utf8).write(to: url)
        let c1 = SettingsController(url: url); try c1.update { $0.language = "es" }
        try Data("{\"dictionary\": {\"vocabulary\": [\"SEGUNDA-IMPORTANTE\"".utf8).write(to: url)    // otra rotura, semanas después
        let c2 = SettingsController(url: url); try c2.update { $0.language = "en" }
        let aside = String(decoding: (try? Data(contentsOf: dir.appendingPathComponent("settings.json.ilegible"))) ?? Data(), as: UTF8.self)
        Harness.note("S02", ".ilegible tras dos roturas contiene la segunda=\(aside.contains("SEGUNDA-IMPORTANTE")) primera=\(aside.contains("primera"))")
        XCTAssertTrue(aside.contains("SEGUNDA-IMPORTANTE"), "la segunda copia ilegible se descarta en silencio")
    }

    /// S03 · archivo vacío (0 bytes).
    func testEmptyFile() throws {
        let dir = try makeTempDir("resils"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try goodFile(dir)
        FileManager.default.createFile(atPath: url.path, contents: Data())
        let c = SettingsController(url: url)
        let issues = c.issues
        try c.update { $0.language = "es" }
        let aside = FileManager.default.fileExists(atPath: dir.appendingPathComponent("settings.json.ilegible").path)
        Harness.note("S03", "archivo de 0 bytes: avisos=\(issues); idioma tras el cambio=\(SettingsStore.load(from: url).settings.language); copia .ilegible creada=\(aside)")
        XCTAssertTrue(aside || !issues.contains(.unreadable) == false)
    }

    /// S04 · de solo lectura: archivo 444 y carpeta 555.
    func testReadOnly() throws {
        let dir = try makeTempDir("resils"); defer { chmod(dir.path, 0o700); try? FileManager.default.removeItem(at: dir) }
        let url = try goodFile(dir)
        chmod(url.path, 0o444)
        let c = SettingsController(url: url)
        var fileRO = "ok (reemplaza el archivo igual)"
        do { try c.update { $0.language = "en" } } catch { fileRO = "lanza \(error)" }
        let afterFile = SettingsStore.load(from: url).settings.language
        chmod(url.path, 0o600); chmod(dir.path, 0o500)
        var dirRO = "ok"
        do { try c.update { $0.language = "es" } } catch { dirRO = "lanza error" }
        let live = c.settings.language, disk = SettingsStore.load(from: url).settings.language
        chmod(dir.path, 0o700)
        Harness.note("S04", "archivo 444: \(fileRO), en disco=\(afterFile) · carpeta 555: \(dirRO); vivo=\(live) disco=\(disk) (deben coincidir)")
        XCTAssertEqual(live, disk)
    }

    /// S05 · dos escritores (dos copias de la app, o la app y una herramienta): el segundo pisa con su copia vieja el cambio del primero.
    func testTwoWritersLoseUpdates() throws {
        let dir = try makeTempDir("resils"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try goodFile(dir, vocab: 0, reps: 0)
        let a = SettingsController(url: url), b = SettingsController(url: url)       // dos procesos, cada uno con lo leído al arrancar
        try a.update { $0.vocabulary.append("palabra-de-A") }
        try b.update { $0.language = "en" }                                          // B cambia otra cosa
        let disk = SettingsStore.load(from: url).settings
        Harness.note("S05", "A añadió 'palabra-de-A'; B cambió el idioma. En disco: vocabulario=\(disk.vocabulary) idioma=\(disk.language)")
        XCTAssertEqual(disk.vocabulary, ["palabra-de-A"], "el cambio de A se pierde: B escribe sus ajustes vivos enteros sin releer el archivo")
    }

    /// S06 · control positivo del instrumento: un solo proceso con 8 hilos y 25 cambios cada uno no pierde ninguno.
    func testOneProcessManyThreadsLosesNothing() throws {
        let dir = try makeTempDir("resils"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        let c = SettingsController(url: url)
        DispatchQueue.concurrentPerform(iterations: 8) { t in for i in 0..<25 { try? c.update { $0.vocabulary.append("t\(t)-\(i)") } } }
        let n = SettingsStore.load(from: url).settings.vocabulary.count
        Harness.note("S06", "8 hilos × 25 cambios: en disco=\(n) (esperado 200)")
        XCTAssertEqual(n, 200)
    }

    /// S07 · una sustitución sin `id` (como las de otras apps) se descarta al cargar Y se borra del archivo en el siguiente guardado.
    func testIdlessReplacementIsErased() throws {
        let dir = try makeTempDir("resils"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        let raw = #"{"version":1,"dictionary":{"vocabulary":["a"],"replacements":[{"id":"u1","original":"x","with":"y"},{"original":"sin-id","with":"se pierde"}]}}"#
        try Data(raw.utf8).write(to: url)
        let c = SettingsController(url: url)
        let avisos = c.issues
        try c.update { $0.vocabulary.append("b") }
        let text = try String(contentsOf: url, encoding: .utf8)
        Harness.note("S07", "avisos al cargar=\(avisos); tras guardar, 'sin-id' sigue en el archivo=\(text.contains("sin-id"))")
        XCTAssertTrue(text.contains("sin-id"), "la sustitución sin id se borra del archivo sin avisar al usuario")
    }

    /// S08 · control positivo: claves desconocidas (de otra versión o de otra app) sobreviven a un guardado.
    func testUnknownKeysSurvive() throws {
        let dir = try makeTempDir("resils"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        try Data(#"{"version":1,"futuro":{"x":1},"mode":{"key":"default","extra":"si"}}"#.utf8).write(to: url)
        let c = SettingsController(url: url); try c.update { $0.language = "es" }
        let text = try String(contentsOf: url, encoding: .utf8)
        Harness.note("S08", "control +: 'futuro' sobrevive=\(text.contains("futuro")) 'extra' sobrevive=\(text.contains("extra"))")
        XCTAssertTrue(text.contains("futuro") && text.contains("extra"))
    }

    /// S09 · diccionario grande: coste de cada cambio (reescribe todo) y de cada lectura.
    func testBigDictionaryCost() throws {
        let dir = try makeTempDir("resils"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        let c = SettingsController(url: url)
        try c.update { $0.vocabulary = (0..<5000).map { "termino-largo-número-\($0)" }; $0.replacements = (0..<2000).map { Replacement(original: "o\($0)", with: "c\($0)") } }
        let t0 = Date()
        for i in 0..<20 { try c.update { $0.language = i % 2 == 0 ? "es" : "en" } }
        let per = Date().timeIntervalSince(t0) / 20 * 1000
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        Harness.note("S09", "5000 términos + 2000 sustituciones (\(size / 1024) KB): \(String(format: "%.0f", per)) ms por cambio de ajuste")
        XCTAssertLessThan(per, 250)
    }
}
