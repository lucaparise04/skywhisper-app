import Foundation

/// Lleva los ajustes vivos al dictado **sin reiniciar la app**: el siguiente dictado usa lo nuevo (reemplazos, idioma, limpieza,
/// instrucción de limpieza). El sesgo de vocabulario y la tecla los aplica quien tiene el motor y el tap (`AppDelegate`).
public enum SettingsApplier {
    /// `cleanerAvailable`: el modelo de limpieza está instalado; sin él la limpieza queda apagada aunque el ajuste diga que sí.
    public static func apply(_ s: Settings, to controller: DictationController, cleaner: ModelCleaner?, cleanerAvailable: Bool,
                             lexicon: WordLexicon? = nil, frequent: FrequentWords? = nil) {
        controller.updateConfig { c in
            c.names = lexicon.flatMap { NameCorrector.make(settings: s, lexicon: $0, frequent: frequent) }
            c.secondListen = lexicon.flatMap { SecondListener.make(settings: s, lexicon: $0, frequent: frequent) }
            c.selfCorrect = s.keepLast
            c.replacements = s.replacements
            c.voiceShortcuts = s.voiceShortcuts
            c.language = s.language == "auto" ? nil : s.language
            c.cleanupEnabled = cleanerAvailable && s.cleanupEnabled
            c.cleanupOnlyIfNeeded = CleanupNeed.canSkip(s)
            c.cleanup = s.cleanup
            c.requestTimeout = s.engine.requestTimeoutSec
            c.keepAudio = s.audioRetention.keepsNewAudio
            c.startCueMs = s.sounds.enabled ? SoundCue.start.durationMs : 0
            c.noSave = s.privateMode; c.readContext = s.readAppContext
            c.categoryInstructions = StyleInstructions.table(from: s.categoryPrompts)
            c.categoryEndings = StyleInstructions.endings(from: s.categoryEndings)
        }
        if let cleaner {
            var cfg = cleaner.config
            cfg.onlyFor = s.cleanup.onlyFor; cfg.usePrefixCache = s.cleanup.prefixCache
            cfg.instruction = instructionSent(s)
            cfg.rectification = guardRelaxed(s)
            cleaner.config = cfg
        }
    }

    /// ¿Se le pide también al modelo de limpieza que se quede con lo último? Medido con el modelo real (bench nombres limpieza, 16-dic-2026):
    /// sobre 10 rectificaciones que las reglas no resuelven rescató 1 (las reglas ya hacían las mismas 20 de 20 del banco), y con la consigna
    /// puesta quitó un «no,» legítimo en 2 de 20 frases que no eran rectificaciones (sin ella: 0 de 20). Por prudencia va apagado:
    /// rectifican las reglas de código. Con `true` se añade la regla al final de la instrucción y la guarda deja pasar la frase acortada.
    public static let modelHelpsRectify = false

    /// Lo que se manda al modelo: la instrucción efectiva y, si `modelRule` y «Quedarse con lo último cuando me rectifico» están puestos, la regla
    /// de rectificación (se añade aquí y no en el texto del usuario: su instrucción no se toca).
    public static func instructionSent(_ s: Settings, modelRule: Bool = modelHelpsRectify) -> String {
        s.keepLast && modelRule ? effectiveInstruction(s) + "\n" + CleanupInstruction.rectification : effectiveInstruction(s)
    }

    /// La guarda de la limpieza solo se relaja si el modelo recibe la regla de rectificación.
    public static func guardRelaxed(_ s: Settings, modelRule: Bool = modelHelpsRectify) -> Bool { s.keepLast && modelRule }

    /// La instrucción que se usa: la de los ajustes si no está en blanco; si no, la de fábrica.
    public static func effectiveInstruction(_ s: Settings) -> String {
        s.cleanupPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? CleanupInstruction.default : s.cleanupPrompt
    }
}
