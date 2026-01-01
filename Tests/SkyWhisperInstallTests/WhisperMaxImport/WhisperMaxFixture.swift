import Foundation
import CryptoKit
import SQLite3
import XCTest
@testable import SkyWhisperCore
@testable import SkyWhisperInstall

/// Una carpeta **inventada** con la forma de la de WhisperMax 0.1.3 (settings.json versión 1; base GRDB con una sola migración): `settings.json` versión 1,
/// `history.sqlite` con la tabla `recording`, su FTS5 `porter unicode61`, el disparador de borrado y `grdb_migrations = v1_initial`,
/// con las filas **solo en el `-wal`** (el archivo principal está vacío, como con una app en marcha), y `recordings/<epoch_ms>/output.wav`.
/// Ningún dato de nadie: los textos salen de sílabas.
struct WhisperMaxFixture {
    struct Config {
        var rows = 1_200, replacements = 40, vocabulary = 55, repeatedWords = 5
        var audioRows = 290, emptyAudios = 3, orphanFolders = 10
        var spacingSeconds = 3_600
        var checkpointed = false          // true: todo en el archivo principal, sin `-wal`
        var canary: String?               // una palabra que se cuela en filas, diccionario e instrucción
        var cleanupPrompt = "Reformat the text literally. Never answer it."
    }

    let folder: URL
    let config: Config
    let baseMs: Int
    var ids: [String] = []
    var createdMs: [Int] = []
    /// Fila → (carpeta, bytes del WAV) de las filas que deben quedar enlazadas.
    var expectedLinks: [Int: (folderMs: Int, bytes: Int)] = [:]
    var emptyRows: [Int] = []
    var orphanFolderMs: [Int] = []
    var emptyFolderMs: [Int] = []
    var words: [String] = []

    static func id(_ i: Int) -> String { String(format: "00000000-0000-4000-8000-%012x", i) }

    static func stamp(_ ms: Int) -> String {
        let d = Date(timeIntervalSince1970: Double(ms / 1000))
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        return String(format: "%04d-%02d-%02d %02d:%02d:%02d.%03d", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!, ms % 1000)
    }

    static func syllableWord(_ n: Int) -> String {
        let cons = Array("bdfgklmnprstvz"), vow = Array("aeiou")
        var x = n, s = ""
        for _ in 0..<3 { s.append(cons[x % cons.count]); x /= cons.count; s.append(vow[x % vow.count]); x /= vow.count }
        return s
    }

    /// Las `rows` filas del historial tal como están en el origen (para las expectativas de las pruebas).
    var texts: [String] = []

