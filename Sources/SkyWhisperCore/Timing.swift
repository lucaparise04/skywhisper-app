import Foundation

/// Tiempos de un dictado (`timingsJson` del historial). Todo en milisegundos; `load` es la carga de 1 min.
public struct Timings: Codable, Equatable, Sendable {
    public var releaseToText: Int?
    public var micStart: Int?
    public var engine: Int?
    public var clean: Int?
    public var paste: Int?
    public var total: Int?
    public var load: Double?
    /// Dictado transcrito por trozos mientras se hablaba: cuántos trozos (con la cola) y lo que tardó el motor en la cola (`engine` es lo mismo).
    public var chunks: Int?

    public init(releaseToText: Int? = nil, micStart: Int? = nil, engine: Int? = nil, clean: Int? = nil,
                paste: Int? = nil, total: Int? = nil, load: Double? = nil, chunks: Int? = nil) {
        self.releaseToText = releaseToText; self.micStart = micStart; self.engine = engine
        self.clean = clean; self.paste = paste; self.total = total; self.load = load; self.chunks = chunks
    }

    public func json() -> String {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        return String(data: (try? enc.encode(self)) ?? Data("{}".utf8), encoding: .utf8) ?? "{}"
    }

    public static func loadAverage1m() -> Double {
        var l = [Double](repeating: 0, count: 3)
        return getloadavg(&l, 3) > 0 ? l[0] : 0
    }
}

/// Cronómetro con reloj inyectable.
public struct Stopwatch {
    private let clock: Clock
    private let start: TimeInterval
    public init(clock: Clock = SystemClock()) { self.clock = clock; start = clock.now }
    public var elapsedMs: Int { Int(((clock.now - start) * 1000).rounded()) }
}

public func median(_ xs: [Double]) -> Double {
    guard !xs.isEmpty else { return .nan }
    let s = xs.sorted(); let n = s.count
    return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
}
