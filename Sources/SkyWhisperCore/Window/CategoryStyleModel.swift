import Foundation
import Combine

/// Textos de «Estilo por tipo de app» del catálogo de idiomas (`Catstyle.strings`).
public enum CategoryStyleTexts {
    public static var heading: String { L("catstyle.heading") }
    public static var intro: String { L("catstyle.intro") }
    public static func title(_ c: StyleCategory) -> String {
        switch c { case .email: return L("catstyle.title.email"); case .messaging: return L("catstyle.title.messaging"); case .code: return L("catstyle.title.code") }
    }
    public static func apps(_ c: StyleCategory) -> String {
        switch c {
        case .email: return "Mail, Outlook"                                   // i18n:no nombres de apps, iguales en todos los idiomas
        case .messaging: return L("catstyle.apps.messaging")
        case .code: return "VS Code, Cursor, Terminal, iTerm"                 // i18n:no nombres de apps, iguales en todos los idiomas
        }
    }
    public static var emptyHelp: String { L("catstyle.empty") }
    public static var customHelp: String { L("catstyle.custom") }
    public static var useGeneral: String { L("catstyle.remove") }
    /// Lo que «Poner un ejemplo» escribe en el campo: una instrucción para la limpieza, en el idioma de la interfaz.
    public static func example(_ c: StyleCategory) -> String {
        switch c { case .email: return L("catstyle.example.email"); case .messaging: return L("catstyle.example.messaging"); case .code: return L("catstyle.example.code") }
    }
    public static var exampleButton: String { L("catstyle.exampleButton") }
    /// El final que acompaña al ejemplo de cada categoría.
    public static func exampleEnding(_ c: StyleCategory) -> StyleEnding { c == .email ? .always : .none }
    public static var endingTitle: String { L("catstyle.ending.title") }
    public static func endingName(_ e: StyleEnding) -> String {
        switch e { case .asModel: return L("catstyle.ending.asModel"); case .none: return L("catstyle.ending.none"); case .always: return L("catstyle.ending.always") }
    }
}

/// Las instrucciones por categoría. Cada una se guarda sola poco después de dejar de teclear; vacía = usa la general (lo de hoy).
public final class CategoryStyleModel: ObservableObject {
    @Published public private(set) var drafts: [StyleCategory: String]
    @Published public private(set) var endings: [StyleCategory: StyleEnding]
    @Published public private(set) var saveFailed = false
    private let settings: SettingsAccess
    private let saveDelay: TimeInterval
    private var pending: [StyleCategory: DispatchWorkItem] = [:]

    public init(settings: SettingsAccess, saveDelay: TimeInterval = 0.6) {
        self.settings = settings; self.saveDelay = saveDelay
        drafts = Self.read(settings.read()); endings = Self.readEndings(settings.read())
    }

    private static func readEndings(_ s: Settings) -> [StyleCategory: StyleEnding] {
        var d: [StyleCategory: StyleEnding] = [:]
        for c in StyleCategory.allCases { d[c] = StyleEnding(rawValue: s.categoryEndings[c.rawValue] ?? "") ?? .asModel }
        return d
    }

    public func ending(_ c: StyleCategory) -> StyleEnding { endings[c] ?? .asModel }

    public func setEnding(_ c: StyleCategory, _ e: StyleEnding) {
        do {
            try settings.update { s in if e == .asModel { s.categoryEndings[c.rawValue] = nil } else { s.categoryEndings[c.rawValue] = e.rawValue } }
            endings[c] = e; saveFailed = false
        } catch { saveFailed = true }
    }

    private static func read(_ s: Settings) -> [StyleCategory: String] {
        var d: [StyleCategory: String] = [:]
        for c in StyleCategory.allCases { d[c] = s.categoryPrompts[c.rawValue] ?? "" }
        return d
    }

    public func reload() { endings = Self.readEndings(settings.read()); for c in StyleCategory.allCases where pending[c] == nil { drafts[c] = settings.read().categoryPrompts[c.rawValue] ?? "" } }

    public func text(_ c: StyleCategory) -> String { drafts[c] ?? "" }
    public func isCustom(_ c: StyleCategory) -> Bool { !text(c).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ending(c) != .asModel }

    public func edit(_ c: StyleCategory, _ text: String) {
        guard text != drafts[c] else { return }
        drafts[c] = text
        pending[c]?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save(c) }
        pending[c] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDelay, execute: work)
    }

    public func clear(_ c: StyleCategory) { edit(c, ""); flush(); setEnding(c, .asModel) }
    public func fillExample(_ c: StyleCategory) { edit(c, CategoryStyleTexts.example(c)); flush(); setEnding(c, CategoryStyleTexts.exampleEnding(c)) }

    /// Guarda ya lo que esté pendiente (al salir de la sección).
    public func flush() { for c in StyleCategory.allCases where pending[c] != nil { pending[c]?.cancel(); save(c) } }

    private func save(_ c: StyleCategory) {
        pending[c] = nil
        let value = drafts[c] ?? ""
        do {
            try settings.update { s in
                if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { s.categoryPrompts[c.rawValue] = nil }
                else { s.categoryPrompts[c.rawValue] = value }
            }
            saveFailed = false
        } catch { saveFailed = true }
    }
}
