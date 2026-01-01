import Foundation
import os

/// Valor permitido en el registro. **Nunca texto libre**: solo números y códigos cortos.
public enum LogValue: Equatable, Sendable {
    case int(Int)
    case double(Double)
    /// Identificador corto `[a-z0-9_.:-]{1,40}` (idioma, resultado, código de error). Cualquier otra cosa
    /// (una frase dictada, una palabra del diccionario) se sustituye por `<redactado>`.
    case code(String)

    var rendered: String {
        switch self {
        case .int(let v): return String(v)
        case .double(let v): return String(format: "%.3f", v)
        // Una frase de `EngineError` (lo que pasa el controlador del dictado) se registra como su código; cualquier otro texto, redactado.
        case .code(let s): return LogValue.isCode(s) ? s : (EngineError.code(forDescription: s) ?? "<redactado>")
        }
    }

    static func isCode(_ s: String) -> Bool {
        guard (1...40).contains(s.utf8.count) else { return false }
        return s.utf8.allSatisfy { ($0 >= 0x61 && $0 <= 0x7a) || ($0 >= 0x30 && $0 <= 0x39) || "_.:-".utf8.contains($0) }
    }
}

public enum LogCategory: String, Sendable {
    case app, asr, audio, cleanup, hotkey, insertion, permissions, pill, pipeline, storage
}

/// Registro en `os.Logger` y en archivo con rotación (4 archivos de 5 MB). Modo 600.
public final class Log: @unchecked Sendable {
    private let logger: Logger
    private let category: LogCategory
    private let sink: FileSink?

    public init(category: LogCategory, directory: URL?, maxBytes: Int = 5 * 1024 * 1024, files: Int = 4) {
        self.category = category
        self.logger = Logger(subsystem: "com.scalasai.skywhisper", category: category.rawValue)
        self.sink = directory.map { FileSink.shared(for: $0, maxBytes: maxBytes, files: files) }
    }

    /// `event` es un literal del código (no puede venir de datos del usuario).
    public func info(_ event: StaticString, _ fields: [String: LogValue] = [:]) { write("info", event, fields) }
    public func error(_ event: StaticString, _ fields: [String: LogValue] = [:]) { write("error", event, fields) }

    private func write(_ level: String, _ event: StaticString, _ fields: [String: LogValue]) {
        let kv = fields.keys.sorted().map { "\($0)=\(fields[$0]!.rendered)" }.joined(separator: " ")
        let line = "\(level) \(category.rawValue) \(event)" + (kv.isEmpty ? "" : " " + kv)
        logger.log("\(line, privacy: .public)")
        sink?.append(line)
    }
}

final class FileSink: @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var sinks: [String: FileSink] = [:]

    static func shared(for dir: URL, maxBytes: Int, files: Int) -> FileSink {
        lock.lock(); defer { lock.unlock() }
        if let s = sinks[dir.path] { return s }
        let s = FileSink(dir: dir, maxBytes: maxBytes, files: files)
        sinks[dir.path] = s
        return s
    }

    private let dir: URL
    private let maxBytes: Int
    private let files: Int
    private let q = DispatchQueue(label: "skywhisper.log")
    private let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    private init(dir: URL, maxBytes: Int, files: Int) {
        self.dir = dir; self.maxBytes = maxBytes; self.files = max(1, files)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
    }

    private var current: URL { dir.appendingPathComponent("skywhisper.log") }

    func append(_ line: String) {
        q.sync {
            let fm = FileManager.default
            let size = (try? fm.attributesOfItem(atPath: current.path)[.size] as? Int) ?? 0
            if size >= maxBytes { rotate() }
            if !fm.fileExists(atPath: current.path) {
                fm.createFile(atPath: current.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let h = try? FileHandle(forWritingTo: current) else { return }
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: Data("\(formatter.string(from: Date())) \(line)\n".utf8))
        }
    }

    private func rotate() {
        let fm = FileManager.default
        let last = dir.appendingPathComponent("skywhisper.log.\(files - 1)")
        try? fm.removeItem(at: last)
        if files > 2 {
            for i in stride(from: files - 2, through: 1, by: -1) {
                let from = dir.appendingPathComponent("skywhisper.log.\(i)")
                let to = dir.appendingPathComponent("skywhisper.log.\(i + 1)")
                if fm.fileExists(atPath: from.path) { try? fm.moveItem(at: from, to: to) }
            }
        }
        if files > 1 { try? fm.moveItem(at: current, to: dir.appendingPathComponent("skywhisper.log.1")) }
        else { try? fm.removeItem(at: current) }
    }
}
