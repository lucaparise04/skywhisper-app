import Foundation
import Combine

/// Rango de fechas del menú de la Biblioteca.
public enum LibraryDateRange: Hashable, Sendable {
    case any, today, yesterday, last7, last30
    case month(year: Int, month: Int)

    public var title: String {
        switch self {
        case .any: return L("daterange.any")
        case .today: return L("daterange.today")
        case .yesterday: return L("daterange.yesterday")
        case .last7: return L("daterange.last7")
        case .last30: return L("daterange.last30")
        case .month(let y, let m):
            let first = Calendar.current.date(from: DateComponents(year: y, month: ((m - 1) % 12) + 1, day: 1)) ?? Date()
            let s = L10n.date(first, es: "LLLL yyyy", en: "LLLL yyyy")
            return s.prefix(1).uppercased() + s.dropFirst()
        }
    }

    /// `[from, to)` en el calendario dado.
    public func bounds(calendar: Calendar, now: Date) -> (from: Date?, to: Date?) {
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        func ago(_ d: Int) -> Date { calendar.date(byAdding: .day, value: -d, to: today)! }
        switch self {
        case .any: return (nil, nil)
        case .today: return (today, tomorrow)
        case .yesterday: return (ago(1), today)
        case .last7: return (ago(6), tomorrow)
        case .last30: return (ago(29), tomorrow)
        case .month(let y, let m):
            let start = calendar.date(from: DateComponents(year: y, month: m, day: 1))!
            return (start, calendar.date(byAdding: .month, value: 1, to: start)!)
        }
    }
}

/// Un día de la lista: cabecera fija («Hoy», «Ayer», «Viernes 11 de septiembre») con su recuento y sus filas.
public struct LibraryDay: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    /// Dictados de ese día que cumplen el filtro (no solo los ya cargados).
    public var count: Int
    public var rows: [RecordingRow]
}

/// Dónde corre el trabajo: en la app, el historial se lee fuera del hilo principal; las pruebas lo ejecutan en el acto.
public struct LibraryDispatch: Sendable {
    public var background: @Sendable (@escaping @Sendable () -> Void) -> Void
    public var main: @Sendable (@escaping @Sendable () -> Void) -> Void
    public static let live = LibraryDispatch(
        background: { work in DispatchQueue.global(qos: .userInitiated).async(execute: work) },
        main: { work in DispatchQueue.main.async(execute: work) })
    public static let immediate = LibraryDispatch(background: { $0() }, main: { $0() })
}

/// La Biblioteca: dictados por día, página a página (cursor de 100), con búsqueda (FTS5) y fechas. Las filas `bench` no salen nunca.
/// Todo lo publicado cambia en el hilo principal; el historial se consulta fuera de él.
public final class LibraryModel: ObservableObject, @unchecked Sendable {
    public static let pageSize = 100

    @Published public private(set) var days: [LibraryDay] = []
    /// Dictados que cumplen la búsqueda y las fechas.
    @Published public private(set) var matching = 0
    /// Todos los dictados de la Biblioteca, sin filtro.
    @Published public private(set) var overall = 0
    @Published public private(set) var hasMore = false
    @Published public private(set) var loading = false
    /// `true` cuando ya llegó la primera página (antes no se sabe si la Biblioteca está vacía).
    @Published public private(set) var loaded = false
    @Published public private(set) var query = ""
    @Published public private(set) var range: LibraryDateRange = .any
    /// Recuento de cada opción del menú de fechas (con la búsqueda puesta). Llega un poco después de la lista.
    @Published public private(set) var rangeCounts: [LibraryDateRange: Int] = [:]
    @Published public private(set) var monthOptions: [LibraryDateRange] = []
    @Published public var selectedId: String?