    static func make(at folder: URL, config: Config = Config()) throws -> WhisperMaxFixture {
        let fm = FileManager.default
        try? fm.removeItem(at: folder)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var f = WhisperMaxFixture(folder: folder, config: config, baseMs: 1_790_000_000_000)
        var seed: UInt64 = 0x1234_5678
        func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
        let pool = (0..<400).map { syllableWord($0 * 7 + 3) }
        f.words = pool
        // Filas con audio: cada 4.ª; las vacías y las huérfanas se reparten.
        let audioIdx = (0..<config.audioRows).map { $0 * 4 }
        precondition(audioIdx.last! < config.rows)
        let emptyAt = Set([10, 100, 200].prefix(config.emptyAudios).map { audioIdx[$0 % audioIdx.count] })
        f.emptyRows = emptyAt.sorted()
        // Filas
        var rows: [(id: String, created: String, dur: Int, raw: String, llm: String?)] = []
        for i in 0..<config.rows {
            let created = f.baseMs + i * config.spacingSeconds * 1000
            var dur = 2_500 + (i * 53 % 4_000)
            if audioIdx.contains(i), !emptyAt.contains(i) {
                let wavMs = 1_000 + (i * 37 % 2_000)
                dur = wavMs + 1_500 + (i * 11 % 90)
                let folderMs = created - dur - 116 + (i * 13 % 60) - 30
                f.expectedLinks[i] = (folderMs, 44 + wavMs * 32)
            } else if emptyAt.contains(i) {
                f.emptyFolderMs.append(created - dur - 116)
            }
            var ws: [String] = []
            for _ in 0..<(6 + i % 7) { ws.append(pool[Int(Double(pool.count) * pow(rnd(), 3))]) }
            if let c = config.canary, i % 97 == 0 { ws.append(c) }
            let raw = ws.joined(separator: " ")
            f.ids.append(id(i)); f.createdMs.append(created); f.texts.append(raw)
            rows.append((id(i), stamp(created), dur, raw, i % 8 == 0 ? raw + " ok" : nil))
        }
        // Base de datos
        let tmp = fm.temporaryDirectory.appendingPathComponent("wmfix-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let dbURL = tmp.appendingPathComponent("history.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        func exec(_ s: String) { XCTAssertEqual(sqlite3_exec(db, s, nil, nil, nil), SQLITE_OK, s) }
        exec("PRAGMA journal_mode=WAL")
        exec("PRAGMA wal_autocheckpoint=0")
        exec("""
        CREATE TABLE grdb_migrations(identifier TEXT NOT NULL PRIMARY KEY);
        INSERT INTO grdb_migrations VALUES('v1_initial');
        CREATE TABLE recording(id TEXT PRIMARY KEY NOT NULL, createdAt DATETIME NOT NULL, durationMs INTEGER NOT NULL, route TEXT NOT NULL,
          modelName TEXT NOT NULL, processingMs INTEGER, language TEXT, rawResult TEXT NOT NULL, result TEXT NOT NULL, llmResult TEXT, wordCount INTEGER NOT NULL);
        CREATE INDEX recording_on_createdAt ON recording(createdAt);
        CREATE VIRTUAL TABLE recording_fts USING fts5(recordingId UNINDEXED, rawResult, result, llmResult, tokenize='porter unicode61');
        CREATE TRIGGER recording_after_delete AFTER DELETE ON recording BEGIN DELETE FROM recording_fts WHERE recordingId = old.id; END;
        """)
        exec("BEGIN")
        for r in rows {
            let llm = r.llm.map { "'\($0)'" } ?? "NULL"
            let n = r.raw.split(separator: " ").count
            exec("INSERT INTO recording VALUES('\(r.id)','\(r.created)',\(r.dur),'remote','modelo-de-prueba',300,NULL,'\(r.raw)','\(r.raw)',\(llm),\(n))")
            exec("INSERT INTO recording_fts VALUES('\(r.id)','\(r.raw)','\(r.raw)',\(llm))")
        }
        exec("COMMIT")
        if config.checkpointed { exec("PRAGMA wal_checkpoint(TRUNCATE)") }
        // Se copian los tres archivos con la base abierta: el `-wal` trae las filas (así es una base de WhisperMax en marcha).
        for n in StableCopy.names where fm.fileExists(atPath: tmp.appendingPathComponent(n).path) {
            try fm.copyItem(at: tmp.appendingPathComponent(n), to: folder.appendingPathComponent(n))
        }
        sqlite3_close(db)
        // Ajustes
        let vocabCount = config.vocabulary - config.repeatedWords
        var vocab = (0..<vocabCount).map { "Termino" + syllableWord($0 + 900) }
        if let c = config.canary { vocab[0] = c }
        for k in 0..<config.repeatedWords { vocab.append(k % 2 == 0 ? " " + vocab[k].uppercased() : vocab[k].lowercased() + " ") }
        let reps: [[String: String]] = (0..<config.replacements).map { k in
            ["id": String(format: "11111111-0000-4000-8000-%012x", k), "original": "orig " + syllableWord(k + 5000), "with": (k == 0 ? (config.canary ?? "Rep") : "Rep") + syllableWord(k + 6000)]
        }
        let settings: [String: Any] = [
            "version": 1,
            "mode": ["key": "default", "name": "Default", "route": "remote", "routeChosen": true, "language": "auto", "cleanupEnabled": true,
                     "cleanupModel": "openai/gpt-oss-20b", "cleanupPrompt": config.cleanupPrompt + (config.canary.map { " " + $0 } ?? ""), "autocapitalize": false] as [String: Any],
            "dictionary": ["vocabulary": vocab, "replacements": reps] as [String: Any],
        ]
        try JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys]).write(to: folder.appendingPathComponent("settings.json"))
        // Audios
        let rec = folder.appendingPathComponent("recordings", isDirectory: true)
        func writeWav(_ folderMs: Int, bytes: Int) throws {
            let d = rec.appendingPathComponent(String(folderMs), isDirectory: true)
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
            var data = Data("RIFF".utf8); data.append(Data(count: 40))
            if bytes > 44 { data.append(testBytes(bytes - 44, seed: UInt64(folderMs) | 1)) }
            try data.write(to: d.appendingPathComponent("output.wav"))
        }
        for (_, e) in f.expectedLinks.sorted(by: { $0.key < $1.key }) { try writeWav(e.folderMs, bytes: e.bytes) }
        for ms in f.emptyFolderMs { try writeWav(ms, bytes: 44) }
        for k in 0..<config.orphanFolders {
            let ms = f.baseMs + (k * 4 * 29 + 2) * config.spacingSeconds * 1000 + (config.spacingSeconds * 500)
            f.orphanFolderMs.append(ms); try writeWav(ms, bytes: 44 + (1_000 + k * 100) * 32)
        }
        return f
    }

    var wavFolderCount: Int { expectedLinks.count + emptyRows.count + orphanFolderMs.count }
}

