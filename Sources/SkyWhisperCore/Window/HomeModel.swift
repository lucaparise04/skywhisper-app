import Foundation
import Combine

public enum HomePhase: Equatable, Sendable { case ready, preparing, missingPermission, engineProblem }

/// Un permiso para la fila de Inicio (la vista lo arma con `Permissions.status`; el núcleo no conoce AppKit).
public struct PermissionRow: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var purpose: String
    public var granted: Bool
    public init(id: String, title: String, purpose: String, granted: Bool) {
        self.id = id; self.title = title; self.purpose = purpose; self.granted = granted
    }
}

public struct WeekDay: Equatable, Sendable, Identifiable {
    public var start: Date
    public var dictations: Int
    public var isToday: Bool
    public var isMax: Bool
    public var id: Date { start }
}

/// El último dictado real (nunca `bench`). El texto es el final: `llmResult ?? result`.
public struct LastDictationCard: Equatable, Sendable {
    public var id: String
    public var text: String
    public var createdAt: Date
    public var durationMs: Int
    public var wordCount: Int
}

/// Inicio: estado, tecla, uso de hoy y de la semana, último dictado y permisos. Solo lee; no escribe nada.
public final class HomeModel: ObservableObject {
    @Published public private(set) var phase: HomePhase = .preparing
    @Published public private(set) var hotkeyTitle = ""
    @Published public private(set) var todayDictations = 0
    @Published public private(set) var todayWords = 0
    @Published public private(set) var todayMinutes = 0
    @Published public private(set) var week: [WeekDay] = []
    @Published public private(set) var weekDictations = 0
    @Published public private(set) var weekWords = 0
    @Published public private(set) var last: LastDictationCard?
    @Published public private(set) var permissions: [PermissionRow] = []
    /// El estado único del motor (I1): de él salen el cielo, el título y la línea de la barra lateral.
    @Published public private(set) var engine: EngineStatus = .preparing

    private let history: HistoryStore?
    private let hotkey: () -> HotkeySetting
    private let engineReady: () -> Bool
    private let engineStatusNow: (() -> EngineStatus)?
    private let readPermissions: () -> [PermissionRow]
    private let now: () -> Date
    private let calendar: Calendar
    private let region: Locale

    public init(history: HistoryStore?, hotkey: @escaping () -> HotkeySetting, engineReady: @escaping () -> Bool,
                engineStatus: (() -> EngineStatus)? = nil,
                permissions: @escaping () -> [PermissionRow], now: @escaping () -> Date = Date.init, calendar: Calendar = .current, region: Locale = .current) {
        self.history = history; self.hotkey = hotkey; self.engineReady = engineReady; self.engineStatusNow = engineStatus
        self.readPermissions = permissions
        self.now = now; self.calendar = calendar; self.region = region
        reload()
    }

    /// Vuelve a medir todo. Barato: dos consultas por rango y una fila.
    public func reload() {
        permissions = readPermissions()
        hotkeyTitle = HotkeyChoice.title(for: hotkey())
        engine = engineStatusNow?() ?? (engineReady() ? .ready : .preparing)
        // Un permiso que falta manda sobre el motor (es lo primero que el usuario puede arreglar); después, un motor con problema.
        if permissions.contains(where: { !$0.granted }) { phase = .missingPermission }
        else if engine.isProblem { phase = .engineProblem }
        else { phase = engine.isReady ? .ready : .preparing }

        let today = calendar.startOfDay(for: now())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let first = calendar.date(byAdding: .day, value: -6, to: today)!
        let todayStats = (try? history?.stats(from: today, to: tomorrow, timeZone: calendar.timeZone)) ?? HistoryStats()
        let weekStats = (try? history?.stats(from: first, to: tomorrow, timeZone: calendar.timeZone)) ?? HistoryStats()
        todayDictations = todayStats.dictations; todayWords = todayStats.words
        todayMinutes = Int((Double(todayStats.speakingMs) / 60_000).rounded())
        weekDictations = weekStats.dictations; weekWords = weekStats.words

        let key = DateFormatter(); key.locale = Locale(identifier: "en_US_POSIX"); key.timeZone = calendar.timeZone; key.dateFormat = "yyyy-MM-dd"
        var days: [WeekDay] = []
        for i in 0..<7 {
            let d = calendar.date(byAdding: .day, value: i, to: first)!
            days.append(WeekDay(start: d, dictations: weekStats.perDay[key.string(from: d)] ?? 0, isToday: i == 6, isMax: false))
        }
        let top = days.map(\.dictations).max() ?? 0
        week = days.map { var d = $0; d.isMax = top > 0 && d.dictations == top; return d }

        if let row = (try? history?.page(limit: 1, filter: .library))?.rows.first {
            let llm = row.llmResult?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            last = LastDictationCard(id: row.id, text: llm.isEmpty ? row.result : row.llmResult!, createdAt: row.createdAt,
                                     durationMs: row.durationMs, wordCount: row.wordCount)
        } else { last = nil }
    }