    public let format: LibraryFormat
    private let history: HistoryStore?
    private let dispatch: LibraryDispatch
    private var rows: [RecordingRow] = []
    private var next: HistoryCursor?
    private var dayCounts: [String: Int] = [:]
    private var generation = 0
    /// «Ver en la Biblioteca»: la fila que tiene que salir en la lista aunque no esté en la primera página (se usa una sola vez, en el siguiente `reload`).
    private var pinnedId: String?
    /// Tope de filas que `reveal` trae de golpe hasta llegar a la pedida; más allá, la fila no sale (no se llena la memoria por una).
    static let maxReveal = 5_000

    public init(history: HistoryStore?, format: LibraryFormat = LibraryFormat(), dispatch: LibraryDispatch = .live) {
        self.history = history; self.format = format; self.dispatch = dispatch
    }

    public var isFiltered: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty || range != .any }
    public var flatRows: [RecordingRow] { rows }
    public var selected: RecordingRow? { selectedId.flatMap { id in rows.first { $0.id == id } } }
    /// «10.248 dictados» o, con filtro, «290 de 10.248 dictados».
    public var subtitle: String {
        isFiltered ? L("library.countOfTotal", format.count(matching), format.dictations(overall)) : format.dictations(overall)
    }

    private var filter: HistoryFilter {
        var f = HistoryFilter.library.withPrefix()      // la ventana busca por prefijo; la comprobación exacta de la migración es otra
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { f.text = q }
        let b = range.bounds(calendar: format.calendar, now: format.now())
        f.from = b.from; f.to = b.to
        return f
    }

    // MARK: acciones

    public func setQuery(_ text: String) { guard text != query else { return }; query = text; pinnedId = nil; reload() }
    public func setRange(_ r: LibraryDateRange) { guard r != range else { return }; range = r; pinnedId = nil; reload() }
    public func clearFilters() { query = ""; range = .any; pinnedId = nil; reload() }

    /// Vuelve a pedir la primera página con el filtro de ahora (un dictado nuevo, una búsqueda). Conserva la fila elegida si sigue ahí.
    public func reload() {
        guard let history else { return }
        generation += 1
        let gen = generation, f = filter, fmt = format, q = query
        let pin = pinnedId; pinnedId = nil
        loading = true
        dispatch.background { [weak self] in
            var page = try? history.page(after: nil, limit: Self.pageSize, filter: f)
            // La fila pedida no está en las primeras 100 → se trae la lista entera hasta ella (cuenta de las más nuevas que ella).
            if let pin, !(page?.rows.contains { $0.id == pin } ?? false), page?.next != nil,
               let target = (try? history.fetch(ids: [pin]))?.first, target.source != "bench" {
                var upTo = f; upTo.from = max(f.from ?? target.createdAt, target.createdAt)
                if let n = try? history.count(filter: upTo), n > Self.pageSize, n <= Self.maxReveal {
                    page = try? history.page(after: nil, limit: n, filter: f)
                }
            }
            let got = page?.rows ?? [], next = page?.next
            let matching = next == nil ? got.count : ((try? history.count(filter: f)) ?? got.count)
            let overall = (try? history.count(filter: .library)) ?? matching
            let counts = Self.dayCounts(for: got, history: history, filter: f, format: fmt, known: [:])
            self?.dispatch.main { [weak self] in
                guard let self, gen == self.generation else { return }
                self.rows = got; self.next = next; self.dayCounts = counts
                self.matching = matching; self.overall = overall; self.hasMore = next != nil; self.loading = false; self.loaded = true
                self.publishDays()
                if let id = self.selectedId, !got.contains(where: { $0.id == id }) { self.selectedId = nil }
            }
            self?.loadRangeCounts(history: history, query: q, generation: gen)
        }
    }

    /// Siguiente página (al llegar al final de la lista).
    public func loadMore() {
        guard let history, hasMore, !loading, let cursor = next else { return }
        let gen = generation, f = filter, fmt = format, known = dayCounts
        loading = true
        dispatch.background { [weak self] in
            let page = try? history.page(after: cursor, limit: Self.pageSize, filter: f)
            let got = page?.rows ?? []
            let counts = Self.dayCounts(for: got, history: history, filter: f, format: fmt, known: known)
            self?.dispatch.main { [weak self] in
                guard let self, gen == self.generation else { return }
                self.rows += got; self.next = page?.next; self.dayCounts = counts
                self.hasMore = page?.next != nil; self.loading = false
                self.publishDays()
            }
        }
    }

    /// «Ver en la Biblioteca»: quita filtros y elige esa fila; si no está en la primera página, trae la lista hasta ella.
    public func reveal(id: String) {
        query = ""; range = .any; selectedId = id; pinnedId = id
        reload()
    }

    public func selectFirst() { selectedId = rows.first?.id }
    public func selectLast() { selectedId = rows.last?.id; if hasMore { loadMore() } }
    /// ↑ ↓ del teclado: `offset` = −1 o +1 sobre la lista plana (de más nuevo a más viejo).
    public func moveSelection(_ offset: Int) {
        guard !rows.isEmpty else { return }
        guard let id = selectedId, let i = rows.firstIndex(where: { $0.id == id }) else { selectedId = rows.first?.id; return }
        let j = min(max(0, i + offset), rows.count - 1)
        selectedId = rows[j].id
        if j >= rows.count - 5 { loadMore() }
    }

    // MARK: de apoyo

    private func publishDays() {
        var out: [LibraryDay] = []
        for r in rows {
            let key = format.dayKey(r.createdAt)
            if out.last?.id == key { out[out.count - 1].rows.append(r) }
            else { out.append(LibraryDay(id: key, title: format.dayTitle(r.createdAt), count: dayCounts[key] ?? 0, rows: [r])) }
        }
        days = out.map { var d = $0; if d.count < d.rows.count { d.count = d.rows.count }; return d }
    }

    /// Recuento total de cada día que sale en `rows` (una consulta por día nuevo; las ya conocidas se reutilizan).
    private static func dayCounts(for rows: [RecordingRow], history: HistoryStore, filter: HistoryFilter, format: LibraryFormat,
                                  known: [String: Int]) -> [String: Int] {
        var out = known
        for r in rows {
            let key = format.dayKey(r.createdAt)
            if out[key] != nil { continue }
            let start = format.calendar.startOfDay(for: r.createdAt)
            let end = format.calendar.date(byAdding: .day, value: 1, to: start)!
            var f = filter; f.from = max(start, filter.from ?? start); f.to = min(end, filter.to ?? end)
            out[key] = (try? history.count(filter: f)) ?? 0
        }
        return out
    }

    /// Recuentos del menú de fechas con la búsqueda puesta; los meses son los que tienen dictados (más nuevo primero).
    private func loadRangeCounts(history: HistoryStore, query: String, generation gen: Int) {
        let fmt = format, now = format.now()
        var base = HistoryFilter.library.withPrefix()
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { base.text = q }
        func n(_ r: LibraryDateRange) -> Int {
            var f = base; let b = r.bounds(calendar: fmt.calendar, now: now); f.from = b.from; f.to = b.to
            return (try? history.count(filter: f)) ?? 0
        }
        var counts: [LibraryDateRange: Int] = [:]
        for r in [LibraryDateRange.any, .today, .yesterday, .last7, .last30] { counts[r] = n(r) }
        var months: [LibraryDateRange] = []
        if let oldest = try? history.oldestCreatedAt() {
            let cal = fmt.calendar
            var c = cal.dateComponents([.year, .month], from: now)
            let stop = cal.dateComponents([.year, .month], from: oldest)
            while let y = c.year, let m = c.month, (y, m) >= (stop.year ?? 0, stop.month ?? 0) {
                let r = LibraryDateRange.month(year: y, month: m)
                let k = n(r)
                if k > 0 { counts[r] = k; months.append(r) }
                c = cal.dateComponents([.year, .month], from: cal.date(byAdding: .month, value: -1, to: cal.date(from: DateComponents(year: y, month: m, day: 1))!)!)
            }
        }
        let finalCounts = counts, finalMonths = months
        dispatch.main { [weak self] in
            guard let self, gen == self.generation else { return }
            self.rangeCounts = finalCounts; self.monthOptions = finalMonths
        }
    }
}
