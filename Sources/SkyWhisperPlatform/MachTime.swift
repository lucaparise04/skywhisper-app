import Foundation

/// Relojes del sistema y conversión de `CGEvent.timestamp` a la base de `ProcessInfo.systemUptime` (la del `SystemClock`).
/// El ensayo del 15-dic mostró que no se puede suponer en qué unidad y base viene la marca de tiempo de un evento
/// (ticks de `mach_absolute_time`, nanosegundos, con o sin el tiempo dormido): el decodificador la IDENTIFICA comparándola con
/// los cuatro relojes en el momento de recibirla y la lleva a la base de `systemUptime`.
public enum MachTime {
    private static let base: mach_timebase_info_data_t = {
        var b = mach_timebase_info_data_t(); mach_timebase_info(&b); return b
    }()
    public static func ns(fromTicks t: UInt64) -> UInt64 { t &* UInt64(base.numer) / UInt64(base.denom) }
    public static func ticks(fromNs n: UInt64) -> UInt64 { n &* UInt64(base.denom) / UInt64(base.numer) }
    /// Ahora, en nanosegundos desde el arranque SIN contar el sueño (misma base que `ProcessInfo.systemUptime`).
    public static func nowNs() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
    /// Ahora, en nanosegundos desde el arranque CONTANDO el sueño.
    public static func continuousNs() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }
}

public enum EventClock {
    public enum Domain: String, Sendable, CaseIterable { case uptimeNs, continuousNs, absTicks, continuousTicks }

    /// Qué reloj, de los cuatro, está más cerca de `raw` ahora (o `nil` si ninguno a menos de 60 s).
    public static func detect(raw: UInt64, upNs: UInt64 = MachTime.nowNs(), contNs: UInt64 = MachTime.continuousNs(),
                              absTicks: UInt64 = mach_absolute_time(), contTicks: UInt64 = mach_continuous_time()) -> Domain? {
        func diff(_ a: UInt64, _ b: UInt64) -> Double { Double(a > b ? a - b : b - a) }
        let nsPerTick = Double(MachTime.ns(fromTicks: 1_000_000)) / 1_000_000
        let cands: [(Domain, Double)] = [
            (.uptimeNs, diff(raw, upNs) / 1e9),
            (.continuousNs, diff(raw, contNs) / 1e9),
            (.absTicks, diff(raw, absTicks) * nsPerTick / 1e9),
            (.continuousTicks, diff(raw, contTicks) * nsPerTick / 1e9),
        ]
        guard let best = cands.min(by: { $0.1 < $1.1 }), best.1 < 60 else { return nil }
        return best.0
    }

    /// `raw` → segundos en la base de `systemUptime`. Si no se reconoce el reloj, se usa la hora actual (el evento llegó «ahora»).
    public static func uptimeSeconds(fromRaw raw: UInt64, upNs: UInt64 = MachTime.nowNs(), contNs: UInt64 = MachTime.continuousNs(),
                                     absTicks: UInt64 = mach_absolute_time(), contTicks: UInt64 = mach_continuous_time()) -> Double {
        let sleepNs = Double(contNs) - Double(upNs)                       // tiempo dormido hasta ahora
        switch detect(raw: raw, upNs: upNs, contNs: contNs, absTicks: absTicks, contTicks: contTicks) {
        case .uptimeNs: return Double(raw) / 1e9
        case .continuousNs: return (Double(raw) - sleepNs) / 1e9
        case .absTicks: return Double(MachTime.ns(fromTicks: raw)) / 1e9
        case .continuousTicks: return (Double(MachTime.ns(fromTicks: raw)) - sleepNs) / 1e9
        case nil: return Double(upNs) / 1e9
        }
    }
}
