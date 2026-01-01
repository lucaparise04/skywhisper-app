import Foundation

/// Lo que dice el menú del rayo, sin AppKit: títulos, orden, atajos y qué sale desactivado. `StatusController` lo pinta tal cual y la
/// prueba lo compara con la lista acordada (si alguien quita o reordena una entrada, la prueba falla).
public struct StatusMenuSpec: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case none
        case openApp, copyLast, pasteLast, correctLast, copyRecent(id: String)
        case open(AppSection)
        case toggleCleanup, openDataFolder, quit
        case openPermissionPanel(String)
        case openWelcome, checkUpdates          // «Primeros pasos…» y «Buscar actualizaciones»
    }

    public struct Item: Equatable, Sendable {
        public var title: String
        public var action: Action
        public var key: String
        public var enabled: Bool
        public var checked: Bool
        public var children: [Item]
        public var isSeparator: Bool
        public init(_ title: String, _ action: Action = .none, key: String = "", enabled: Bool = true, checked: Bool = false,
                    children: [Item] = [], isSeparator: Bool = false) {
            self.title = title; self.action = action; self.key = key; self.enabled = enabled; self.checked = checked
            self.children = children; self.isSeparator = isSeparator
        }
        public static let separator = Item("", isSeparator: true)
    }

    /// Un dictado reciente: solo lo que el menú necesita (el texto se recorta aquí).
    public struct Recent: Equatable, Sendable {
        public var id: String
        public var text: String
        public init(id: String, text: String) { self.id = id; self.text = text }
    }

    public var items: [Item]
    /// Los títulos que no son separadores, de arriba abajo: lo que compara la prueba (los hijos del submenú, aparte).
    public var titles: [String] { items.filter { !$0.isSeparator }.map(\.title) }

    /// La primera línea del menú en reposo. Lo que el usuario puede arreglar primero manda (un permiso; antes decía «Listo» encima de «Falta el permiso
    /// de Micrófono»), después el motor; igual que Inicio y la barra lateral.
    public static func idleStateText(engine: EngineStatus, hotkeyName: String, missingPermission: Bool) -> String {
        if missingPermission { return L("menu.state.missingPermission") }
        if engine.isReady { return L("menu.state.ready", hotkeyName) }
        return engine == .preparing ? L("menu.state.preparing") : engine.message
    }

    /// Las dos entradas que añade el instalable («Primeros pasos…» y «Buscar actualizaciones») salen en el idioma de la interfaz: el módulo de
    /// instalación las escribe en español (`withInstallEntries`) y aquí se les pone su texto, por la acción, sin tocar ese módulo.
    public func localizingInstallEntries() -> StatusMenuSpec {
        var out = self
        out.items = items.map { item in
            var it = item
            switch item.action {
            case .openWelcome: it.title = L("menu.welcome")
            case .checkUpdates: it.title = L("menu.updates")
            default: break
            }
            return it
        }
        return out
    }

    public static let maxRecent = 10
    public static let recentLength = 50

    public static func clip(_ text: String, to n: Int = recentLength) -> String {
        let flat = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return flat.count <= n ? flat : String(flat.prefix(n - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// `stateText`: «Listo · ⌘ derecho», «Preparando…», etc. `missing`: títulos de los permisos que faltan (con su código).
    public static func make(stateText: String, missing: [(code: String, title: String)], tapNotListening: Bool = false,
                            escUnavailable: Bool = false, recent: [Recent], cleanupEnabled: Bool) -> StatusMenuSpec {
        var items: [Item] = [Item(stateText, enabled: false)]
        // Esc sin su tap (falta Accesibilidad): antes no cancelaba y nadie se enteraba. Si ya sale «Falta el permiso de Accesibilidad», no se repite.
        let escNote = escUnavailable && !tapNotListening && !missing.contains { $0.code == "accessibility" }
        if !missing.isEmpty || tapNotListening || escNote {
            items.append(.separator)
            for m in missing { items.append(Item(L("menu.missingPermission", m.title), .openPermissionPanel(m.code))) }
            if missing.isEmpty && tapNotListening { items.append(Item(L("menu.tapNotListening"), enabled: false)) }
            if escNote { items.append(Item(L("menu.escNote"), .openPermissionPanel("accessibility"))) }
        }
        items.append(.separator)
        items.append(Item(L("menu.open"), .openApp))
        let has = !recent.isEmpty
        items.append(Item(L("menu.copyLast"), .copyLast, enabled: has))
        items.append(Item(L("menu.pasteLast"), .pasteLast, enabled: has))
        items.append(Item(L("menu.correctLast"), .correctLast, enabled: has))
        let kids = recent.prefix(maxRecent).map { Item(clip($0.text), .copyRecent(id: $0.id)) }
        items.append(Item(L("menu.recent"), enabled: has, children: kids))
        items.append(.separator)
        // Los nombres de los apartados son los de la barra lateral (un solo sitio); el menú les añade «…» porque abren la ventana.
        items.append(Item(AppSection.library.title + "…", .open(.library)))
        items.append(Item(AppSection.dictionary.title + "…", .open(.dictionary)))
        items.append(Item(AppSection.style.title + "…", .open(.style)))
        items.append(Item(AppSection.settings.title + "…", .open(.settings), key: ","))
        items.append(Item(AppSection.logs.title + "…", .open(.logs)))
        items.append(.separator)
        items.append(Item(L("menu.cleanup"), .toggleCleanup, checked: cleanupEnabled))
        items.append(Item(L("menu.dataFolder"), .openDataFolder))
        items.append(.separator)
        items.append(Item(L("menu.quit"), .quit, key: "q"))
        return StatusMenuSpec(items: items)
    }
}
