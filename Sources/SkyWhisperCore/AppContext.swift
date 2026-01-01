import Foundation

/// F3b (5.5 y 5.9): en qué app se dicta. Tabla propia de identificadores de paquete; nada se lee de otra app, solo cuál está delante.

/// Las tres categorías de estilo (5.9). Las apps que no caen en ninguna usan la instrucción general.
public enum StyleCategory: String, CaseIterable, Sendable, Identifiable {
    case email, messaging, code
    public var id: String { rawValue }
}

/// Cómo se manda el pegado a una app. De fábrica todas usan ⌘V (lo de siempre); la tabla puede asignar otro a una app concreta.
public enum PasteMode: String, Sendable, Equatable {
    case standard        // ⌘V
    case matchStyle      // ⌥⇧⌘V: «pegar y adaptar el estilo»
}

/// Las apps que se reconocen por su nombre (las ocho conocidas más el correo y una `other` para todo lo demás).
public enum AppKind: String, CaseIterable, Sendable {
    case vscode, terminal, claude, safari, notes, messages, finder, systemSettings, mail, other
}

public struct AppProfile: Equatable, Sendable {
    public var kind: AppKind
    public var category: StyleCategory?
    public var pasteMode: PasteMode
    public init(kind: AppKind, category: StyleCategory? = nil, pasteMode: PasteMode = .standard) {
        self.kind = kind; self.category = category; self.pasteMode = pasteMode
    }
    public static let unknown = AppProfile(kind: .other)
}

/// La tabla «identificador de paquete → perfil». Inyectable: las pruebas ponen una distinta.
public struct AppContext: Sendable {
    public var entries: [(bundleIDs: [String], profile: AppProfile)]
    public init(entries: [(bundleIDs: [String], profile: AppProfile)]) { self.entries = entries }

    /// Identificadores reales medidos en macOS (`/Applications/*/Contents/Info.plist`) y los de variantes conocidas (Insiders, iTerm, Cursor).
    public static let factory = AppContext(entries: [
        (["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92", "com.vscodium"], AppProfile(kind: .vscode, category: .code)),
        (["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty"], AppProfile(kind: .terminal, category: .code)),
        (["com.anthropic.claudefordesktop"], AppProfile(kind: .claude)),
        (["com.apple.Safari", "com.apple.SafariTechnologyPreview"], AppProfile(kind: .safari)),
        (["com.apple.Notes"], AppProfile(kind: .notes)),
        (["com.apple.MobileSMS", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "com.tinyspeck.slackmacgap"], AppProfile(kind: .messages, category: .messaging)),
        (["com.apple.finder"], AppProfile(kind: .finder)),
        (["com.apple.systempreferences"], AppProfile(kind: .systemSettings)),
        (["com.apple.mail", "com.microsoft.Outlook", "com.readdle.smartemail-Mac"], AppProfile(kind: .mail, category: .email)),
    ])

    public func profile(forBundleID id: String?) -> AppProfile {
        guard let id, !id.isEmpty else { return .unknown }
        for e in entries where e.bundleIDs.contains(id) { return e.profile }
        return .unknown
    }
}

/// Dónde se anota el modo de pegado de la app de delante para que el pegado lo lea. `Paster` no sabe de apps: su cierre de «pulsar ⌘V» mira
/// esta caja. Una sola caja por app, protegida por cerrojo.
public final class PasteModeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = PasteMode.standard
    public init() {}
    public var mode: PasteMode {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// El pegado con contexto: mira qué app está delante, apunta su modo de pegado y pega con el pegador de siempre. Con la lectura del contexto
/// apagada no mira nada y pega como siempre (⌘V). **Un solo pegado a la vez**, y la caja vuelve a `standard` al acabar: «Volver a pegar» y los
/// demás usos del pegador no heredan el modo de otro dictado.
public final class ContextSink: TextSink, @unchecked Sendable {
    private let inner: TextSink
    private let box: PasteModeBox
    private let frontBundleID: () -> String?
    private let enabled: () -> Bool
    private let context: () -> AppContext
    private let one = NSLock()
    /// Último perfil aplicado (para pruebas y para el registro).
    public private(set) var lastProfile: AppProfile?
    public private(set) var lookups = 0

    public init(inner: TextSink, box: PasteModeBox, frontBundleID: @escaping () -> String?, enabled: @escaping () -> Bool,
                context: @escaping () -> AppContext = { .factory }) {
        self.inner = inner; self.box = box; self.frontBundleID = frontBundleID; self.enabled = enabled; self.context = context
    }

    public func insert(_ text: String) -> PasteOutcome {
        one.lock(); defer { one.unlock() }
        if enabled() {
            lookups += 1
            let p = context().profile(forBundleID: frontBundleID())
            lastProfile = p
            box.mode = p.pasteMode
        } else { lastProfile = nil; box.mode = .standard }
        defer { box.mode = .standard }
        return inner.insert(text)
    }
}

/// Un acceso al campo activo que no pregunta a Accesibilidad si «Leer el contexto de la app» está apagado (5.5): sin consulta, sin lectura.
public final class GatedFieldAccess: FieldAccess, @unchecked Sendable {
    private let inner: FieldAccess
    private let enabled: () -> Bool
    public init(inner: FieldAccess, enabled: @escaping () -> Bool) { self.inner = inner; self.enabled = enabled }
    public func frontPid() -> Int32? { enabled() ? inner.frontPid() : nil }
    public func secureInputEnabled() -> Bool { enabled() ? inner.secureInputEnabled() : true }
    public func focusedField() -> FieldHandle? { enabled() ? inner.focusedField() : nil }
}
