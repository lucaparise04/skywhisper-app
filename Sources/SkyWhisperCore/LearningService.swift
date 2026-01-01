import Foundation

/// Une las piezas de aprender de las correcciones: de lo pegado y lo corregido a lo aprendido, guardado por `SettingsController` (único escritor de
/// `settings.json`), de modo que el siguiente dictado ya lo usa (`SettingsApplier` lo lleva al controlador al avisar el cambio).
/// Es el único sitio que decide aprender: lo llaman el observador del campo y el botón «Corregir» de la Biblioteca.
public final class LearningService: @unchecked Sendable {
    private let settings: SettingsController
    private let lexicon: WordLexicon
    private let log: Log?
    public var config = CorrectionLearner.Config()
    /// Se llama (en el hilo de quien aprendió) con lo que se aprendió de verdad; la app lo enseña en la píldora.
    public var onLearned: (([LearnedEntry]) -> Void)?

    public init(settings: SettingsController, lexicon: WordLexicon, log: Log? = nil) {
        self.settings = settings; self.lexicon = lexicon; self.log = log
    }

    public var isEnabled: Bool { settings.settings.learnFromCorrections }

    /// Compara y aprende. Con el interruptor apagado no hace nada (ni compara). Devuelve lo aprendido.
    @discardableResult
    public func learn(pasted: String, corrected: String, now: Date = Date()) -> [LearnedEntry] {
        guard isEnabled else { return [] }
        let lessons = CorrectionLearner.lessons(pasted: pasted, corrected: corrected, lexicon: lexicon, config: config)
        guard !lessons.isEmpty else { log?.info("learn_none", [:]); return [] }
        var added: [LearnedEntry] = []
        do { try settings.update { added = $0.learn(lessons, lexicon: lexicon, now: now) } }
        catch { log?.error("learn_save_failed", [:]); return [] }
        log?.info("learned", ["lessons": .int(lessons.count), "new": .int(added.count)])        // solo cifras: nunca las palabras
        if !added.isEmpty { onLearned?(added) }
        return added
    }
}
