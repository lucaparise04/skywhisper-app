import Foundation
import SQLite3

extension HistoryStore {
    /// La fecha más antigua que cumple el filtro (para listar los meses del menú de fechas). `nil` si no hay filas.
    public func oldestCreatedAt(filter: HistoryFilter = .library) throws -> Date? {
        lockFlushing(); defer { lock.unlock() }
        var out: Date?
        let ex = filter.excludeSources.sorted()
        let sql = "SELECT min(createdAt) FROM recording" + (ex.isEmpty ? "" : " WHERE source NOT IN (\(ex.map { _ in "?" }.joined(separator: ",")))")
        try withStatement(sql) { st in
            for (i, b) in ex.enumerated() { bindText(st, Int32(i + 1), b) }
            if sqlite3_step(st) == SQLITE_ROW, let t = text(st, 0) { out = HistoryStore.dateFormat.date(from: t) }
        }
        return out
    }
}
