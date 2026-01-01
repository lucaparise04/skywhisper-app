import Foundation
// i18n:no-archivo identificadores de cabecera WAV de los tonos: no salen en pantalla

/// Los cuatro sonidos del dictado (5.6): inicio, fin, manos libres y pegado. Propios: se generan aquí con senos y envolventes,
/// no hay ningún archivo de sonido ni nada copiado de otra app.
public enum SoundCue: String, CaseIterable, Sendable {
    case start, end, handsFree, pasted

    struct Note { var hz: Double; var startMs: Int; var lengthMs: Int; var gain: Double }

    /// Cortos y discretos: ninguno pasa de 130 ms y el pico no sube de 0,22 (unos −13 dB).
    var notes: [Note] {
        switch self {
        case .start:     return [Note(hz: 659.25, startMs: 0, lengthMs: 55, gain: 0.20), Note(hz: 880.0, startMs: 40, lengthMs: 70, gain: 0.22)]
        case .end:       return [Note(hz: 880.0, startMs: 0, lengthMs: 55, gain: 0.20), Note(hz: 587.33, startMs: 40, lengthMs: 80, gain: 0.20)]
        case .handsFree: return [Note(hz: 784.0, startMs: 0, lengthMs: 40, gain: 0.16), Note(hz: 784.0, startMs: 60, lengthMs: 50, gain: 0.16)]
        case .pasted:    return [Note(hz: 1174.66, startMs: 0, lengthMs: 60, gain: 0.14)]
        }
    }

    /// Lo que dura el sonido entero, en ms.
    public var durationMs: Int { notes.map { $0.startMs + $0.lengthMs }.max() ?? 0 }
}

public enum SoundSynth {
    public static let sampleRate = 44_100

    public static func samples(_ cue: SoundCue) -> [Float] {
        let n = Int(Double(sampleRate) * Double(cue.durationMs) / 1000)
        var out = [Float](repeating: 0, count: n)
        for note in cue.notes {
            let start = Int(Double(sampleRate) * Double(note.startMs) / 1000)
            let len = Int(Double(sampleRate) * Double(note.lengthMs) / 1000)
            let attack = max(1, Int(Double(sampleRate) * 0.004))
            for i in 0..<len where start + i < n {
                let t = Double(i) / Double(sampleRate)
                let env = min(1.0, Double(i) / Double(attack)) * exp(-4.5 * Double(i) / Double(len))
                let tail = i > len - attack ? Double(len - i) / Double(attack) : 1       // sin chasquido al final
                out[start + i] += Float(note.gain * env * tail * sin(2 * .pi * note.hz * t))
            }
        }
        return out
    }

    /// El sonido como un WAV de 16 bits, mono (para reproducirlo desde memoria).
    public static func wavData(_ cue: SoundCue) -> Data {
        let pcm = samples(cue).map { Int16(max(-1, min(1, $0)) * 32_000) }
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(pcm.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        for s in pcm { u16(UInt16(bitPattern: s)) }
        return d
    }
}

public protocol SoundPlaying: AnyObject { func play(_ cue: SoundCue) }

/// Traduce los estados del dictado en sonidos, si el interruptor está encendido: empezar a escuchar, manos libres, dejar de grabar y pegar.
public final class SoundCenter {
    private let player: SoundPlaying
    private let isEnabled: () -> Bool
    public init(player: SoundPlaying, isEnabled: @escaping () -> Bool) { self.player = player; self.isEnabled = isEnabled }

    public func handle(_ state: DictationState) {
        guard isEnabled() else { return }
        switch state {
        case .listening(let handsFree): player.play(handsFree ? .handsFree : .start)
        case .processing: player.play(.end)
        case .pasted: player.play(.pasted)
        default: break
        }
    }
}
