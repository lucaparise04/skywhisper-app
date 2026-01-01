import Foundation
import Combine

/// Una línea del registro ya entendida. Nunca lleva texto dictado: el archivo solo guarda códigos y cifras.
public struct LogEntry: Equatable, Identifiable, Sendable {
    public var id: Int
    public var date: Date?
    public var level: String
    public var category: String
    public var event: String
    public var fields: String
    public var raw: String
    public var isError: Bool { level == "error" }
    /// La parte, traducida («Dictado», «Motor»…).
    public var part: String { LogCatalog.part(category) }
    /// La frase («Toque corto: no se transcribe»); un código que no está en el catálogo se enseña tal cual.
    public var message: String { LogCatalog.message(event: event, fields: fields) }
}

/// Lo que Registros enseña de cada línea del archivo: el nombre de la parte y la frase de cada código, en el idioma de la interfaz (tabla `Logs`).
/// El archivo de registro y sus códigos NO se traducen: solo la frase que se enseña. Un código sin frase se enseña tal cual.
public enum LogCatalog {
    /// «Dictado», «Motor»…: la parte (la categoría del archivo) traducida; una categoría desconocida se enseña tal cual.
    public static func part(_ category: String) -> String { L10n.lookup("logs.part.\(category)") ?? category }

    /// La frase de un código del registro («Toque corto: no se transcribe»); clave `logs.msg.<código>`.
    public static func message(event: String, fields: String) -> String {
        if event == "capture_discarded" {
            let why = fields.split(separator: " ").first { $0.hasPrefix("why=") }.map { String($0.dropFirst(4)) } ?? ""
            return L10n.lookup("logs.discard.\(why)") ?? L("logs.discard.unknown")
        }
        return L10n.lookup("logs.msg.\(event)") ?? event
    }
}

/// Registros en vivo: lee `logs/skywhisper.log` (y los rotados al abrir) y deja filtrar. Quien lo enseña llama a `poll()` cada segundo.
public final class LogModel: ObservableObject {
    @Published public private(set) var entries: [LogEntry] = []
    @Published public var selectedPart: String?       // nil = todas las partes
    @Published public var onlyErrors = false
    @Published public var search = ""

    public static let maxEntries = 5_000
    public static let maxVisible = 500
    private static let initialBytesPerFile = 1_000_000

    private let directory: URL
    private let timeZone: TimeZone
    private var offset: UInt64 = 0
    private var nextID = 0
    private var buffer = Data()
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private let isoPlain = ISO8601DateFormatter()

    public init(directory: URL, timeZone: TimeZone = .current) {
        self.directory = directory; self.timeZone = timeZone
        loadAll()
    }

    private var current: URL { directory.appendingPathComponent("skywhisper.log") }

    // MARK: lectura

    /// Lee los rotados (`.3` a `.1`) y el actual. Solo el final de cada uno: lo viejo no hace falta para ver lo que pasa.
    public func loadAll() {
        entries = []; nextID = 0; buffer = Data(); offset = 0
        var parsed: [LogEntry] = []
        for name in ["skywhisper.log.3", "skywhisper.log.2", "skywhisper.log.1"] {
            parsed += parse(tail(of: directory.appendingPathComponent(name)).data)
        }
        let cur = tail(of: current)
        parsed += parse(cur.data)
        offset = cur.endOffset
        entries = Array(parsed.suffix(Self.maxEntries))
    }

    /// Lee lo nuevo del archivo actual. Devuelve cuántas líneas entraron. Si el archivo rotó (es más corto que lo ya leído), empieza de nuevo.
    @discardableResult
    public func poll() -> Int {
        let size = (try? FileManager.default.attributesOfItem(atPath: current.path)[.size] as? UInt64) ?? nil
        guard let size else { return 0 }
        if size < offset { loadAll(); return entries.count }
        if size == offset { return 0 }
        guard let h = try? FileHandle(forReadingFrom: current) else { return 0 }
        defer { try? h.close() }
        try? h.seek(toOffset: offset)
        guard let data = try? h.readToEnd(), !data.isEmpty else { return 0 }
        offset += UInt64(data.count)
        let fresh = parse(data)
        entries = Array((entries + fresh).suffix(Self.maxEntries))
        return fresh.count
    }