    // MARK: textos

    public var heading: String {
        switch phase {
        case .ready: return L("home.heading.ready")
        case .preparing: return L("home.heading.preparing")
        case .missingPermission: return L("home.heading.missingPermission")
        case .engineProblem: return L("home.heading.engineProblem")
        }
    }

    public var tagline: String {
        switch phase {
        case .ready: return L("home.tagline.ready")
        case .preparing: return L("home.tagline.preparing")
        case .engineProblem: return L("home.tagline.engineProblem", engine.message)
        case .missingPermission:
            switch missingPermissions.first?.id {
            case "accessibility": return L("home.tagline.accessibility")
            case "microphone": return L("home.tagline.microphone")
            default: return L("home.tagline.inputMonitoring")
            }
        }
    }

    /// Línea de estado del pie de la barra lateral.
    public var sidebarStatus: String {
        switch phase {
        case .ready: return L("app.sidebar.ready", hotkeyTitle)
        case .preparing: return L("engine.short.preparing")
        case .missingPermission: return L("app.sidebar.missingPermission")
        case .engineProblem: return engine.short
        }
    }

    public var missingPermissions: [PermissionRow] { permissions.filter { !$0.granted } }
    public var showsKey: Bool { phase == .ready }

    /// «2 dictados», «55 palabras», «7 minutos»: el plural y el número del idioma, con un espacio que no parte la línea (`.stringsdict`).
    public var todaySentence: (dictations: String, words: String, minutes: String) {
        (Lcount("home.nb.dictations", todayDictations), Lcount("home.nb.words", todayWords), Lcount("home.nb.minutes", todayMinutes))
    }

    public var weekFootnote: String { L("home.weekFootnote", Lcount("home.nb.dictations", weekDictations), Lcount("home.nb.words", weekWords)) }

    /// «Hoy a las 13:41 · 12,4 s · 24 palabras» / «Today at 1:41 PM · 12.4 s · 24 words» / «Oggi, 13:41 · 12,4 s · 24 parole»
    public func lastMeta(_ card: LastDictationCard) -> String {
        let day: String
        if calendar.isDate(card.createdAt, inSameDayAs: now()) { day = L("home.today") }
        else if let y = calendar.date(byAdding: .day, value: -1, to: now()), calendar.isDate(card.createdAt, inSameDayAs: y) { day = L("home.yesterday") }
        else { day = L10n.date(card.createdAt, es: "d 'de' MMMM", it: "d MMMM", en: "MMMM d", calendar: calendar) }
        // La hora: 12 h o 24 h según la región de la Mac, igual que en la Biblioteca.
        return L("home.lastMeta", day, LibraryFormat.time(card.createdAt, calendar: calendar, region: region), L10n.decimal(Double(card.durationMs) / 1000), Lcount("home.nb.words", card.wordCount))
    }
}
