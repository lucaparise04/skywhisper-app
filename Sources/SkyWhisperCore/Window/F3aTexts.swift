import Foundation

/// Todos los textos que enseñan en pantalla, en un solo archivo: la sección «Atajos de voz» del Diccionario y la fila «Pegar el último dictado» de
/// Ajustes. Ya salen del catálogo de idiomas (`Voice.strings`, `Paste.strings` y `Common.strings`). Los textos de Registros de los eventos
/// nuevos están en `LogCatalog`.
public enum VoiceShortcutsText {
    public static var tabTitle: String { L("voice.tab") }
    public static var help: String { L("voice.help") }
    public static var emptyTitle: String { L("voice.empty.title") }
    public static var emptyText: String { L("voice.empty.text") }
    public static var triggerLabel: String { L("voice.trigger.label") }
    public static var expansionLabel: String { L("voice.expansion.label") }
    public static var triggerHint: String { L("voice.trigger.hint") }
    public static var expansionHint: String { L("voice.expansion.hint") }
    public static var add: String { L("common.add") }
    public static var edit: String { L("common.edit") }
    public static var delete: String { L("common.delete") }
    public static var save: String { L("common.save") }
    public static var cancel: String { L("common.cancel") }
    public static var emptyTrigger: String { L("voice.error.emptyTrigger") }
    public static var emptyExpansion: String { L("voice.error.emptyExpansion") }
    public static func duplicate(_ trigger: String) -> String { L("voice.error.duplicate", trigger) }
    public static var saveFailed: String { L("common.saveFailed") }
    public static func errorLabel(_ message: String) -> String { L("common.error", message) }
    public static func deleted(_ trigger: String) -> String { L("voice.deleted", trigger) }
}

public enum PasteLastText {
    public static var title: String { L("paste.title") }
    public static var help: String { L("paste.help") }
    public static var listening: String { L("paste.listening") }
    public static var listeningChip: String { L("paste.listeningChip") }
    public static var noShortcut: String { L("paste.none") }
    public static var change: String { L("common.change") }
    public static var turnOff: String { L("paste.turnOff") }
    public static var cancel: String { L("common.cancel") }
    public static func current(_ name: String) -> String { L("paste.current", name) }
    public static func restore(_ name: String) -> String { L("common.backTo", name) }
    public static var saveFailed: String { L("common.saveFailedChange") }
    /// El aviso de la píldora cuando no hay nada que pegar.
    public static var noHistory: String { L("paste.noHistory") }
    public static var rejectionKey: String { L("paste.reject.key") }
    public static var rejectionNoModifier: String { L("paste.reject.noModifier") }
    public static func rejectionReserved(_ name: String) -> String { L("paste.reject.reserved", name) }
    public static func rejectionDictation(_ name: String) -> String { L("paste.reject.dictation", name) }
    public static func unknownKey(_ code: Int) -> String { L("paste.unknownKey", code) }
}