    private func tail(of url: URL) -> (data: Data, endOffset: UInt64) {
        guard let h = try? FileHandle(forReadingFrom: url) else { return (Data(), 0) }
        defer { try? h.close() }
        guard let size = try? h.seekToEnd() else { return (Data(), 0) }
        let start = size > UInt64(Self.initialBytesPerFile) ? size - UInt64(Self.initialBytesPerFile) : 0
        try? h.seek(toOffset: start)
        var data = (try? h.readToEnd()) ?? Data()
        if start > 0, let nl = data.firstIndex(of: 0x0a) { data = data.subdata(in: data.index(after: nl)..<data.endIndex) }   // la primera línea llega cortada
        return (data, size)
    }

    /// Parte en líneas completas; lo que quede sin salto de línea espera a la siguiente lectura.
    private func parse(_ data: Data) -> [LogEntry] {
        buffer.append(data)
        guard let lastNL = buffer.lastIndex(of: 0x0a) else { return [] }
        let complete = buffer.subdata(in: buffer.startIndex..<buffer.index(after: lastNL))
        buffer = buffer.subdata(in: buffer.index(after: lastNL)..<buffer.endIndex)
        var out: [LogEntry] = []
        for line in String(decoding: complete, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true) {
            out.append(entry(String(line)))
        }
        return out
    }

    /// «2026-12-15T12:41:51.960Z info pipeline capture_discarded why=tap_too_short»
    func entry(_ line: String) -> LogEntry {
        defer { nextID += 1 }
        let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 4, let d = iso.date(from: parts[0]) ?? isoPlain.date(from: parts[0]) else {
            return LogEntry(id: nextID, date: nil, level: "info", category: "", event: line, fields: "", raw: line)
        }
        return LogEntry(id: nextID, date: d, level: parts[1], category: parts[2], event: parts[3], fields: parts.count > 4 ? parts[4] : "", raw: line)
    }

    // MARK: lo que se enseña

    public func timeText(_ e: LogEntry) -> String {
        guard let d = e.date else { return "" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone; f.dateFormat = "HH:mm:ss.SSS"
        return f.string(from: d)
    }

    /// La ayuda emergente de la frase de una fila: la frase entera, aunque la columna la corte.
    public func messageHelp(_ e: LogEntry) -> String { e.message }

    /// Partes con líneas y su recuento (solo las que tengan), para el menú.
    public var partCounts: [(category: String, title: String, count: Int)] {
        var n: [String: Int] = [:]
        for e in entries where !e.category.isEmpty { n[e.category, default: 0] += 1 }
        return n.map { ($0.key, LogCatalog.part($0.key), $0.value) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Todo lo que cumple los filtros.
    public var matching: [LogEntry] {
        let q = Spanish.fold(search)
        return entries.filter { e in
            (selectedPart == nil || e.category == selectedPart) && (!onlyErrors || e.isError)
                && (q.isEmpty || Spanish.fold("\(e.message) \(e.event) \(e.fields) \(e.part)").contains(q))
        }
    }

    /// Lo que se ve: las últimas `maxVisible` de las que cumplen.
    public var visible: [LogEntry] { Array(matching.suffix(Self.maxVisible)) }

    /// «35 líneas»; si hay más de las que se enseñan, «Últimas 500 de 5.000 líneas» (antes el recuento decía 5.000 y la lista llevaba 500).
    public var countText: String {
        let n = matching.count
        return n > Self.maxVisible ? L("logs.countCut", Spanish.group(Self.maxVisible), Lcount("logs.lines", n)) : Lcount("logs.lines", n)
    }

    /// Estados vacíos: sin ningún registro, o solo errores y no hay ninguno.
    public enum EmptyState: Equatable { case noLogs, noErrors, noMatches }
    public var emptyState: EmptyState? {
        if entries.isEmpty { return .noLogs }
        if !visible.isEmpty { return nil }
        return onlyErrors && selectedPart == nil && search.trimmingCharacters(in: .whitespaces).isEmpty ? .noErrors : .noMatches
    }

    /// «Copiar los visibles»: las líneas tal cual están en el archivo.
    public var visibleText: String { visible.map(\.raw).joined(separator: "\n") }
}