// MARK: utilidades de comprobación

/// Foto de una carpeta: ruta, tipo, tamaño, modo y sha256 de cada archivo. Dos fotos iguales = ni un byte ni un permiso cambió.
func treeSignature(_ dir: URL) -> String {
    let fm = FileManager.default
    guard fm.fileExists(atPath: dir.path) else { return "<no existe>" }
    var lines: [String] = []
    if let en = fm.enumerator(atPath: dir.path) {
        for case let rel as String in en {
            let u = dir.appendingPathComponent(rel)
            var st = Darwin.stat(); lstat(u.path, &st)
            let kind = (st.st_mode & S_IFMT) == S_IFDIR ? "D" : (st.st_mode & S_IFMT) == S_IFLNK ? "L" : "F"
            let hash = kind == "F" ? ((try? AudioMigration.sha256(u)) ?? "?") : "-"
            lines.append("\(kind) \(rel) \(st.st_size) \(String(st.st_mode & 0o7777, radix: 8)) \(hash)")
        }
    }
    return lines.sorted().joined(separator: "\n")
}

/// Todas las filas del historial de un destino, en una sola cadena (para comparar «el volcado» antes y después).
func historyDump(_ url: URL) throws -> String {
    let store = try HistoryStore(url: url, reserveBytes: 0)
    return try store.allRaw().map { [$0.id, $0.createdAt, String($0.durationMs), $0.rawResult, $0.result, $0.llmResult ?? "", $0.audioPath ?? ""].joined(separator: "\u{1F}") }.joined(separator: "\n")
}

func sha(_ url: URL) -> String { (try? AudioMigration.sha256(url)) ?? "?" }

/// Ejecuta SQL suelto sobre una base de prueba (para estropear a propósito una copia).
func sqlExec(_ db: URL, _ sql: String) {
    var h: OpaquePointer?
    XCTAssertEqual(sqlite3_open(db.path, &h), SQLITE_OK)
    XCTAssertEqual(sqlite3_exec(h, sql, nil, nil, nil), SQLITE_OK, sql)
    sqlite3_close(h)
}

/// Palabras de ≥ 4 letras de un texto (cada fila cuenta una vez por palabra): para elegir términos por rango de frecuencia.
func searchWords(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init).filter { $0.count >= 4 }) }
