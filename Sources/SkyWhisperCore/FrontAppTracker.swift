import Foundation

/// «Volver a pegar» pega en la app donde estabas: la última app ajena que pasó al frente, salvo las que SkyWhisper mismo trajo al abrir algo
/// (Ajustes del Sistema, el Finder: antes «Se pega en Finder, donde estabas.» tras pulsar «Mostrar en el Finder»).
public struct FrontAppTracker: Equatable, Sendable {
    public struct App: Equatable, Sendable {
        public var pid: Int32
        public var name: String?
        public init(pid: Int32, name: String?) { self.pid = pid; self.name = name }
    }

    /// Lo que dura el aviso de «voy a abrir otra app»: lo que tarda el Finder o Ajustes en ponerse delante.
    public static let openWindow: TimeInterval = 2.5

    public private(set) var previous: App?
    private var ignoreUntil: Date?

    public init() {}

    /// SkyWhisper va a abrir otra app (un panel, una carpeta): la que se active en los próximos segundos no es «donde estabas».
    public mutating func willOpenOtherApp(now: Date) { ignoreUntil = now.addingTimeInterval(Self.openWindow) }

    /// Una app pasó al frente. Devuelve `true` si es la nueva «donde estabas».
    @discardableResult
    public mutating func activated(_ app: App, ownPid: Int32, now: Date) -> Bool {
        guard app.pid != ownPid else { return false }
        if let until = ignoreUntil, now < until { return false }
        previous = app
        return true
    }

    /// La app anterior ya no existe (se cerró): no hay dónde pegar.
    public mutating func forget() { previous = nil }
}
