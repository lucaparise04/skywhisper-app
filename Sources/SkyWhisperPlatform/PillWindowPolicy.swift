import AppKit

/// Cómo es la ventana de la píldora de grabación para que se vea siempre en el escritorio activo, sin robar el foco.
/// Vive aquí (y no en `Pill.swift`) para poder fijarla con una prueba sin pantalla.
public struct PillWindowPolicy: Equatable {
    public var level: NSWindow.Level
    public var behavior: NSWindow.CollectionBehavior
    /// Al mostrarla se hace un panel nuevo en vez de reusar el de antes.
    public var freshPanelOnShow: Bool
    /// Si macOS la dejó en otro escritorio, se oculta y se vuelve a mostrar (para que se traiga al activo) antes de rehacerla.
    public var reshowWhenMisplaced: Bool

    public init(level: NSWindow.Level, behavior: NSWindow.CollectionBehavior, freshPanelOnShow: Bool = false, reshowWhenMisplaced: Bool = false) {
        self.level = level; self.behavior = behavior; self.freshPanelOnShow = freshPanelOnShow; self.reshowWhenMisplaced = reshowWhenMisplaced
    }

    /// La política elegida por la medida en pantalla. Sin `.stationary`: con él, macOS dejaba la ventana en el escritorio
    /// de antes cuando se cambiaba de escritorio y la píldora no se veía; `.canJoinAllSpaces` sola la lleva a todos.
    public static let chosen = PillWindowPolicy(level: .popUpMenu, behavior: [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle])

    /// El comportamiento de antes: control negativo y mutación.
    public static let before = PillWindowPolicy(level: .popUpMenu, behavior: [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle])

    /// Variantes de prueba (solo con `-DSW_E2E`, por la variable `SW_PILL_VARIANTE`).
    public static func experiment(_ name: String) -> PillWindowPolicy {
        switch name {
        case "sinfija": return chosen
        case "mc-control": return PillWindowPolicy(level: .normal, behavior: [.managed, .participatesInCycle])    // control positivo de Mission Control: una ventana normal SÍ sale
        case "mover": return PillWindowPolicy(level: .popUpMenu, behavior: [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle])
        case "mover-nueva": return PillWindowPolicy(level: .popUpMenu, behavior: [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle], freshPanelOnShow: true, reshowWhenMisplaced: true)
        case "mover-estado": return PillWindowPolicy(level: .statusBar, behavior: [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle], reshowWhenMisplaced: true)
        case "sinfija-nueva": return PillWindowPolicy(level: .popUpMenu, behavior: [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle], freshPanelOnShow: true, reshowWhenMisplaced: true)
        case "hoy-nueva": return PillWindowPolicy(level: .popUpMenu, behavior: before.behavior, freshPanelOnShow: true, reshowWhenMisplaced: true)
        default: return before
        }
    }

    public static var current: PillWindowPolicy = {
        #if SW_E2E
        if let v = ProcessInfo.processInfo.environment["SW_PILL_VARIANTE"] { return experiment(v) }
        #endif
        return chosen
    }()

    public func apply(to panel: NSPanel) { panel.level = level; panel.collectionBehavior = behavior }
}
