import Foundation
import Combine

/// De quién es la instrucción de limpieza que está puesta: de fábrica, la importada de otra app o la del usuario.
public enum InstructionSource: Equatable, Sendable { case factory, imported, user }

public struct LanguageOption: Equatable, Sendable, Identifiable {
    public var code: String
    public var name: String
    public var id: String { code }
}

/// Un pedazo del ejemplo fijo «Dices → Se pega»: `removed` son las muletillas que la limpieza quita (se tachan).
public struct ExampleSegment: Equatable, Sendable { public var text: String; public var removed: Bool }

/// Estilo: limpieza sí o no, instrucción editable (fábrica / importada / propia) e idioma. Escribe solo por `SettingsAccess`.
/// Los textos que se ven salen de la tabla `Style` (`L("style.…")`); la instrucción de fábrica NO se traduce: es lo que recibe el modelo.
public final class StyleModel: ObservableObject {
    @Published public private(set) var cleanupEnabled = true
    /// Lo que enseña el editor. Se guarda solo, unos instantes después de dejar de teclear (`edit`) o al momento (`flush`).
    @Published public private(set) var draft = StyleModel.factory
    @Published public private(set) var language = "auto"
    /// F2 «Mis idiomas»: entre cuáles decide el motor el idioma de cada dictado. De fábrica, español, italiano e inglés.
    @Published public private(set) var myLanguages = Settings.defaultLanguages
    /// «Escribir bien los nombres» y «Quedarse con lo último cuando me rectifico»: encendidos de fábrica.
    @Published public private(set) var fixNames = true
    @Published public private(set) var keepLast = true
    @Published public private(set) var undoMessage: String?
    @Published public private(set) var saveFailed = false
    /// ¿Está instalado el modelo de limpieza? Sin él la limpieza no corre aunque el ajuste diga que sí: el interruptor sale apagado y desactivado.
    @Published public private(set) var cleanerInstalled = true

    private let settings: SettingsAccess
    private let cleanerAvailable: () -> Bool
    private let importedPrompt: () -> String?
    private let saveDelay: TimeInterval
    private var pendingSave: DispatchWorkItem?
    private var previousDraft: String?
    private var bannerWork: DispatchWorkItem?

    public static let factory = CleanupInstruction.default

    /// Los idiomas que ofrece el menú (Automático primero), con su nombre en el idioma de la interfaz. El motor acepta el código de Whisper de cada uno.
    public static var languages: [LanguageOption] {
        [LanguageOption(code: "auto", name: L("style.lang.auto"))] + languageCatalog.map { LanguageOption(code: $0, name: L("f2.lang.\($0)")) }
    }

    /// Ejemplo fijo de lo que hace la limpieza (texto inventado, no del usuario).
    /// El espacio de después de lo tachado va en el tramo de al lado: la raya no toca la palabra siguiente.
    public static var exampleSaid: [ExampleSegment] {
        let removed = [true, false, true, false, true, false]
        return removed.enumerated().map { ExampleSegment(text: L("style.example.said.\($0.offset)"), removed: $0.element) }
    }
    public static var examplePasted: String { L("style.example.pasted") }
    public var exampleSaidPlain: String { Self.exampleSaid.map(\.text).joined() }
    /// Lo que se pega con la limpieza puesta o quitada (sin el modelo de limpieza instalado no se limpia, esté el interruptor como esté).
    public var examplePasteResult: String { cleanupActive ? Self.examplePasted : exampleSaidPlain }

    public init(settings: SettingsAccess, importedPrompt: @escaping () -> String? = { nil }, saveDelay: TimeInterval = 0.6,
                cleanerAvailable: @escaping () -> Bool = { true }) {
        self.settings = settings; self.importedPrompt = importedPrompt; self.saveDelay = saveDelay; self.cleanerAvailable = cleanerAvailable
        reload()
    }

    /// Lee la instrucción guardada en `settings.json` por el modelo de ajustes (vacío = la de fábrica).
    public func reload() {
        let s = settings.read()
        cleanupEnabled = s.cleanupEnabled
        cleanerInstalled = cleanerAvailable()
        fixNames = s.fixNames; keepLast = s.keepLast
        language = s.language
        myLanguages = s.languages
        // Lo que la persona está tecleando no se pisa: solo se repone el editor si lo guardado es otra cosa que lo que ya enseña.
        if pendingSave == nil, Self.storedForm(draft) != s.cleanupPrompt {
            draft = s.cleanupPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Self.factory : s.cleanupPrompt
        }
    }

    /// Cómo se guarda un texto del editor: la de fábrica (o en blanco) va vacía, así sigue a la de fábrica si mejora.
    static func storedForm(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (t.isEmpty || t == factory.trimmingCharacters(in: .whitespacesAndNewlines)) ? "" : text
    }

    // MARK: instrucción

