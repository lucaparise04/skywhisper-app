import Foundation

/// Reloj inyectable. `now` en segundos monótonos; solo importan las diferencias.
public protocol Clock: Sendable {
    var now: TimeInterval { get }
}

public struct SystemClock: Clock {
    public init() {}
    public var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
}

/// Reloj manual para pruebas (sin esperas reales).
public final class ManualClock: Clock, @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimeInterval
    public init(start: TimeInterval = 0) { value = start }
    public var now: TimeInterval { lock.lock(); defer { lock.unlock() }; return value }
    public func advance(_ seconds: TimeInterval) { lock.lock(); value += seconds; lock.unlock() }
}