    public var importedAvailable: Bool { !(importedPrompt() ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public var source: InstructionSource {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t == Self.factory.trimmingCharacters(in: .whitespacesAndNewlines) { return .factory }
        if let wm = importedPrompt(), t == wm.trimmingCharacters(in: .whitespacesAndNewlines) { return .imported }
        return .user
    }

    public var statusText: String {
        switch source {
        case .factory: return L("style.status.factory")
        case .imported: return L("style.status.imported")
        case .user: return L("style.status.user")
        }
    }

    /// Los botones de lo que ya está puesto salen desactivados; con la limpieza apagada, todos.
    /// La limpieza corre de verdad: el ajuste está encendido Y el modelo está instalado.
    public var cleanupActive: Bool { cleanupEnabled && cleanerInstalled }
    public var canUseImported: Bool { cleanupActive && importedAvailable && source != .imported }
    public var canResetToFactory: Bool { cleanupActive && source != .factory }
    public var editorEnabled: Bool { cleanupActive }

    /// Cada pulsación del editor. Guarda sola pasado `saveDelay` sin teclear.
    public func edit(_ text: String) {
        draft = text
        pendingSave?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flush() }
        pendingSave = w
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDelay, execute: w)
    }

    /// Guarda ya lo que haya en el editor (al cerrar, al cambiar de apartado, al pulsar un botón).
    public func flush() {
        pendingSave?.cancel(); pendingSave = nil
        persist(draft)
    }

    public func useImported() {
        guard canUseImported, let wm = importedPrompt() else { return }
        replace(with: wm, message: L("style.banner.imported"))
    }

    public func resetToFactory() {
        guard canResetToFactory else { return }
        replace(with: Self.factory, message: L("style.banner.factory"))
    }

    /// Si lo que se reemplaza lo escribió la persona, queda una franja con «Deshacer».
    private func replace(with text: String, message: String) {
        pendingSave?.cancel(); pendingSave = nil
        let before = draft, wasUser = source == .user
        draft = text
        guard persist(text) else { draft = before; return }
        if wasUser { previousDraft = before; showBanner(message) }
    }

    public func undoReplace() {
        guard let prev = previousDraft else { return }
        previousDraft = nil; dismissBanner()
        draft = prev; persist(prev)
    }

    public func dismissBanner() { bannerWork?.cancel(); bannerWork = nil; undoMessage = nil }

    private func showBanner(_ m: String) {
        undoMessage = m
        bannerWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.undoMessage = nil; self?.previousDraft = nil }
        bannerWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }

    /// La de fábrica se guarda vacía (así cambia sola si la de fábrica mejora); cualquier otra, tal cual.
    @discardableResult
    private func persist(_ text: String) -> Bool {
        let stored = Self.storedForm(text)
        if settings.read().cleanupPrompt == stored { saveFailed = false; return true }
        do { try settings.update { $0.cleanupPrompt = stored }; saveFailed = false; return true }
        catch { saveFailed = true; return false }
    }

    // MARK: interruptor e idioma

    public func setCleanupEnabled(_ on: Bool) {
        flush()
        do { try settings.update { $0.cleanupEnabled = on }; cleanupEnabled = on; saveFailed = false } catch { saveFailed = true }
    }

    public func setFixNames(_ on: Bool) {
        do { try settings.update { $0.fixNames = on }; fixNames = on; saveFailed = false } catch { saveFailed = true }
    }

    public func setKeepLast(_ on: Bool) {
        do { try settings.update { $0.keepLast = on }; keepLast = on; saveFailed = false } catch { saveFailed = true }
    }

    public func setLanguage(_ code: String) {
        guard Self.languages.contains(where: { $0.code == code }) || code == language else { return }
        do { try settings.update { $0.language = code }; language = code; saveFailed = false } catch { saveFailed = true }
    }

    /// Los idiomas que se pueden añadir a «Mis idiomas» (códigos de Whisper), en el orden de la lista.
    public static let languageCatalog = ["es", "it", "en", "fr", "de", "pt", "ca", "nl", "pl", "ro", "ru", "sv", "tr", "uk", "ja", "zh"]
    public static func languageDisplayName(_ code: String) -> String { languageCatalog.contains(code) ? L("f2.lang.\(code)") : code }
    public var addableLanguages: [String] { Self.languageCatalog.filter { !myLanguages.contains($0) } }

    /// Añade un idioma a «Mis idiomas». Elegir idiomas deja el selector fijo de antes en «automático»: lo decide el motor entre los tuyos.
    public func addLanguage(_ code: String) {
        guard Self.languageCatalog.contains(code), !myLanguages.contains(code) else { return }
        saveLanguages(myLanguages + [code])
    }

    /// Quita un idioma. Siempre queda al menos uno.
    public func removeLanguage(_ code: String) {
        guard myLanguages.contains(code), myLanguages.count > 1 else { return }
        saveLanguages(myLanguages.filter { $0 != code })
    }

    private func saveLanguages(_ list: [String]) {
        do { try settings.update { $0.languages = list; $0.language = "auto" }; myLanguages = list; language = "auto"; saveFailed = false }
        catch { saveFailed = true }
    }

    public var languageName: String { Self.languages.first { $0.code == language }?.name ?? language }
}
